package m20.bgm.downloader.v5

import android.content.ContentValues
import android.content.Context
import android.media.MediaCodec
import android.media.MediaDataSource
import android.media.MediaExtractor
import android.media.MediaFormat
import android.media.MediaMuxer
import android.media.MediaScannerConnection
import android.os.Build
import android.os.Environment
import android.provider.MediaStore
import java.io.File
import java.io.FileInputStream
import java.io.FileOutputStream
import java.io.RandomAccessFile
import java.nio.ByteBuffer
import java.util.UUID
import java.util.concurrent.CancellationException
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.atomic.AtomicBoolean

object VideoMediaHelper {
    private const val TS_PACKET_SIZE = 188
    private const val PROBE_PACKET_COUNT = 5
    private const val MAX_FAKE_HEADER_SCAN_BYTES = 65_536
    private const val COPY_BUFFER_SIZE = 64 * 1024
    private const val MUX_BUFFER_SIZE = 1024 * 1024
    private const val DISCONTINUITY_GAP_US = 33_333L
    private const val GALLERY_ALBUM_NAME = "番剧下载"

    private val COMPATIBLE_VIDEO_MIMES = setOf(
        "video/avc",
        "video/hevc",
        "video/mp4v-es",
    )

    private val COMPATIBLE_AUDIO_MIMES = setOf(
        "audio/mp4a-latm",
        "audio/mpeg",
    )

    private val STREAM_EXTENSIONS = setOf(
        "ts",
        "m2ts",
        "mts",
        "m2t",
        "mp2t",
        "m4s",
        "m3u8",
    )

    private val cancellationFlags = ConcurrentHashMap<String, AtomicBoolean>()

    fun beginOperation(operationId: String): AtomicBoolean {
        val flag = AtomicBoolean(false)
        cancellationFlags[operationId] = flag
        return flag
    }

    fun cancelOperation(operationId: String) {
        cancellationFlags[operationId]?.set(true)
    }

    fun endOperation(operationId: String) {
        cancellationFlags.remove(operationId)
    }

    private fun checkCancelled(cancelled: AtomicBoolean) {
        if (cancelled.get()) {
            throw CancellationException("操作已取消")
        }
    }

    fun findTSSyncOffset(data: ByteArray, length: Int, packetStride: Int = TS_PACKET_SIZE): Int {
        if (packetStride < TS_PACKET_SIZE || length <= packetStride) return -1
        val limit = minOf(MAX_FAKE_HEADER_SCAN_BYTES, length - TS_PACKET_SIZE)
        val required = minOf(3, (length - 1) / packetStride + 1)
        var offset = 0
        while (offset <= limit) {
            if (data[offset] == 0x47.toByte()) {
                if (offset + (required - 1) * packetStride >= length) break
                val available = (length - offset - 1) / packetStride + 1
                val checks = minOf(PROBE_PACKET_COUNT, available)
                var allSync = true
                for (i in 1 until checks) {
                    if (data[offset + i * packetStride] != 0x47.toByte()) {
                        allSync = false
                        break
                    }
                }
                if (allSync) return offset
            }
            offset++
        }
        return -1
    }

    private fun looksLikeFmp4Header(data: ByteArray, length: Int): Boolean {
        if (length < 8) return false
        val box = String(data, 4, 4, Charsets.US_ASCII)
        return box == "ftyp" || box == "styp" || box == "moof"
    }

    private fun probeSyncOffset(file: File, packetStride: Int): Int {
        val readCap = MAX_FAKE_HEADER_SCAN_BYTES + PROBE_PACKET_COUNT * (TS_PACKET_SIZE + 4)
        val buffer = ByteArray(readCap)
        val readCount = FileInputStream(file).use { input ->
            var total = 0
            while (total < buffer.size) {
                val n = input.read(buffer, total, buffer.size - total)
                if (n <= 0) break
                total += n
            }
            total
        }
        if (readCount <= 0 || looksLikeFmp4Header(buffer, readCount)) return -1
        return findTSSyncOffset(buffer, readCount, packetStride)
    }

    private data class AlignedSegment(
        val file: File,
        val syncOffset: Long,
        val packetStride: Int,
        val virtualPacketCount: Long,
        val virtualStartOffset: Long,
    )

    /**
     * Presents one or more TS/M2TS files as a contiguous stream of 188-byte MPEG-TS packets,
     * stripping fake leading headers and 4-byte M2TS timestamps on the fly.
     */
    private class AlignedTransportMediaDataSource(
        rawSegments: List<Pair<File, Int>>,
        packetStride: Int,
    ) : MediaDataSource() {
        private val segments: List<AlignedSegment>
        private val totalSize: Long
        private var cachedIndex: Int = -1
        private var cachedRaf: RandomAccessFile? = null

        init {
            val built = ArrayList<AlignedSegment>(rawSegments.size)
            var cursor = 0L
            for ((file, syncOffset) in rawSegments) {
                val available = (file.length() - syncOffset.toLong()).coerceAtLeast(0L)
                val packets = available / packetStride.toLong()
                if (packets <= 0L) continue
                built.add(
                    AlignedSegment(
                        file = file,
                        syncOffset = syncOffset.toLong(),
                        packetStride = packetStride,
                        virtualPacketCount = packets,
                        virtualStartOffset = cursor,
                    ),
                )
                cursor += packets * TS_PACKET_SIZE.toLong()
            }
            segments = built
            totalSize = cursor
        }

        private fun openSegment(index: Int): RandomAccessFile {
            if (cachedIndex == index) {
                cachedRaf?.let { return it }
            }
            try {
                cachedRaf?.close()
            } catch (_: Exception) {
            }
            val raf = RandomAccessFile(segments[index].file, "r")
            cachedIndex = index
            cachedRaf = raf
            return raf
        }

        private fun findSegmentIndex(position: Long): Int {
            var low = 0
            var high = segments.size - 1
            while (low <= high) {
                val mid = (low + high) ushr 1
                val seg = segments[mid]
                val end = seg.virtualStartOffset + seg.virtualPacketCount * TS_PACKET_SIZE.toLong()
                when {
                    position < seg.virtualStartOffset -> high = mid - 1
                    position >= end -> low = mid + 1
                    else -> return mid
                }
            }
            return -1
        }

        @Synchronized
        override fun readAt(position: Long, buffer: ByteArray, offset: Int, size: Int): Int {
            if (position < 0L || position >= totalSize) return -1
            if (size == 0) return 0
            var remaining = minOf(size.toLong(), totalSize - position).toInt()
            var virtualPos = position
            var destOffset = offset
            var totalRead = 0

            while (remaining > 0) {
                val segIndex = findSegmentIndex(virtualPos)
                if (segIndex < 0) break
                val seg = segments[segIndex]
                val raf = openSegment(segIndex)
                val relPos = virtualPos - seg.virtualStartOffset
                if (seg.packetStride == TS_PACKET_SIZE) {
                    val segBytes = seg.virtualPacketCount * TS_PACKET_SIZE.toLong()
                    val toRead = minOf(remaining.toLong(), segBytes - relPos).toInt()
                    raf.seek(seg.syncOffset + relPos)
                    val read = raf.read(buffer, destOffset, toRead)
                    if (read <= 0) break
                    destOffset += read
                    virtualPos += read.toLong()
                    remaining -= read
                    totalRead += read
                } else {
                    val packetIndex = relPos / TS_PACKET_SIZE.toLong()
                    val offsetInPacket = (relPos % TS_PACKET_SIZE.toLong()).toInt()
                    val toRead = minOf(remaining, TS_PACKET_SIZE - offsetInPacket)
                    val physicalPos = seg.syncOffset + packetIndex * seg.packetStride.toLong() + offsetInPacket.toLong()
                    raf.seek(physicalPos)
                    val read = raf.read(buffer, destOffset, toRead)
                    if (read <= 0) break
                    destOffset += read
                    virtualPos += read.toLong()
                    remaining -= read
                    totalRead += read
                }
            }
            return if (totalRead > 0) totalRead else -1
        }

        @Synchronized
        override fun getSize(): Long = totalSize

        @Synchronized
        override fun close() {
            try {
                cachedRaf?.close()
            } catch (_: Exception) {
            }
            cachedRaf = null
            cachedIndex = -1
        }
    }

    private fun writeStrippedTempFile(
        rawSegments: List<Pair<File, Int>>,
        packetStride: Int,
        target: File,
        cancelled: AtomicBoolean,
    ) {
        val packetBuffer = ByteArray(packetStride)
        FileOutputStream(target).use { output ->
            for ((file, syncOffset) in rawSegments) {
                checkCancelled(cancelled)
                FileInputStream(file).use { input ->
                    var toSkip = syncOffset.toLong()
                    while (toSkip > 0L) {
                        val skipped = input.skip(toSkip)
                        if (skipped <= 0L) {
                            if (input.read() == -1) break
                            toSkip--
                        } else {
                            toSkip -= skipped
                        }
                    }
                    if (packetStride == TS_PACKET_SIZE) {
                        val buf = ByteArray(COPY_BUFFER_SIZE)
                        while (true) {
                            checkCancelled(cancelled)
                            val n = input.read(buf)
                            if (n <= 0) break
                            output.write(buf, 0, n)
                        }
                    } else {
                        while (true) {
                            checkCancelled(cancelled)
                            var filled = 0
                            while (filled < packetStride) {
                                val n = input.read(packetBuffer, filled, packetStride - filled)
                                if (n <= 0) break
                                filled += n
                            }
                            if (filled < TS_PACKET_SIZE) break
                            output.write(packetBuffer, 0, TS_PACKET_SIZE)
                        }
                    }
                }
            }
            output.flush()
        }
    }

    private fun openTransportExtractor(
        rawSegments: List<Pair<File, Int>>,
        packetStride: Int,
        tempDir: File,
        cancelled: AtomicBoolean,
    ): Pair<MediaExtractor, File?> {
        val dataSource = AlignedTransportMediaDataSource(rawSegments, packetStride)
        if (dataSource.size <= 0L) {
            dataSource.close()
            throw IllegalStateException("未找到可封装的视频数据")
        }
        val extractor = MediaExtractor()
        try {
            extractor.setDataSource(dataSource)
            return Pair(extractor, null)
        } catch (_: Exception) {
            extractor.release()
            dataSource.close()
        }

        // Vendor ROM fallback: materialize a stripped contiguous .ts file and reopen by path.
        val strippedFile = File(tempDir, "stripped-${UUID.randomUUID()}.ts")
        try {
            writeStrippedTempFile(rawSegments, packetStride, strippedFile, cancelled)
            val fallbackExtractor = MediaExtractor()
            fallbackExtractor.setDataSource(strippedFile.absolutePath)
            return Pair(fallbackExtractor, strippedFile)
        } catch (error: Exception) {
            strippedFile.delete()
            throw error
        }
    }

    private data class SelectedTracks(
        val videoIndex: Int,
        val videoFormat: MediaFormat,
        val audioIndex: Int,
        val audioFormat: MediaFormat?,
        val hasUnsupportedAudioOnly: Boolean,
    )

    private fun selectTracks(extractor: MediaExtractor): SelectedTracks {
        var videoIndex = -1
        var videoFormat: MediaFormat? = null
        var audioIndex = -1
        var audioFormat: MediaFormat? = null
        var hasAnyAudio = false

        for (i in 0 until extractor.trackCount) {
            val format = extractor.getTrackFormat(i)
            val mime = format.getString(MediaFormat.KEY_MIME)?.lowercase() ?: continue
            if (videoIndex < 0 && mime in COMPATIBLE_VIDEO_MIMES) {
                videoIndex = i
                videoFormat = format
            } else if (mime.startsWith("audio/")) {
                hasAnyAudio = true
                if (audioIndex < 0 && mime in COMPATIBLE_AUDIO_MIMES) {
                    audioIndex = i
                    audioFormat = format
                }
            }
        }
        if (videoIndex < 0 || videoFormat == null) {
            throw IllegalStateException("未找到可封装的视频轨道")
        }
        val hasUnsupportedAudioOnly = hasAnyAudio && audioIndex < 0
        return SelectedTracks(
            videoIndex = videoIndex,
            videoFormat = videoFormat,
            audioIndex = audioIndex,
            audioFormat = audioFormat,
            hasUnsupportedAudioOnly = hasUnsupportedAudioOnly,
        )
    }

    private fun estimateDurationUs(tracks: SelectedTracks): Long {
        val videoDur = if (tracks.videoFormat.containsKey(MediaFormat.KEY_DURATION)) {
            tracks.videoFormat.getLong(MediaFormat.KEY_DURATION)
        } else {
            0L
        }
        val audioDur = if (tracks.audioFormat != null && tracks.audioFormat.containsKey(MediaFormat.KEY_DURATION)) {
            tracks.audioFormat.getLong(MediaFormat.KEY_DURATION)
        } else {
            0L
        }
        return maxOf(videoDur, audioDur)
    }

    private fun remuxExtractorPassthrough(
        extractor: MediaExtractor,
        outputPath: String,
        cancelled: AtomicBoolean,
        onProgress: (Int) -> Unit,
    ) {
        val tracks = selectTracks(extractor)
        if (tracks.hasUnsupportedAudioOnly) {
            throw IllegalStateException("此视频的音轨需要转码")
        }
        val totalDurationUs = estimateDurationUs(tracks)
        val muxer = MediaMuxer(outputPath, MediaMuxer.OutputFormat.MUXER_OUTPUT_MPEG_4)
        var muxerStarted = false
        try {
            extractor.selectTrack(tracks.videoIndex)
            val muxVideoTrack = muxer.addTrack(tracks.videoFormat)
            var muxAudioTrack = -1
            if (tracks.audioIndex >= 0 && tracks.audioFormat != null) {
                extractor.selectTrack(tracks.audioIndex)
                muxAudioTrack = muxer.addTrack(tracks.audioFormat)
            }
            muxer.start()
            muxerStarted = true

            val buffer = ByteBuffer.allocate(MUX_BUFFER_SIZE)
            val info = MediaCodec.BufferInfo()
            var lastVideoPts = -1L
            var lastAudioPts = -1L
            var firstPts = -1L
            var lastPercent = -1

            while (true) {
                checkCancelled(cancelled)
                val trackIndex = extractor.sampleTrackIndex
                if (trackIndex < 0) break

                val sampleSize = extractor.readSampleData(buffer, 0)
                if (sampleSize < 0) break

                val rawPts = extractor.sampleTime
                if (firstPts < 0L && rawPts >= 0L) {
                    firstPts = rawPts
                }
                var normalizedPts = if (rawPts >= 0L && firstPts >= 0L) {
                    (rawPts - firstPts).coerceAtLeast(0L)
                } else {
                    0L
                }

                val targetTrack: Int
                if (trackIndex == tracks.videoIndex) {
                    targetTrack = muxVideoTrack
                    if (normalizedPts <= lastVideoPts) {
                        normalizedPts = lastVideoPts + 1L
                    }
                    lastVideoPts = normalizedPts
                } else if (trackIndex == tracks.audioIndex && muxAudioTrack >= 0) {
                    targetTrack = muxAudioTrack
                    if (normalizedPts <= lastAudioPts) {
                        normalizedPts = lastAudioPts + 1L
                    }
                    lastAudioPts = normalizedPts
                } else {
                    extractor.advance()
                    continue
                }

                info.offset = 0
                info.size = sampleSize
                info.presentationTimeUs = normalizedPts
                info.flags = if ((extractor.sampleFlags and MediaExtractor.SAMPLE_FLAG_SYNC) != 0) {
                    MediaCodec.BUFFER_FLAG_KEY_FRAME
                } else {
                    0
                }
                muxer.writeSampleData(targetTrack, buffer, info)
                extractor.advance()

                if (totalDurationUs > 0L) {
                    val percent = minOf(99, ((normalizedPts * 100L) / totalDurationUs).toInt())
                    if (percent > lastPercent) {
                        lastPercent = percent
                        onProgress(percent)
                    }
                }
            }
            if (lastVideoPts < 0L) {
                throw IllegalStateException("未找到可封装的视频帧")
            }
        } finally {
            try {
                if (muxerStarted) {
                    muxer.stop()
                }
            } catch (_: Exception) {
            }
            try {
                muxer.release()
            } catch (_: Exception) {
            }
        }
    }

    fun remuxHLS(
        initSegmentPath: String?,
        segments: List<Pair<String, Boolean>>,
        isFmp4: Boolean,
        outputPath: String,
        operationId: String,
        onProgress: (String, Int) -> Unit,
    ) {
        if (segments.isEmpty()) {
            throw IllegalStateException("没有可封装的视频分片")
        }
        val outputFile = File(outputPath)
        outputFile.parentFile?.mkdirs()
        if (outputFile.exists()) outputFile.delete()

        val tempDir = File(outputFile.parentFile, "mux-tmp-${UUID.randomUUID()}")
        tempDir.mkdirs()
        val cancelled = beginOperation(operationId)
        try {
            if (isFmp4) {
                remuxFmp4(initSegmentPath, segments, outputFile, tempDir, cancelled, onProgress)
            } else {
                remuxMpegTsRuns(segments, outputFile, tempDir, cancelled, onProgress)
            }
            onProgress("remuxing", 100)
        } catch (error: Exception) {
            outputFile.delete()
            throw error
        } finally {
            endOperation(operationId)
            tempDir.deleteRecursively()
        }
    }

    private fun remuxFmp4(
        initSegmentPath: String?,
        segments: List<Pair<String, Boolean>>,
        outputFile: File,
        tempDir: File,
        cancelled: AtomicBoolean,
        onProgress: (String, Int) -> Unit,
    ) {
        val assembledFile = File(tempDir, "assembled-${UUID.randomUUID()}.mp4")
        val copyBuf = ByteArray(COPY_BUFFER_SIZE)
        FileOutputStream(assembledFile).use { output ->
            if (!initSegmentPath.isNullOrEmpty()) {
                val initFile = File(initSegmentPath)
                if (initFile.isFile) {
                    FileInputStream(initFile).use { input ->
                        while (true) {
                            checkCancelled(cancelled)
                            val n = input.read(copyBuf)
                            if (n <= 0) break
                            output.write(copyBuf, 0, n)
                        }
                    }
                }
            }
            segments.forEachIndexed { index, (path, _) ->
                checkCancelled(cancelled)
                val segFile = File(path)
                FileInputStream(segFile).use { input ->
                    while (true) {
                        checkCancelled(cancelled)
                        val n = input.read(copyBuf)
                        if (n <= 0) break
                        output.write(copyBuf, 0, n)
                    }
                }
                val percent = (((index + 1).toDouble() / segments.size.toDouble()) * 60.0).toInt()
                onProgress("remuxing", percent.coerceIn(0, 60))
            }
            output.flush()
        }

        val extractor = MediaExtractor()
        try {
            extractor.setDataSource(assembledFile.absolutePath)
            remuxExtractorPassthrough(extractor, outputFile.absolutePath, cancelled) { p ->
                val mapped = 60 + ((p * 40) / 100)
                onProgress("remuxing", mapped.coerceIn(60, 99))
            }
        } catch (error: CancellationException) {
            throw error
        } catch (_: Exception) {
            if (outputFile.exists()) outputFile.delete()
            if (!assembledFile.renameTo(outputFile)) {
                assembledFile.copyTo(outputFile, overwrite = true)
            }
        } finally {
            extractor.release()
            if (assembledFile.exists()) assembledFile.delete()
        }
    }

    private fun remuxMpegTsRuns(
        segments: List<Pair<String, Boolean>>,
        outputFile: File,
        tempDir: File,
        cancelled: AtomicBoolean,
        onProgress: (String, Int) -> Unit,
    ) {
        val runs = ArrayList<MutableList<File>>()
        for ((path, hasDiscontinuity) in segments) {
            val file = File(path)
            if (!file.isFile) continue
            if (runs.isEmpty() || hasDiscontinuity) {
                runs.add(ArrayList())
            }
            runs.last().add(file)
        }
        if (runs.isEmpty()) {
            throw IllegalStateException("没有可封装的视频分片")
        }

        val totalBytes = runs.sumOf { list -> list.sumOf { it.length() } }.coerceAtLeast(1L)
        var completedBytes = 0L

        val muxer = MediaMuxer(outputFile.absolutePath, MediaMuxer.OutputFormat.MUXER_OUTPUT_MPEG_4)
        var muxerStarted = false
        var muxVideoTrack = -1
        var muxAudioTrack = -1
        var maxWrittenPtsUs = -1L
        var lastVideoPtsUs = -1L
        var lastAudioPtsUs = -1L
        val buffer = ByteBuffer.allocate(MUX_BUFFER_SIZE)
        val info = MediaCodec.BufferInfo()

        try {
            runs.forEachIndexed { runIndex, runFiles ->
                checkCancelled(cancelled)
                val runBytes = runFiles.sumOf { it.length() }.coerceAtLeast(1L)
                val rawSegments = ArrayList<Pair<File, Int>>(runFiles.size)
                for (file in runFiles) {
                    val sync = probeSyncOffset(file, TS_PACKET_SIZE)
                    rawSegments.add(Pair(file, if (sync >= 0) sync else 0))
                }

                val (extractor, tempStripped) = openTransportExtractor(
                    rawSegments = rawSegments,
                    packetStride = TS_PACKET_SIZE,
                    tempDir = tempDir,
                    cancelled = cancelled,
                )
                try {
                    val tracks = selectTracks(extractor)
                    if (tracks.hasUnsupportedAudioOnly) {
                        throw IllegalStateException("此视频的音轨需要转码")
                    }
                    extractor.selectTrack(tracks.videoIndex)
                    if (tracks.audioIndex >= 0 && muxAudioTrack >= 0 || (runIndex == 0 && tracks.audioIndex >= 0)) {
                        extractor.selectTrack(tracks.audioIndex)
                    }

                    if (!muxerStarted) {
                        muxVideoTrack = muxer.addTrack(tracks.videoFormat)
                        if (tracks.audioIndex >= 0 && tracks.audioFormat != null) {
                            muxAudioTrack = muxer.addTrack(tracks.audioFormat)
                        }
                        muxer.start()
                        muxerStarted = true
                    }

                    val runDurationUs = estimateDurationUs(tracks)
                    var runOffsetUs = 0L
                    var runFirstPtsUs = -1L
                    var lastPercent = -1

                    while (true) {
                        checkCancelled(cancelled)
                        val trackIndex = extractor.sampleTrackIndex
                        if (trackIndex < 0) break

                        val sampleSize = extractor.readSampleData(buffer, 0)
                        if (sampleSize < 0) break

                        val rawPts = extractor.sampleTime
                        if (runFirstPtsUs < 0L && rawPts >= 0L) {
                            runFirstPtsUs = rawPts
                            runOffsetUs = if (maxWrittenPtsUs < 0L) {
                                -runFirstPtsUs
                            } else {
                                (maxWrittenPtsUs + DISCONTINUITY_GAP_US) - runFirstPtsUs
                            }
                        }

                        var pts = if (rawPts >= 0L && runFirstPtsUs >= 0L) {
                            (rawPts + runOffsetUs).coerceAtLeast(0L)
                        } else {
                            (maxWrittenPtsUs + 1L).coerceAtLeast(0L)
                        }

                        val targetTrack: Int
                        if (trackIndex == tracks.videoIndex) {
                            targetTrack = muxVideoTrack
                            if (pts <= lastVideoPtsUs) {
                                pts = lastVideoPtsUs + 1L
                            }
                            lastVideoPtsUs = pts
                        } else if (trackIndex == tracks.audioIndex && muxAudioTrack >= 0) {
                            targetTrack = muxAudioTrack
                            if (pts <= lastAudioPtsUs) {
                                pts = lastAudioPtsUs + 1L
                            }
                            lastAudioPtsUs = pts
                        } else {
                            extractor.advance()
                            continue
                        }

                        if (pts > maxWrittenPtsUs) {
                            maxWrittenPtsUs = pts
                        }

                        info.offset = 0
                        info.size = sampleSize
                        info.presentationTimeUs = pts
                        info.flags = if ((extractor.sampleFlags and MediaExtractor.SAMPLE_FLAG_SYNC) != 0) {
                            MediaCodec.BUFFER_FLAG_KEY_FRAME
                        } else {
                            0
                        }
                        muxer.writeSampleData(targetTrack, buffer, info)
                        extractor.advance()

                        if (runDurationUs > 0L && runFirstPtsUs >= 0L) {
                            val runFraction = ((rawPts - runFirstPtsUs).toDouble() / runDurationUs.toDouble())
                                .coerceIn(0.0, 1.0)
                            val overall = ((completedBytes + runBytes * runFraction) / totalBytes.toDouble() * 99.0)
                                .toInt()
                                .coerceIn(0, 99)
                            if (overall > lastPercent) {
                                lastPercent = overall
                                onProgress("remuxing", overall)
                            }
                        }
                    }
                    completedBytes += runBytes
                    val afterRun = ((completedBytes.toDouble() / totalBytes.toDouble()) * 99.0)
                        .toInt()
                        .coerceIn(0, 99)
                    onProgress("remuxing", afterRun)
                } finally {
                    extractor.release()
                    tempStripped?.delete()
                }
            }
            if (!muxerStarted || lastVideoPtsUs < 0L) {
                throw IllegalStateException("未找到可封装的视频轨道")
            }
        } finally {
            try {
                if (muxerStarted) {
                    muxer.stop()
                }
            } catch (_: Exception) {
            }
            try {
                muxer.release()
            } catch (_: Exception) {
            }
        }
    }

    fun isGalleryCompatibleMp4(filePath: String): Boolean {
        val file = File(filePath)
        if (!file.isFile || file.length() < 12L) return false
        val header = ByteArray(12)
        val count = FileInputStream(file).use { it.read(header) }
        if (count < 8) return false
        val box = String(header, 4, 4, Charsets.US_ASCII)
        if (box != "ftyp") return false

        val extractor = MediaExtractor()
        return try {
            extractor.setDataSource(file.absolutePath)
            val tracks = selectTracks(extractor)
            !tracks.hasUnsupportedAudioOnly
        } catch (_: Exception) {
            false
        } finally {
            extractor.release()
        }
    }

    fun remuxFileToMp4(
        inputPath: String,
        outputPath: String,
        isTransportStream: Boolean,
        syncOffset: Int,
        packetStride: Int,
        operationId: String,
        onProgress: (Int) -> Unit,
    ) {
        val inputFile = File(inputPath)
        if (!inputFile.isFile) {
            throw IllegalStateException("本地视频文件不存在")
        }
        val outputFile = File(outputPath)
        outputFile.parentFile?.mkdirs()
        if (outputFile.exists()) outputFile.delete()

        val tempDir = File(outputFile.parentFile, "remux-file-${UUID.randomUUID()}")
        tempDir.mkdirs()
        val cancelled = beginOperation(operationId)
        try {
            if (isTransportStream) {
                val safeStride = if (packetStride == TS_PACKET_SIZE + 4) TS_PACKET_SIZE + 4 else TS_PACKET_SIZE
                val safeOffset = syncOffset.coerceAtLeast(0)
                val (extractor, tempStripped) = openTransportExtractor(
                    rawSegments = listOf(Pair(inputFile, safeOffset)),
                    packetStride = safeStride,
                    tempDir = tempDir,
                    cancelled = cancelled,
                )
                try {
                    remuxExtractorPassthrough(extractor, outputFile.absolutePath, cancelled, onProgress)
                } finally {
                    extractor.release()
                    tempStripped?.delete()
                }
            } else {
                val extractor = MediaExtractor()
                try {
                    extractor.setDataSource(inputFile.absolutePath)
                    remuxExtractorPassthrough(extractor, outputFile.absolutePath, cancelled, onProgress)
                } finally {
                    extractor.release()
                }
            }
            onProgress(100)
        } catch (error: Exception) {
            outputFile.delete()
            throw error
        } finally {
            endOperation(operationId)
            tempDir.deleteRecursively()
        }
    }

    fun saveVideoToGallery(
        context: Context,
        sourcePath: String,
        displayName: String,
        isTransportStream: Boolean,
        syncOffset: Int,
        packetStride: Int,
        operationId: String,
        onProgress: (String, Int) -> Unit,
    ) {
        val sourceFile = File(sourcePath)
        if (!sourceFile.isFile) {
            throw IllegalStateException("本地视频文件不存在")
        }

        val ext = sourceFile.extension.lowercase()
        val directCompatible = !isTransportStream &&
            ext !in STREAM_EXTENSIONS &&
            isGalleryCompatibleMp4(sourceFile.absolutePath)

        val tempDir = File(context.cacheDir, "BgmPhotos-${UUID.randomUUID()}")
        try {
            val fileToInsert: File
            if (directCompatible) {
                fileToInsert = sourceFile
            } else {
                tempDir.mkdirs()
                val remuxedFile = File(tempDir, "remuxed.mp4")
                onProgress("remuxing", 0)
                remuxFileToMp4(
                    inputPath = sourceFile.absolutePath,
                    outputPath = remuxedFile.absolutePath,
                    isTransportStream = isTransportStream,
                    syncOffset = syncOffset,
                    packetStride = packetStride,
                    operationId = operationId,
                    onProgress = { percent -> onProgress("remuxing", percent) },
                )
                if (!isGalleryCompatibleMp4(remuxedFile.absolutePath)) {
                    throw IllegalStateException("封装后的视频仍不受系统相册支持")
                }
                fileToInsert = remuxedFile
            }

            onProgress("saving", 100)
            insertIntoMediaStore(context, fileToInsert, ensureMp4FileName(displayName))
        } finally {
            if (tempDir.exists()) {
                tempDir.deleteRecursively()
            }
        }
    }

    private fun ensureMp4FileName(raw: String): String {
        val trimmed = raw.trim().ifEmpty { "video" }
        val dot = trimmed.lastIndexOf('.')
        val stem = if (dot > 0) trimmed.substring(0, dot) else trimmed
        val safeStem = stem
            .replace(Regex("[\\\\/:*?\"<>|\\r\\n\\t]"), "_")
            .trim('.', ' ')
            .ifEmpty { "video" }
        return "$safeStem.mp4"
    }

    private fun insertIntoMediaStore(context: Context, file: File, fileName: String) {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            val resolver = context.contentResolver
            val values = ContentValues().apply {
                put(MediaStore.Video.Media.DISPLAY_NAME, fileName)
                put(MediaStore.Video.Media.MIME_TYPE, "video/mp4")
                put(
                    MediaStore.Video.Media.RELATIVE_PATH,
                    "${Environment.DIRECTORY_MOVIES}/$GALLERY_ALBUM_NAME",
                )
                put(MediaStore.Video.Media.IS_PENDING, 1)
            }
            val uri = resolver.insert(MediaStore.Video.Media.EXTERNAL_CONTENT_URI, values)
                ?: throw IllegalStateException("无法创建相册视频记录")
            try {
                resolver.openOutputStream(uri)?.use { output ->
                    FileInputStream(file).use { input ->
                        val buffer = ByteArray(COPY_BUFFER_SIZE)
                        while (true) {
                            val read = input.read(buffer)
                            if (read <= 0) break
                            output.write(buffer, 0, read)
                        }
                        output.flush()
                    }
                } ?: throw IllegalStateException("无法写入相册视频文件")
                val readyValues = ContentValues().apply {
                    put(MediaStore.Video.Media.IS_PENDING, 0)
                }
                resolver.update(uri, readyValues, null, null)
            } catch (error: Exception) {
                try {
                    resolver.delete(uri, null, null)
                } catch (_: Exception) {
                }
                throw error
            }
        } else {
            @Suppress("DEPRECATION")
            val moviesDir = Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_MOVIES)
            val albumDir = File(moviesDir, GALLERY_ALBUM_NAME)
            if (!albumDir.exists() && !albumDir.mkdirs()) {
                throw IllegalStateException("无法创建相册目录")
            }
            val targetFile = uniqueTargetFile(albumDir, fileName)
            FileInputStream(file).use { input ->
                FileOutputStream(targetFile).use { output ->
                    val buffer = ByteArray(COPY_BUFFER_SIZE)
                    while (true) {
                        val read = input.read(buffer)
                        if (read <= 0) break
                        output.write(buffer, 0, read)
                    }
                    output.flush()
                }
            }
            MediaScannerConnection.scanFile(
                context,
                arrayOf(targetFile.absolutePath),
                arrayOf("video/mp4"),
                null,
            )
        }
    }

    private fun uniqueTargetFile(directory: File, fileName: String): File {
        var candidate = File(directory, fileName)
        if (!candidate.exists()) return candidate
        val dot = fileName.lastIndexOf('.')
        val stem = if (dot > 0) fileName.substring(0, dot) else fileName
        val ext = if (dot > 0) fileName.substring(dot) else ""
        var index = 1
        while (candidate.exists()) {
            candidate = File(directory, "$stem ($index)$ext")
            index++
        }
        return candidate
    }
}
