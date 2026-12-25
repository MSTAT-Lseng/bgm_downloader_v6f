// BgmSourceParser
// HTTP transport abstraction, dio-backed client, and charset decoder.

import 'dart:convert';
import 'dart:typed_data';

import 'package:charset/charset.dart';
import 'package:dio/dio.dart';

import '../../BgmCore/BgmCore.dart';
import 'BgmSourceParser.dart';
import 'SourceParserError.dart';

/// Low-level HTTP request specification executed by [SourceHTTPTransport].
class SourceHTTPRequestSpec {
  final Uri url;
  final String method;
  final Map<String, String> headers;
  final Uint8List? body;
  final String? preferredEncoding;
  final Duration timeout;
  final bool followRedirects;

  SourceHTTPRequestSpec({
    required this.url,
    String method = 'GET',
    this.headers = const {},
    this.body,
    this.preferredEncoding,
    this.timeout = const Duration(seconds: 20),
    this.followRedirects = true,
  }) : method = method.toUpperCase();
}

/// Low-level HTTP response returned by [SourceHTTPTransport].
class SourceHTTPResponseData {
  final int statusCode;
  final Uri finalURL;
  final Map<String, String> headers;
  final List<String> setCookieHeaders;
  final Uint8List rawBody;
  final String decodedBody;

  const SourceHTTPResponseData({
    required this.statusCode,
    required this.finalURL,
    required this.headers,
    this.setCookieHeaders = const [],
    required this.rawBody,
    required this.decodedBody,
  });
}

/// Pluggable HTTP execution transport used for initial page fetches and
/// JavaScript `http.*` calls.
abstract interface class SourceHTTPTransport {
  Future<SourceHTTPResponseData> send(SourceHTTPRequestSpec spec);
}

/// Default `dio`-backed HTTP transport with no shared cookie jar so cookies are
/// managed exclusively per module via `SourcePersistentStore`.
class DioSourceHTTPTransport implements SourceHTTPTransport {
  final Dio _dio;

  DioSourceHTTPTransport({Dio? dio}) : _dio = dio ?? _createDefaultDio();

  static Dio _createDefaultDio() => Dio(
    BaseOptions(
      responseType: ResponseType.bytes,
      validateStatus: (_) => true,
      receiveDataWhenStatusError: true,
    ),
  );

  @override
  Future<SourceHTTPResponseData> send(SourceHTTPRequestSpec spec) async {
    BgmSourceParser.logger.v('HTTP ${spec.method} ${spec.url}');
    final targetURL = URLRewriteCenter.rewrite(spec.url);

    final options = Options(
      method: spec.method,
      headers: spec.headers,
      responseType: ResponseType.bytes,
      followRedirects: spec.followRedirects,
      validateStatus: (_) => true,
      receiveDataWhenStatusError: true,
      sendTimeout: spec.timeout,
      receiveTimeout: spec.timeout,
      contentType: _findHeaderIgnoreCase(spec.headers, 'content-type'),
    );

    final Response<List<int>> response;
    try {
      response = await _dio.requestUri<List<int>>(
        targetURL,
        data: spec.body,
        options: options,
      );
    } on DioException catch (error) {
      BgmSourceParser.logger.e(
        'HTTP ${spec.method} ${spec.url} failed',
        error: error,
      );
      throw SourceParserError.networkFailure(error.message ?? error.type.name);
    } catch (error) {
      BgmSourceParser.logger.e(
        'HTTP ${spec.method} ${spec.url} failed',
        error: error,
      );
      throw SourceParserError.networkFailure(error.toString());
    }

    final statusCode = response.statusCode ?? 0;
    final rawBytes = Uint8List.fromList(response.data ?? const <int>[]);
    final finalURL = response.realUri;

    if (statusCode >= 400) {
      BgmSourceParser.logger.w(
        'HTTP ${spec.method} $finalURL -> $statusCode (${rawBytes.length} bytes)',
      );
    } else {
      BgmSourceParser.logger.v(
        'HTTP ${spec.method} $finalURL -> $statusCode (${rawBytes.length} bytes)',
      );
    }

    final headers = <String, String>{};
    final setCookieHeaders = <String>[];
    response.headers.forEach((name, values) {
      final lower = name.toLowerCase();
      if (lower == 'set-cookie') {
        setCookieHeaders.addAll(values);
      }
      if (values.isNotEmpty) {
        headers[name] = values.join(', ');
      }
    });

    final contentType = _findHeaderIgnoreCase(headers, 'content-type');
    final decodedBody = SourceCharsetDecoder.decode(
      rawBytes,
      preferredCharset: spec.preferredEncoding,
      contentTypeHeader: contentType,
    );

    return SourceHTTPResponseData(
      statusCode: statusCode,
      finalURL: finalURL,
      headers: headers,
      setCookieHeaders: setCookieHeaders,
      rawBody: rawBytes,
      decodedBody: decodedBody,
    );
  }

  static String? _findHeaderIgnoreCase(
    Map<String, String> headers,
    String targetLower,
  ) {
    for (final entry in headers.entries) {
      if (entry.key.toLowerCase() == targetLower) return entry.value;
    }
    return null;
  }
}

/// Decodes raw HTTP response bytes using an explicit charset name, HTTP
/// `Content-Type` header charset, strict UTF-8, GB18030/GBK, or Latin-1 fallback.
abstract final class SourceCharsetDecoder {
  static String decode(
    Uint8List data, {
    String? preferredCharset,
    String? contentTypeHeader,
  }) {
    if (data.isEmpty) return '';

    if (preferredCharset != null) {
      final decoded = _tryDecode(data, preferredCharset);
      if (decoded != null) return decoded;
    }

    final headerCharset = _extractCharset(contentTypeHeader);
    if (headerCharset != null) {
      final decoded = _tryDecode(data, headerCharset);
      if (decoded != null) return decoded;
    }

    // Strict UTF-8 check first.
    try {
      return const Utf8Decoder(allowMalformed: false).convert(data);
    } on FormatException {
      // Fall through.
    }

    // GB18030/GBK fallback for Chinese legacy sites.
    try {
      return gbk.decode(data);
    } on FormatException {
      // Fall through.
    }

    return latin1.decode(data, allowInvalid: true);
  }

  /// Resolves an IANA charset name to a Dart [Encoding], or `null` if unsupported.
  static Encoding? encodingForName(String rawName) {
    final cleaned = rawName
        .trim()
        .replaceAll('"', '')
        .replaceAll("'", '')
        .toLowerCase();
    if (cleaned.isEmpty) return null;

    return switch (cleaned) {
      'utf-8' || 'utf8' => utf8,
      'ascii' || 'us-ascii' => ascii,
      'iso-8859-1' || 'latin1' || 'iso_8859-1' => latin1,
      'shift_jis' || 'shift-jis' || 'sjis' => shiftJis,
      'euc-jp' => eucJp,
      'gbk' || 'gb2312' || 'gb18030' => gbk,
      _ => Charset.getByName(cleaned),
    };
  }

  static String? _tryDecode(Uint8List data, String charsetName) {
    final encoding = encodingForName(charsetName);
    if (encoding == null) return null;
    try {
      if (identical(encoding, utf8)) {
        return const Utf8Decoder(allowMalformed: false).convert(data);
      }
      return encoding.decode(data);
    } on FormatException {
      return null;
    } catch (_) {
      return null;
    }
  }

  static String? _extractCharset(String? header) {
    if (header == null) return null;
    for (final part in header.split(';')) {
      final trimmed = part.trim();
      if (trimmed.toLowerCase().startsWith('charset=')) {
        final value = trimmed
            .substring('charset='.length)
            .trim()
            .replaceAll('"', '')
            .replaceAll("'", '');
        if (value.isNotEmpty) return value;
      }
    }
    return null;
  }
}
