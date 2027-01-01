package m20.bgm.downloader.v5

import android.Manifest
import android.app.Activity
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.PackageManager
import android.net.ConnectivityManager
import android.net.Proxy
import android.net.Uri
import android.os.Build
import android.provider.Settings
import androidx.core.app.ActivityCompat
import androidx.core.content.ContextCompat
import androidx.core.content.FileProvider
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.FileInputStream
import java.io.FileOutputStream
import java.util.concurrent.CancellationException

class MainActivity : FlutterActivity() {
    companion object {
        private const val APP_INFO_CHANNEL = "m20.bgm.downloader.v5/app_info"
        private const val SYSTEM_PROXY_CHANNEL = "m20.bgm.downloader.v5/system_proxy"
        private const val EXTERNAL_URL_CHANNEL = "m20.bgm.downloader.v5/external_url"
        private const val SHARE_CHANNEL = "m20.bgm.downloader.v5/share"
        private const val FILE_PICKER_CHANNEL = "m20.bgm.downloader.v5/file_picker"
        private const val DOWNLOAD_MEDIA_CHANNEL = "m20.bgm.downloader.v5/download_media"
        private const val REQUEST_CODE_PICK_ZIP = 6011
        private const val REQUEST_CODE_SAVE_FILE = 6012
        private const val REQUEST_CODE_GALLERY_PERMISSION = 6013
        private const val MAX_PICKED_ZIP_BYTES = 64L * 1024L * 1024L
        private const val STREAM_COPY_BUFFER_BYTES = 64 * 1024
    }

    private data class PendingSaveRequest(
        val sourcePath: String,
        val result: MethodChannel.Result,
    )

    private data class PendingGalleryRequest(
        val sourcePath: String,
        val displayName: String,
        val isTransportStream: Boolean,
        val syncOffset: Int,
        val packetStride: Int,
        val operationId: String,
        val result: MethodChannel.Result,
    )

    private var appInfoChannel: MethodChannel? = null
    private var proxyChannel: MethodChannel? = null
    private var externalUrlChannel: MethodChannel? = null
    private var shareChannel: MethodChannel? = null
    private var filePickerChannel: MethodChannel? = null
    private var downloadMediaChannel: MethodChannel? = null
    private var pendingZipPickerResult: MethodChannel.Result? = null
    private var pendingSaveRequest: PendingSaveRequest? = null
    private var pendingGalleryRequest: PendingGalleryRequest? = null
    private var proxyChangeReceiver: BroadcastReceiver? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val messenger = flutterEngine.dartExecutor.binaryMessenger

        appInfoChannel = MethodChannel(messenger, APP_INFO_CHANNEL).apply {
            setMethodCallHandler { call, result ->
                when (call.method) {
                    "getInstalledAppVersion" -> result.success(readInstalledAppVersion())
                    else -> result.notImplemented()
                }
            }
        }

        val channel = MethodChannel(messenger, SYSTEM_PROXY_CHANNEL)
        proxyChannel = channel
        channel.setMethodCallHandler { call, result ->
            when (call.method) {
                "getSystemProxy" -> result.success(readSystemProxy())
                else -> result.notImplemented()
            }
        }

        val urlChannel = MethodChannel(messenger, EXTERNAL_URL_CHANNEL)
        externalUrlChannel = urlChannel
        urlChannel.setMethodCallHandler { call, result ->
            when (call.method) {
                "openExternalUrl" -> {
                    val rawUrl = call.argument<String>("url")
                    result.success(openExternalUrl(rawUrl))
                }
                else -> result.notImplemented()
            }
        }

        val shareMethodChannel = MethodChannel(messenger, SHARE_CHANNEL)
        shareChannel = shareMethodChannel
        shareMethodChannel.setMethodCallHandler { call, result ->
            when (call.method) {
                "shareText" -> {
                    val text = call.argument<String>("text")
                    val title = call.argument<String>("title")
                    result.success(shareText(text, title))
                }
                "shareFile" -> {
                    val path = call.argument<String>("path")
                    val mimeType = call.argument<String>("mimeType")
                    val title = call.argument<String>("title")
                    result.success(shareFile(path, mimeType, title))
                }
                else -> result.notImplemented()
            }
        }

        val pickerChannel = MethodChannel(messenger, FILE_PICKER_CHANNEL)
        filePickerChannel = pickerChannel
        pickerChannel.setMethodCallHandler { call, result ->
            when (call.method) {
                "pickZipFile" -> launchZipPicker(result, call.argument<Boolean>("allowJson") == true)
                "saveFile" -> launchSaveFile(
                    sourcePath = call.argument<String>("sourcePath"),
                    fileName = call.argument<String>("fileName"),
                    mimeType = call.argument<String>("mimeType"),
                    result = result,
                )
                else -> result.notImplemented()
            }
        }

        val mediaChannel = MethodChannel(messenger, DOWNLOAD_MEDIA_CHANNEL)
        downloadMediaChannel = mediaChannel
        mediaChannel.setMethodCallHandler { call, result ->
            when (call.method) {
                "remuxHLS" -> handleRemuxHLS(call.arguments, result)
                "saveVideoToGallery" -> handleSaveVideoToGallery(call.arguments, result)
                "cancelOperation" -> {
                    val operationId = call.argument<String>("operationId")
                    if (!operationId.isNullOrEmpty()) {
                        VideoMediaHelper.cancelOperation(operationId)
                    }
                    result.success(null)
                }
                "openAppSettings" -> result.success(openAppSettings())
                else -> result.notImplemented()
            }
        }

        registerProxyChangeReceiver()
    }

    @Suppress("DEPRECATION")
    private fun readInstalledAppVersion(): Map<String, Any?>? {
        val info = try {
            packageManager.getPackageInfo(packageName, 0)
        } catch (_: PackageManager.NameNotFoundException) {
            return null
        }
        val code = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
            info.longVersionCode
        } else {
            info.versionCode.toLong()
        }
        return mapOf("versionName" to info.versionName, "versionCode" to code)
    }

    private fun launchZipPicker(result: MethodChannel.Result, allowJson: Boolean) {
        if (pendingZipPickerResult != null) {
            result.error("ALREADY_ACTIVE", "File picker is already active", null)
            return
        }
        pendingZipPickerResult = result
        try {
            val intent = Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
                addCategory(Intent.CATEGORY_OPENABLE)
                type = "*/*"
                val types = mutableListOf(
                    "application/zip",
                    "application/x-zip-compressed",
                    "application/octet-stream",
                )
                if (allowJson) {
                    types.add("application/json")
                    types.add("text/json")
                }
                putExtra(Intent.EXTRA_MIME_TYPES, types.toTypedArray())
            }
            @Suppress("DEPRECATION")
            startActivityForResult(intent, REQUEST_CODE_PICK_ZIP)
        } catch (error: Exception) {
            pendingZipPickerResult = null
            result.error("LAUNCH_FAILED", error.localizedMessage ?: "Failed to open file picker", null)
        }
    }

    private fun launchSaveFile(
        sourcePath: String?,
        fileName: String?,
        mimeType: String?,
        result: MethodChannel.Result,
    ) {
        if (pendingSaveRequest != null) {
            result.error("ALREADY_ACTIVE", "File save picker is already active", null)
            return
        }
        val trimmedPath = sourcePath?.trim()
        if (trimmedPath.isNullOrEmpty() || !File(trimmedPath).isFile) {
            result.error("SOURCE_MISSING", "本地视频文件不存在。", null)
            return
        }
        val safeName = fileName?.trim().takeUnless { it.isNullOrEmpty() } ?: File(trimmedPath).name
        val safeMime = mimeType?.trim().takeUnless { it.isNullOrEmpty() } ?: "application/octet-stream"
        pendingSaveRequest = PendingSaveRequest(sourcePath = trimmedPath, result = result)
        try {
            val intent = Intent(Intent.ACTION_CREATE_DOCUMENT).apply {
                addCategory(Intent.CATEGORY_OPENABLE)
                type = safeMime
                putExtra(Intent.EXTRA_TITLE, safeName)
            }
            @Suppress("DEPRECATION")
            startActivityForResult(intent, REQUEST_CODE_SAVE_FILE)
        } catch (error: Exception) {
            pendingSaveRequest = null
            result.error("LAUNCH_FAILED", error.localizedMessage ?: "Failed to open save picker", null)
        }
    }

    private fun handleRemuxHLS(rawArgs: Any?, result: MethodChannel.Result) {
        @Suppress("UNCHECKED_CAST")
        val args = rawArgs as? Map<String, Any?> ?: run {
            result.error("INVALID_ARGS", "Missing arguments", null)
            return
        }
        val outputPath = (args["outputPath"] as? String)?.trim()
        val operationId = (args["operationId"] as? String)?.trim()
        val initSegmentPath = args["initSegmentPath"] as? String
        val isFmp4 = args["isFmp4"] == true
        @Suppress("UNCHECKED_CAST")
        val rawSegments = args["segments"] as? List<Map<String, Any?>>
        if (outputPath.isNullOrEmpty() || operationId.isNullOrEmpty() || rawSegments == null) {
            result.error("INVALID_ARGS", "Invalid remux arguments", null)
            return
        }
        val segments = rawSegments.mapNotNull { entry ->
            val path = entry["path"] as? String ?: return@mapNotNull null
            val hasDiscontinuity = entry["hasDiscontinuity"] == true
            Pair(path, hasDiscontinuity)
        }
        Thread {
            try {
                VideoMediaHelper.remuxHLS(
                    initSegmentPath = initSegmentPath,
                    segments = segments,
                    isFmp4 = isFmp4,
                    outputPath = outputPath,
                    operationId = operationId,
                    onProgress = { stage, percent ->
                        runOnUiThread {
                            downloadMediaChannel?.invokeMethod(
                                "onProgress",
                                mapOf(
                                    "operationId" to operationId,
                                    "stage" to stage,
                                    "percent" to percent,
                                ),
                            )
                        }
                    },
                )
                runOnUiThread { result.success(outputPath) }
            } catch (_: CancellationException) {
                runOnUiThread { result.error("CANCELLED", "操作已取消", null) }
            } catch (error: Exception) {
                runOnUiThread {
                    result.error("MUX_FAILED", error.localizedMessage ?: "视频封装失败", null)
                }
            }
        }.start()
    }

    private fun handleSaveVideoToGallery(rawArgs: Any?, result: MethodChannel.Result) {
        @Suppress("UNCHECKED_CAST")
        val args = rawArgs as? Map<String, Any?> ?: run {
            result.error("INVALID_ARGS", "Missing arguments", null)
            return
        }
        val sourcePath = (args["sourcePath"] as? String)?.trim()
        val displayName = (args["displayName"] as? String)?.trim().takeUnless { it.isNullOrEmpty() } ?: "video.mp4"
        val isTransportStream = args["isTransportStream"] == true
        val syncOffset = (args["syncOffset"] as? Number)?.toInt() ?: 0
        val packetStride = (args["packetStride"] as? Number)?.toInt() ?: 188
        val operationId = (args["operationId"] as? String)?.trim()
        if (sourcePath.isNullOrEmpty() || operationId.isNullOrEmpty()) {
            result.error("INVALID_ARGS", "Invalid gallery save arguments", null)
            return
        }
        val request = PendingGalleryRequest(
            sourcePath = sourcePath,
            displayName = displayName,
            isTransportStream = isTransportStream,
            syncOffset = syncOffset,
            packetStride = packetStride,
            operationId = operationId,
            result = result,
        )
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) {
            val granted = ContextCompat.checkSelfPermission(
                this,
                Manifest.permission.WRITE_EXTERNAL_STORAGE,
            ) == PackageManager.PERMISSION_GRANTED
            if (!granted) {
                if (pendingGalleryRequest != null) {
                    result.error("ALREADY_ACTIVE", "Gallery permission request is already active", null)
                    return
                }
                pendingGalleryRequest = request
                ActivityCompat.requestPermissions(
                    this,
                    arrayOf(Manifest.permission.WRITE_EXTERNAL_STORAGE),
                    REQUEST_CODE_GALLERY_PERMISSION,
                )
                return
            }
        }
        runSaveVideoToGallery(request)
    }

    private fun runSaveVideoToGallery(request: PendingGalleryRequest) {
        val appContext = applicationContext
        Thread {
            try {
                VideoMediaHelper.saveVideoToGallery(
                    context = appContext,
                    sourcePath = request.sourcePath,
                    displayName = request.displayName,
                    isTransportStream = request.isTransportStream,
                    syncOffset = request.syncOffset,
                    packetStride = request.packetStride,
                    operationId = request.operationId,
                    onProgress = { stage, percent ->
                        runOnUiThread {
                            downloadMediaChannel?.invokeMethod(
                                "onProgress",
                                mapOf(
                                    "operationId" to request.operationId,
                                    "stage" to stage,
                                    "percent" to percent,
                                ),
                            )
                        }
                    },
                )
                runOnUiThread { request.result.success(true) }
            } catch (_: CancellationException) {
                runOnUiThread { request.result.error("CANCELLED", "操作已取消", null) }
            } catch (error: Exception) {
                runOnUiThread {
                    request.result.error("SAVE_FAILED", error.localizedMessage ?: "保存到相册失败", null)
                }
            }
        }.start()
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray,
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode != REQUEST_CODE_GALLERY_PERMISSION) return
        val pending = pendingGalleryRequest ?: return
        pendingGalleryRequest = null
        val granted = grantResults.isNotEmpty() && grantResults[0] == PackageManager.PERMISSION_GRANTED
        if (granted) {
            runSaveVideoToGallery(pending)
        } else {
            pending.result.error("PERMISSION_DENIED", "没有相册存储权限。", null)
        }
    }

    private fun openAppSettings(): Boolean {
        return try {
            val intent = Intent(
                Settings.ACTION_APPLICATION_DETAILS_SETTINGS,
                Uri.fromParts("package", packageName, null),
            ).apply {
                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            }
            startActivity(intent)
            true
        } catch (_: Exception) {
            false
        }
    }

    @Suppress("DEPRECATION")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode == REQUEST_CODE_SAVE_FILE) {
            val pending = pendingSaveRequest ?: return
            pendingSaveRequest = null
            val uri = data?.data
            if (resultCode != Activity.RESULT_OK || uri == null) {
                pending.result.success(false)
                return
            }
            val resolver = contentResolver
            val sourceFile = File(pending.sourcePath)
            Thread {
                try {
                    if (!sourceFile.isFile) {
                        throw IllegalStateException("本地视频文件不存在。")
                    }
                    val output = resolver.openOutputStream(uri)
                        ?: throw IllegalStateException("无法打开目标文件进行写入。")
                    output.use { outStream ->
                        FileInputStream(sourceFile).use { inStream ->
                            val buffer = ByteArray(STREAM_COPY_BUFFER_BYTES)
                            while (true) {
                                val read = inStream.read(buffer)
                                if (read <= 0) break
                                outStream.write(buffer, 0, read)
                            }
                            outStream.flush()
                        }
                    }
                    runOnUiThread {
                        pending.result.success(true)
                    }
                } catch (error: Exception) {
                    runOnUiThread {
                        pending.result.error(
                            "WRITE_FAILED",
                            error.localizedMessage ?: "Failed to save file",
                            null,
                        )
                    }
                }
            }.start()
            return
        }
        if (requestCode != REQUEST_CODE_PICK_ZIP) {
            return
        }
        val pending = pendingZipPickerResult ?: return
        pendingZipPickerResult = null
        val uri = data?.data
        if (resultCode != Activity.RESULT_OK || uri == null) {
            pending.success(null)
            return
        }
        val resolver = contentResolver
        val tempFile = File(cacheDir, "picked_source_${System.currentTimeMillis()}.zip")
        Thread {
            try {
                val input = resolver.openInputStream(uri)
                    ?: throw IllegalStateException("Unable to open selected file stream")
                input.use { stream ->
                    FileOutputStream(tempFile).use { output ->
                        val buffer = ByteArray(16 * 1024)
                        var totalBytes = 0L
                        while (true) {
                            val read = stream.read(buffer)
                            if (read <= 0) break
                            totalBytes += read
                            if (totalBytes > MAX_PICKED_ZIP_BYTES) {
                                throw IllegalStateException("所选文件大小超过 64 MiB 上限。")
                            }
                            output.write(buffer, 0, read)
                        }
                        output.flush()
                    }
                }
                runOnUiThread {
                    pending.success(tempFile.absolutePath)
                }
            } catch (error: Exception) {
                try {
                    if (tempFile.exists()) tempFile.delete()
                } catch (_: Exception) {
                }
                runOnUiThread {
                    pending.error("READ_FAILED", error.localizedMessage ?: "Failed to copy selected file", null)
                }
            }
        }.start()
    }

    override fun onResume() {
        super.onResume()
        notifySystemProxyChanged()
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        unregisterProxyChangeReceiver()
        appInfoChannel?.setMethodCallHandler(null)
        appInfoChannel = null
        proxyChannel?.setMethodCallHandler(null)
        proxyChannel = null
        externalUrlChannel?.setMethodCallHandler(null)
        externalUrlChannel = null
        shareChannel?.setMethodCallHandler(null)
        shareChannel = null
        filePickerChannel?.setMethodCallHandler(null)
        filePickerChannel = null
        downloadMediaChannel?.setMethodCallHandler(null)
        downloadMediaChannel = null
        pendingZipPickerResult = null
        pendingSaveRequest = null
        pendingGalleryRequest = null
        super.cleanUpFlutterEngine(flutterEngine)
    }

    override fun onDestroy() {
        unregisterProxyChangeReceiver()
        appInfoChannel?.setMethodCallHandler(null)
        appInfoChannel = null
        proxyChannel?.setMethodCallHandler(null)
        proxyChannel = null
        externalUrlChannel?.setMethodCallHandler(null)
        externalUrlChannel = null
        shareChannel?.setMethodCallHandler(null)
        shareChannel = null
        filePickerChannel?.setMethodCallHandler(null)
        filePickerChannel = null
        downloadMediaChannel?.setMethodCallHandler(null)
        downloadMediaChannel = null
        pendingZipPickerResult = null
        pendingSaveRequest = null
        pendingGalleryRequest = null
        super.onDestroy()
    }

    private fun shareText(text: String?, title: String?): Boolean {
        if (text.isNullOrEmpty()) {
            return false
        }
        return try {
            val sendIntent = Intent(Intent.ACTION_SEND).apply {
                type = "text/plain"
                putExtra(Intent.EXTRA_TEXT, text)
            }
            val chooser = Intent.createChooser(sendIntent, title).apply {
                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            }
            startActivity(chooser)
            true
        } catch (_: Exception) {
            false
        }
    }

    private fun shareFile(path: String?, mimeType: String?, title: String?): Boolean {
        val trimmedPath = path?.trim()
        if (trimmedPath.isNullOrEmpty()) {
            return false
        }
        val file = File(trimmedPath)
        if (!file.isFile) {
            return false
        }
        return try {
            val uri = FileProvider.getUriForFile(this, "$packageName.fileprovider", file)
            val sendIntent = Intent(Intent.ACTION_SEND).apply {
                type = if (mimeType.isNullOrBlank()) "text/plain" else mimeType
                putExtra(Intent.EXTRA_STREAM, uri)
                addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
            }
            val chooser = Intent.createChooser(sendIntent, title).apply {
                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
            }
            startActivity(chooser)
            true
        } catch (_: Exception) {
            false
        }
    }

    private fun openExternalUrl(rawUrl: String?): Boolean {
        val trimmed = rawUrl?.trim()
        if (trimmed.isNullOrEmpty()) {
            return false
        }
        return try {
            val intent = Intent(Intent.ACTION_VIEW, Uri.parse(trimmed)).apply {
                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            }
            startActivity(intent)
            true
        } catch (_: Exception) {
            false
        }
    }

    private fun registerProxyChangeReceiver() {
        if (proxyChangeReceiver != null) {
            return
        }
        val receiver = object : BroadcastReceiver() {
            override fun onReceive(context: Context?, intent: Intent?) {
                if (intent?.action == Proxy.PROXY_CHANGE_ACTION) {
                    notifySystemProxyChanged()
                }
            }
        }
        val filter = IntentFilter(Proxy.PROXY_CHANGE_ACTION)
        try {
            // Protected system broadcasts do not require export flags on Android 14+.
            registerReceiver(receiver, filter)
        } catch (_: SecurityException) {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                registerReceiver(receiver, filter, Context.RECEIVER_NOT_EXPORTED)
            } else {
                return
            }
        }
        proxyChangeReceiver = receiver
    }

    private fun unregisterProxyChangeReceiver() {
        val receiver = proxyChangeReceiver ?: return
        proxyChangeReceiver = null
        try {
            unregisterReceiver(receiver)
        } catch (_: IllegalArgumentException) {
            // Receiver was already unregistered.
        }
    }

    private fun notifySystemProxyChanged() {
        val channel = proxyChannel ?: return
        val proxy = readSystemProxy()
        runOnUiThread {
            channel.invokeMethod("onSystemProxyChanged", proxy)
        }
    }

    private fun readSystemProxy(): Map<String, Any>? {
        try {
            val connectivityManager =
                getSystemService(Context.CONNECTIVITY_SERVICE) as? ConnectivityManager
            val proxyInfo = connectivityManager?.defaultProxy
            val host = proxyInfo?.host?.trim()
            val port = proxyInfo?.port ?: -1
            if (!host.isNullOrEmpty() && port > 0) {
                val exclusions = proxyInfo?.exclusionList
                    ?.map { it.trim() }
                    ?.filter { it.isNotEmpty() }
                    ?: emptyList()
                return mapOf(
                    "host" to host,
                    "port" to port,
                    "exclusionList" to exclusions,
                )
            }
        } catch (_: SecurityException) {
            // Fall through to JVM system properties when network state access is unavailable.
        }

        val httpHost = System.getProperty("http.proxyHost")?.trim()
        val useHttp = !httpHost.isNullOrEmpty()
        val host = if (useHttp) httpHost else System.getProperty("https.proxyHost")?.trim()
        val rawPort = if (useHttp) {
            System.getProperty("http.proxyPort")
        } else {
            System.getProperty("https.proxyPort")
        }
        val port = rawPort?.trim()?.toIntOrNull()
        if (!host.isNullOrEmpty() && port != null && port > 0) {
            val exclusions = System.getProperty("http.nonProxyHosts")
                ?.split('|', ',')
                ?.map { it.trim() }
                ?.filter { it.isNotEmpty() }
                ?: emptyList()
            return mapOf(
                "host" to host,
                "port" to port,
                "exclusionList" to exclusions,
            )
        }

        return null
    }
}
