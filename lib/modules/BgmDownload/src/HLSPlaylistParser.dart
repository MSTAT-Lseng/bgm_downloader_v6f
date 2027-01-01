// BgmDownload
// Pure-Dart RFC 8216 HLS playlist parser supporting master and media playlists.

import 'dart:convert';
import 'dart:typed_data';

import 'DownloadError.dart';

final class HLSByteRange {
  final int length;
  final int? offset;

  const HLSByteRange({required this.length, this.offset});

  @override
  bool operator ==(Object other) =>
      other is HLSByteRange && other.length == length && other.offset == offset;

  @override
  int get hashCode => Object.hash(length, offset);
}

enum HLSKeyMethod { none, aes128 }

final class HLSKey {
  final HLSKeyMethod method;
  final Uri? uri;
  final Uint8List? explicitIV;

  const HLSKey({required this.method, this.uri, this.explicitIV});

  /// Returns the 16-byte initialization vector for [sequenceNumber].
  /// When the playlist omits `IV`, RFC 8216 defines it as the big-endian media
  /// sequence number.
  Uint8List resolvedIV(int sequenceNumber) {
    final explicit = explicitIV;
    if (explicit != null && explicit.length == 16) {
      return Uint8List.fromList(explicit);
    }
    final bytes = Uint8List(16);
    var value = sequenceNumber;
    for (var i = 15; i >= 8; i--) {
      bytes[i] = value & 0xFF;
      value >>= 8;
    }
    return bytes;
  }
}

final class HLSInitMap {
  final Uri uri;
  final HLSByteRange? byteRange;

  const HLSInitMap({required this.uri, this.byteRange});
}

final class HLSSegment {
  final Uri uri;
  final int sequenceNumber;
  final double duration;
  final HLSKey? key;
  final HLSByteRange? byteRange;
  final bool hasDiscontinuity;
  final HLSInitMap? initMap;

  const HLSSegment({
    required this.uri,
    required this.sequenceNumber,
    required this.duration,
    this.key,
    this.byteRange,
    this.hasDiscontinuity = false,
    this.initMap,
  });
}

final class HLSMasterVariant {
  final Uri uri;
  final int bandwidth;

  const HLSMasterVariant({required this.uri, required this.bandwidth});
}

sealed class HLSParsedPlaylist {
  const HLSParsedPlaylist();
}

final class HLSMasterPlaylist extends HLSParsedPlaylist {
  final List<HLSMasterVariant> variants;

  HLSMasterPlaylist(List<HLSMasterVariant> variants)
    : variants = List.unmodifiable(variants);
}

final class HLSMediaPlaylist extends HLSParsedPlaylist {
  final List<HLSSegment> segments;
  final HLSInitMap? initMap;

  HLSMediaPlaylist({required List<HLSSegment> segments, this.initMap})
    : segments = List.unmodifiable(segments);
}

abstract final class HLSPlaylistParser {
  /// Returns `true` when the leading bytes start with `#EXTM3U` (ignoring an
  /// optional UTF-8 BOM and leading whitespace).
  static bool isPlaylist(Uint8List data) {
    final prefixCount = data.length < 512 ? data.length : 512;
    if (prefixCount < 7) return false;
    var slice = data.sublist(0, prefixCount);
    if (slice.length >= 3 &&
        slice[0] == 0xEF &&
        slice[1] == 0xBB &&
        slice[2] == 0xBF) {
      slice = slice.sublist(3);
    }
    final text = _decodeText(slice);
    return text.trim().startsWith('#EXTM3U');
  }

  static HLSParsedPlaylist parse({required String text, required Uri baseURL}) {
    var cleaned = text;
    if (cleaned.startsWith('\uFEFF')) {
      cleaned = cleaned.substring(1);
    }
    final lines = const LineSplitter()
        .convert(cleaned)
        .map((line) => line.trim())
        .toList(growable: false);

    String? firstNonEmpty;
    for (final line in lines) {
      if (line.isNotEmpty) {
        firstNonEmpty = line;
        break;
      }
    }
    if (firstNonEmpty == null || !firstNonEmpty.startsWith('#EXTM3U')) {
      throw const DownloadError.invalidPlaylist('缺少 #EXTM3U 文件头');
    }

    if (lines.any((line) => line.startsWith('#EXT-X-STREAM-INF:'))) {
      return _parseMaster(lines, baseURL);
    }
    return _parseMedia(lines, baseURL);
  }

  static HLSMasterPlaylist _parseMaster(List<String> lines, Uri baseURL) {
    final variants = <HLSMasterVariant>[];
    int? pendingBandwidth;

    for (final line in lines) {
      if (line.isEmpty) continue;
      if (line.startsWith('#EXT-X-STREAM-INF:')) {
        final attrs = parseAttributeList(
          line.substring('#EXT-X-STREAM-INF:'.length),
        );
        final bwString =
            attrs['BANDWIDTH'] ?? attrs['AVERAGE-BANDWIDTH'] ?? '0';
        pendingBandwidth = int.tryParse(bwString) ?? 0;
      } else if (line.startsWith('#')) {
        continue;
      } else if (pendingBandwidth != null) {
        final url = resolveURL(line, baseURL);
        if (url != null) {
          variants.add(HLSMasterVariant(uri: url, bandwidth: pendingBandwidth));
        }
        pendingBandwidth = null;
      }
    }

    if (variants.isEmpty) {
      throw const DownloadError.invalidPlaylist('主播放列表未包含可用清晰度地址');
    }
    return HLSMasterPlaylist(variants);
  }

  static HLSMediaPlaylist _parseMedia(List<String> lines, Uri baseURL) {
    final hasEndList = lines.any(
      (line) => line == '#EXT-X-ENDLIST' || line.startsWith('#EXT-X-ENDLIST '),
    );
    if (!hasEndList) {
      throw const DownloadError.liveStreamUnsupported();
    }

    var sequenceNumber = 0;
    HLSKey? currentKey;
    HLSInitMap? currentInitMap;
    HLSInitMap? firstInitMap;
    double? pendingDuration;
    HLSByteRange? pendingByteRange;
    var pendingDiscontinuity = false;
    var lastByteRangeEnd = 0;
    final segments = <HLSSegment>[];

    for (final line in lines) {
      if (line.isEmpty) continue;
      if (line.startsWith('#EXT-X-MEDIA-SEQUENCE:')) {
        final raw = line.substring('#EXT-X-MEDIA-SEQUENCE:'.length).trim();
        sequenceNumber = int.tryParse(raw) ?? 0;
      } else if (line.startsWith('#EXT-X-KEY:')) {
        final attrs = parseAttributeList(line.substring('#EXT-X-KEY:'.length));
        final rawMethod = attrs['METHOD']?.toUpperCase();
        if (rawMethod == null) {
          throw const DownloadError.invalidPlaylist('#EXT-X-KEY 缺少 METHOD');
        }
        if (rawMethod == 'NONE') {
          currentKey = null;
        } else if (rawMethod == 'AES-128') {
          final uriString = attrs['URI'];
          final keyURL = uriString != null
              ? resolveURL(uriString, baseURL)
              : null;
          if (keyURL == null) {
            throw const DownloadError.invalidPlaylist('#EXT-X-KEY 缺少有效 URI');
          }
          Uint8List? explicitIV;
          final rawIV = attrs['IV'];
          if (rawIV != null) {
            explicitIV = parseHexIV(rawIV);
            if (explicitIV == null) {
              throw const DownloadError.invalidPlaylist('#EXT-X-KEY IV 格式无效');
            }
          }
          currentKey = HLSKey(
            method: HLSKeyMethod.aes128,
            uri: keyURL,
            explicitIV: explicitIV,
          );
        } else {
          throw DownloadError.unsupportedDRM(rawMethod);
        }
      } else if (line.startsWith('#EXT-X-MAP:')) {
        final attrs = parseAttributeList(line.substring('#EXT-X-MAP:'.length));
        final uriString = attrs['URI'];
        final mapURL = uriString != null
            ? resolveURL(uriString, baseURL)
            : null;
        if (mapURL == null) {
          throw const DownloadError.invalidPlaylist('#EXT-X-MAP 缺少有效 URI');
        }
        final rawRange = attrs['BYTERANGE'];
        final byteRange = rawRange != null ? parseByteRange(rawRange) : null;
        final map = HLSInitMap(uri: mapURL, byteRange: byteRange);
        currentInitMap = map;
        firstInitMap ??= map;
      } else if (line.startsWith('#EXT-X-BYTERANGE:')) {
        final raw = line.substring('#EXT-X-BYTERANGE:'.length);
        final range = parseByteRange(raw);
        if (range != null) {
          final resolvedOffset = range.offset ?? lastByteRangeEnd;
          pendingByteRange = HLSByteRange(
            length: range.length,
            offset: resolvedOffset,
          );
          lastByteRangeEnd = resolvedOffset + range.length;
        }
      } else if (line.startsWith('#EXT-X-DISCONTINUITY') &&
          !line.startsWith('#EXT-X-DISCONTINUITY-SEQUENCE')) {
        pendingDiscontinuity = true;
      } else if (line.startsWith('#EXTINF:')) {
        final raw = line.substring('#EXTINF:'.length);
        final comma = raw.indexOf(',');
        final durationPart = (comma >= 0 ? raw.substring(0, comma) : raw)
            .trim();
        pendingDuration = double.tryParse(durationPart) ?? 0.0;
      } else if (line.startsWith('#')) {
        continue;
      } else {
        final segmentURL = resolveURL(line, baseURL);
        if (segmentURL == null) {
          throw DownloadError.invalidPlaylist('无效分片地址：$line');
        }
        segments.add(
          HLSSegment(
            uri: segmentURL,
            sequenceNumber: sequenceNumber,
            duration: pendingDuration ?? 0.0,
            key: currentKey,
            byteRange: pendingByteRange,
            hasDiscontinuity: pendingDiscontinuity,
            initMap: currentInitMap,
          ),
        );
        sequenceNumber += 1;
        pendingDuration = null;
        pendingByteRange = null;
        pendingDiscontinuity = false;
      }
    }

    if (segments.isEmpty) {
      throw const DownloadError.invalidPlaylist('播放列表未包含任何视频分片');
    }
    return HLSMediaPlaylist(segments: segments, initMap: firstInitMap);
  }

  static Uri? resolveURL(String raw, Uri baseURL) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return null;
    if (trimmed.startsWith('//')) {
      final scheme = baseURL.scheme.isNotEmpty ? baseURL.scheme : 'https';
      return resolveURL('$scheme:$trimmed', baseURL);
    }
    final direct = Uri.tryParse(trimmed);
    if (direct != null) {
      final resolved = direct.hasScheme ? direct : baseURL.resolveUri(direct);
      if (resolved.hasScheme) return resolved;
    }
    final encoded = Uri.encodeFull(trimmed);
    final encodedUri = Uri.tryParse(encoded);
    if (encodedUri == null) return null;
    final resolved = encodedUri.hasScheme
        ? encodedUri
        : baseURL.resolveUri(encodedUri);
    return resolved.hasScheme ? resolved : null;
  }

  static Map<String, String> parseAttributeList(String raw) {
    final result = <String, String>{};
    var index = 0;
    final length = raw.length;

    while (index < length) {
      while (index < length &&
          (raw[index] == ',' || raw[index].trim().isEmpty)) {
        index++;
      }
      if (index >= length) break;

      final keyStart = index;
      while (index < length && raw[index] != '=' && raw[index] != ',') {
        index++;
      }
      final key = raw.substring(keyStart, index).trim().toUpperCase();
      if (index >= length || raw[index] != '=') {
        while (index < length && raw[index] != ',') {
          index++;
        }
        continue;
      }
      index++;

      String value;
      if (index < length && raw[index] == '"') {
        index++;
        final valStart = index;
        while (index < length && raw[index] != '"') {
          index++;
        }
        value = raw.substring(valStart, index);
        if (index < length) {
          index++;
        }
      } else {
        final valStart = index;
        while (index < length && raw[index] != ',') {
          index++;
        }
        value = raw.substring(valStart, index).trim();
      }

      if (key.isNotEmpty) {
        result[key] = value;
      }
    }
    return result;
  }

  static HLSByteRange? parseByteRange(String raw) {
    final trimmed = raw.trim();
    final parts = trimmed.split('@');
    if (parts.isEmpty) return null;
    final length = int.tryParse(parts[0]);
    if (length == null || length <= 0) return null;
    final offset = parts.length > 1 ? int.tryParse(parts[1]) : null;
    return HLSByteRange(length: length, offset: offset);
  }

  static Uint8List? parseHexIV(String raw) {
    var hex = raw.trim();
    if (hex.toLowerCase().startsWith('0x')) {
      hex = hex.substring(2);
    }
    if (hex.isEmpty || hex.length > 32) return null;
    if (hex.length < 32) {
      hex = hex.padLeft(32, '0');
    }
    final bytes = Uint8List(16);
    for (var i = 0; i < 16; i++) {
      final pair = hex.substring(i * 2, i * 2 + 2);
      final parsed = int.tryParse(pair, radix: 16);
      if (parsed == null) return null;
      bytes[i] = parsed;
    }
    return bytes;
  }

  static String _decodeText(Uint8List bytes) {
    try {
      return utf8.decode(bytes);
    } on FormatException {
      return latin1.decode(bytes);
    }
  }
}
