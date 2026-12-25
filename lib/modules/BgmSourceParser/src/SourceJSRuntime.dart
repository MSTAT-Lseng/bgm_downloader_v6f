// BgmSourceParser
// Isolated QuickJS (`flutter_js`) execution engine with synchronous Mailbox RPC bridge.

import 'dart:async';
import 'dart:convert';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' as crypto;
import 'package:flutter_js/flutter_js.dart';
import 'package:native_synchronization/mailbox.dart';
import 'package:native_synchronization/sendable.dart';

import 'BgmSourceParser.dart';
import 'SourceHTMLBridge.dart';
import 'SourceHTMLBridgeProtocol.dart';
import 'SourceHTTPClient.dart';
import 'SourceModels.dart';
import 'SourceParserError.dart';
import 'SourcePersistentStore.dart';
import 'SourceValue.dart';
import 'SourceZipArchive.dart';

/// Runtime limits and diagnostic callbacks for [SourceJSRuntime].
class SourceJSRuntimeConfiguration {
  /// Maximum number of follow-up HTTP requests a single script invocation may perform.
  final int maxHTTPRequestsPerExecution;

  /// Default timeout for `http.*` calls initiated by JavaScript.
  final Duration defaultRequestTimeout;

  /// Optional observer for `console.log` / `debug` / `info` / `warn` / `error` messages.
  /// Messages are also persisted to `BgmLogger` without configuring this callback.
  final void Function(String level, String message)? onConsoleLog;

  const SourceJSRuntimeConfiguration({
    this.maxHTTPRequestsPerExecution = 25,
    this.defaultRequestTimeout = const Duration(seconds: 20),
    this.onConsoleLog,
  });
}

/// Outcome of calling a JavaScript function inside [SourceJSRuntime].
sealed class SourceJSExecutionResult {
  const SourceJSExecutionResult();

  const factory SourceJSExecutionResult.value(SourceValue value) =
      SourceJSValueResult;
  const factory SourceJSExecutionResult.cookieVerificationRequested({
    String? reason,
  }) = SourceJSCookieVerificationResult;
  const factory SourceJSExecutionResult.searchFailed(String message) =
      SourceJSSearchFailedResult;
}

final class SourceJSValueResult extends SourceJSExecutionResult {
  final SourceValue value;
  const SourceJSValueResult(this.value);
}

final class SourceJSCookieVerificationResult extends SourceJSExecutionResult {
  final String? reason;
  const SourceJSCookieVerificationResult({this.reason});
}

final class SourceJSSearchFailedResult extends SourceJSExecutionResult {
  final String message;
  const SourceJSSearchFailedResult(this.message);
}

/// Isolated `flutter_js` (QuickJS) execution engine for search source scripts.
///
/// Each invocation runs in a dedicated worker [Isolate] with:
/// - `env`: module metadata plus `runtime: 'flutter'` and `htmlEngine: 'dart-html'`
/// - `html`: CSS selector DOM parsing powered by `package:html`
/// - `http`: Follow-up HTTP client (`request`, `get`, `post`) sharing the module's User-Agent and cookie jar
/// - `storage` & `cookies`: Serialized persistent storage shared across all features of the module
/// - `codec` & `atob`/`btoa`: Base64, Hex, URL encoding, MD5, SHA-1, SHA-256, HMAC-SHA256
/// - `url`: Relative URL resolution and query string utilities
/// - `require`: CommonJS module loader across `.js` files packaged inside the `.zip` archive
/// - `console`: Persistent diagnostic logging visible in Settings
/// - `bgm.requireCookieVerification(reason?)`: Mid-execution cookie challenge trigger
/// - `bgm.failSearch(message)`: Mid-execution custom search failure message trigger
///
/// Blocking semantics are preserved by routing remote ops (`http`, `storage`, `cookies`)
/// through a `native_synchronization` [Mailbox] so the worker isolate blocks synchronously
/// while the main isolate performs async I/O without ever blocking the UI thread.
class SourceJSRuntime {
  final SourcePackage package;
  final SourcePersistentStore store;
  final SourceHTTPTransport httpTransport;
  final SourceHTMLBridgeFactory htmlBridgeFactory;
  final SourceJSRuntimeConfiguration configuration;

  const SourceJSRuntime({
    required this.package,
    required this.store,
    required this.httpTransport,
    required this.htmlBridgeFactory,
    required this.configuration,
  });

  /// Invokes a required JavaScript function inside an isolated worker.
  Future<SourceJSExecutionResult> invoke({
    required String functionName,
    required SourceValue argument,
    required String effectiveUserAgent,
  }) async {
    try {
      final result = await _execute(
        functionName: functionName,
        argument: argument,
        effectiveUserAgent: effectiveUserAgent,
        requireFunction: true,
      );
      if (result == null) {
        throw SourceParserError.scriptExecutionFailed(
          function: functionName,
          message: "Function '$functionName' is not defined in module script.",
        );
      }
      return result;
    } catch (error) {
      BgmSourceParser.logger.e(
        '[${package.manifest.packageName}][JS][$functionName] Script execution failed',
        error: error,
      );
      rethrow;
    }
  }

  /// Invokes an optional JavaScript hook function if the module has an entry script
  /// and defines [functionName]. Returns `null` silently when missing.
  Future<SourceJSExecutionResult?> invokeOptional({
    required String functionName,
    required SourceValue argument,
    required String effectiveUserAgent,
  }) async {
    if (package.entryScriptSource == null) return null;
    try {
      return await _execute(
        functionName: functionName,
        argument: argument,
        effectiveUserAgent: effectiveUserAgent,
        requireFunction: false,
      );
    } catch (error) {
      BgmSourceParser.logger.w(
        '[${package.manifest.packageName}][JS][$functionName] Optional hook failed: $error',
      );
      rethrow;
    }
  }

  Future<SourceJSExecutionResult?> _execute({
    required String functionName,
    required SourceValue argument,
    required String effectiveUserAgent,
    required bool requireFunction,
  }) async {
    final entrySource = package.entryScriptSource;
    if (entrySource == null) {
      if (requireFunction) {
        throw SourceParserError.missingScriptFile(package.manifest.scriptPath);
      }
      return null;
    }

    final envValue = SourceValue.object({
      'packageName': SourceValue.string(package.manifest.packageName),
      'sourceName': SourceValue.string(package.manifest.name),
      'versionName': SourceValue.string(package.manifest.versionName),
      'versionCode': SourceValue.int(package.manifest.versionCode),
      'parserVersion': const SourceStringValue(BgmSourceParser.version),
      'runtime': const SourceStringValue('flutter'),
      'htmlEngine': const SourceStringValue('dart-html'),
      'userAgent': SourceValue.string(effectiveUserAgent),
      'manifest': SourceValue.object(package.manifest.rawRepresentation),
    });

    final envJSON = envValue.toJSONString();
    final argJSON = argument.toJSONString();
    final jsFiles = package.allPackagedJavaScriptFiles();
    final packageName = package.manifest.packageName;

    final mailbox = Mailbox();
    var mailboxClosed = false;
    final receivePort = ReceivePort();
    final errorPort = ReceivePort();
    final exitPort = ReceivePort();
    final completer = Completer<SourceJSExecutionResult?>();
    var httpRequestCount = 0;

    void reply(Map<String, Object?> envelope) {
      if (mailboxClosed) return;
      try {
        mailbox.put(Uint8List.fromList(utf8.encode(jsonEncode(envelope))));
      } catch (_) {
        // Mailbox may have been closed concurrently during teardown.
      }
    }

    void completeWithError(Object error) {
      if (!completer.isCompleted) {
        completer.completeError(error);
      }
    }

    final messageSub = receivePort.listen((rawMessage) async {
      if (rawMessage is! Map) return;
      final type = rawMessage['type'];

      if (type == 'console') {
        final level = (rawMessage['level'] as String? ?? 'log').trim();
        final message = rawMessage['message'] as String? ?? '';
        final normalized = level.toLowerCase();
        final formatted = '[$packageName][JS][$functionName] $message';
        switch (normalized) {
          case 'error':
            BgmSourceParser.logger.e(formatted);
          case 'warn':
          case 'warning':
            BgmSourceParser.logger.w(formatted);
          case 'info':
            BgmSourceParser.logger.i(formatted);
          default:
            BgmSourceParser.logger.v(formatted);
        }
        configuration.onConsoleLog?.call(level, message);
        return;
      }

      if (type == 'rpc') {
        final op = rawMessage['op'] as String? ?? '';
        final args = rawMessage['args'] is List
            ? (rawMessage['args'] as List)
            : const <Object?>[];
        final response = await _handleRemoteOp(
          op: op,
          args: args,
          effectiveUserAgent: effectiveUserAgent,
          onHTTPRequest: () {
            if (httpRequestCount >= configuration.maxHTTPRequestsPerExecution) {
              throw SourceParserError.httpRequestLimitExceeded(
                configuration.maxHTTPRequestsPerExecution,
              );
            }
            httpRequestCount += 1;
          },
        );
        reply(response);
        return;
      }

      if (type == 'result') {
        if (completer.isCompleted) return;
        final kind = rawMessage['kind'] as String? ?? '';
        switch (kind) {
          case 'cookieVerification':
            final reason = rawMessage['reason'] as String?;
            BgmSourceParser.logger.w(
              "[$packageName] JS '$functionName' requested cookie verification: ${reason ?? 'no reason'}",
            );
            completer.complete(
              SourceJSExecutionResult.cookieVerificationRequested(
                reason: reason,
              ),
            );
          case 'searchFailed':
            final message = rawMessage['message'] as String? ?? '搜索失败，请重试。';
            BgmSourceParser.logger.w(
              "[$packageName] JS '$functionName' reported custom search failure: $message",
            );
            completer.complete(SourceJSExecutionResult.searchFailed(message));
          case 'optionalMissing':
            completer.complete(null);
          case 'value':
            final jsonText = rawMessage['json'] as String? ?? 'null';
            try {
              final decoded = SourceValue.fromJSONString(jsonText);
              completer.complete(SourceJSExecutionResult.value(decoded));
            } catch (error) {
              completeWithError(
                SourceParserError.invalidScriptOutput(
                  function: functionName,
                  message: 'Unable to serialize return value as JSON: $error',
                ),
              );
            }
          default:
            completeWithError(
              SourceParserError.scriptExecutionFailed(
                function: functionName,
                message: 'Unexpected worker result kind: $kind',
              ),
            );
        }
        return;
      }

      if (type == 'error') {
        final kind = rawMessage['errorKind'] as String? ?? 'script';
        final fn = rawMessage['function'] as String? ?? functionName;
        final message =
            rawMessage['message'] as String? ?? 'Unknown JavaScript error.';
        if (kind == 'httpLimit') {
          completeWithError(
            SourceParserError.httpRequestLimitExceeded(
              configuration.maxHTTPRequestsPerExecution,
            ),
          );
        } else if (kind == 'storage') {
          completeWithError(SourceParserError.storageFailure(message));
        } else {
          completeWithError(
            SourceParserError.scriptExecutionFailed(
              function: fn,
              message: message,
            ),
          );
        }
      }
    });

    final errorSub = errorPort.listen((rawError) {
      completeWithError(
        SourceParserError.scriptExecutionFailed(
          function: functionName,
          message: 'JS worker isolate error: $rawError',
        ),
      );
    });

    final exitSub = exitPort.listen((_) {
      completeWithError(
        SourceParserError.scriptExecutionFailed(
          function: functionName,
          message: 'JS worker isolate exited unexpectedly.',
        ),
      );
    });

    final startup = _WorkerStartupMessage(
      functionName: functionName,
      requireFunction: requireFunction,
      argJSON: argJSON,
      envJSON: envJSON,
      scriptPath: package.manifest.scriptPath,
      entrySource: entrySource,
      jsFiles: jsFiles,
      maxHTTPRequests: configuration.maxHTTPRequestsPerExecution,
      mailbox: mailbox.asSendable,
      sendPort: receivePort.sendPort,
    );

    try {
      await Isolate.spawn(
        _workerMain,
        startup,
        onError: errorPort.sendPort,
        onExit: exitPort.sendPort,
        errorsAreFatal: true,
      );
      return await completer.future;
    } on IsolateSpawnException catch (error) {
      throw SourceParserError.scriptExecutionFailed(
        function: functionName,
        message: 'Failed to spawn JS worker isolate: $error',
      );
    } finally {
      mailboxClosed = true;
      try {
        mailbox.close();
      } catch (_) {}
      await messageSub.cancel();
      await errorSub.cancel();
      await exitSub.cancel();
      receivePort.close();
      errorPort.close();
      exitPort.close();
    }
  }

  Future<Map<String, Object?>> _handleRemoteOp({
    required String op,
    required List<Object?> args,
    required String effectiveUserAgent,
    required void Function() onHTTPRequest,
  }) async {
    try {
      switch (op) {
        case 'bgm.clearCookiesSilent':
          try {
            await store.clearCookies();
          } catch (_) {}
          return {'ok': true, 'value': null};

        case 'storage.get':
          final key = args.isNotEmpty ? (args[0] as String? ?? '') : '';
          final val = store.valueForKey(key);
          return {'ok': true, 'value': val?.toJSONString()};

        case 'storage.set':
          final key = args.isNotEmpty ? (args[0] as String? ?? '') : '';
          final jsonValue = args.length > 1
              ? (args[1] as String? ?? 'null')
              : 'null';
          final parsed = SourceValue.fromJSONString(jsonValue);
          await store.setValue(parsed, key);
          return {'ok': true, 'value': null};

        case 'storage.remove':
          final key = args.isNotEmpty ? (args[0] as String? ?? '') : '';
          await store.removeValue(key);
          return {'ok': true, 'value': null};

        case 'storage.has':
          final key = args.isNotEmpty ? (args[0] as String? ?? '') : '';
          return {'ok': true, 'value': store.hasValue(key)};

        case 'storage.keys':
          return {'ok': true, 'value': store.keys()};

        case 'storage.getAll':
          return {
            'ok': true,
            'value': SourceValue.object(store.allValues()).toJSONString(),
          };

        case 'storage.clear':
          await store.clearValues();
          return {'ok': true, 'value': null};

        case 'cookies.getAll':
          final urlText = args.isNotEmpty ? (args[0] as String? ?? '') : '';
          final url = urlText.isEmpty
              ? null
              : SourceURLResolver.resolve(urlText);
          return {'ok': true, 'value': store.cookieDictionary(url: url)};

        case 'cookies.getHeader':
          final urlText = args.isNotEmpty ? (args[0] as String? ?? '') : '';
          final url = urlText.isEmpty
              ? null
              : SourceURLResolver.resolve(urlText);
          return {'ok': true, 'value': store.cookieHeader(url: url) ?? ''};

        case 'cookies.set':
          final name = args.isNotEmpty ? (args[0] as String? ?? '') : '';
          final value = args.length > 1 ? (args[1] as String? ?? '') : '';
          final domain = args.length > 2 ? (args[2] as String? ?? '') : '';
          final path = args.length > 3 ? (args[3] as String? ?? '/') : '/';
          final secure = args.length > 4 ? (args[4] as bool? ?? false) : false;
          await store.upsertCookie(
            SourceStoredCookie(
              name: name,
              value: value,
              domain: domain,
              path: path.isEmpty ? '/' : path,
              isSecure: secure,
            ),
          );
          return {'ok': true, 'value': null};

        case 'cookies.remove':
          final name = args.isNotEmpty ? (args[0] as String? ?? '') : '';
          final domain = args.length > 1 ? (args[1] as String? ?? '') : '';
          try {
            await store.removeCookie(
              name,
              domain: domain.isEmpty ? null : domain,
            );
          } catch (_) {}
          return {'ok': true, 'value': null};

        case 'cookies.clear':
          try {
            await store.clearCookies();
          } catch (_) {}
          return {'ok': true, 'value': null};

        case 'http.request':
          onHTTPRequest();
          final optionsJSON = args.isNotEmpty
              ? (args[0] as String? ?? '{}')
              : '{}';
          final resultJSON = await _executeHTTPRequest(
            optionsJSON: optionsJSON,
            effectiveUserAgent: effectiveUserAgent,
          );
          return {'ok': true, 'value': resultJSON};

        default:
          return {'ok': false, 'error': "Unknown remote bridge op '$op'."};
      }
    } on SourceParserError catch (error) {
      final fatalKind = switch (error.kind) {
        SourceParserErrorKind.storageFailure => 'storage',
        SourceParserErrorKind.httpRequestLimitExceeded => 'httpLimit',
        _ => null,
      };
      return {
        'ok': false,
        'error': error.errorDescription,
        'fatal': ?fatalKind,
      };
    } catch (error) {
      final isStorage = op.startsWith('storage.') || op == 'cookies.set';
      return {
        'ok': false,
        'error': error.toString(),
        if (isStorage) 'fatal': 'storage',
      };
    }
  }

  Future<String> _executeHTTPRequest({
    required String optionsJSON,
    required String effectiveUserAgent,
  }) async {
    final parsed = SourceValue.fromJSONString(optionsJSON);
    final obj = parsed.objectValue;
    final rawURL = obj?['url']?.stringValue;
    if (obj == null || rawURL == null || rawURL.isEmpty) {
      throw SourceParserError.invalidRequestConfiguration(
        "http.request requires a non-empty 'url' string.",
      );
    }

    var resolvedURLString = rawURL;
    final paramsObj = obj['params']?.objectValue;
    if (paramsObj != null && paramsObj.isNotEmpty) {
      final parsedUri = SourceURLResolver.resolve(resolvedURLString);
      if (parsedUri != null) {
        final sortedKeys = paramsObj.keys.toList()..sort();
        final pairs = <String>[
          if (parsedUri.query.isNotEmpty) parsedUri.query,
          for (final key in sortedKeys)
            if (paramsObj[key]?.coercedStringValue != null)
              '${SourceRequestTemplateBuilder.formURLEncode(key)}=${SourceRequestTemplateBuilder.formURLEncode(paramsObj[key]!.coercedStringValue!)}',
        ];
        resolvedURLString = parsedUri
            .replace(query: pairs.join('&'))
            .toString();
      }
    }

    final targetURL = SourceURLResolver.resolve(resolvedURLString);
    if (targetURL == null) {
      throw SourceParserError.invalidRequestConfiguration(
        "Invalid URL in http.request: '$rawURL'.",
      );
    }

    final method = (obj['method']?.stringValue ?? 'GET').toUpperCase();
    final headers = <String, String>{};
    final headerObj = obj['headers']?.objectValue;
    if (headerObj != null) {
      for (final entry in headerObj.entries) {
        final text = entry.value.coercedStringValue;
        if (text != null) headers[entry.key] = text;
      }
    }

    if (!headers.keys.any((k) => k.toLowerCase() == 'user-agent')) {
      headers['User-Agent'] = effectiveUserAgent;
    }

    final includeCookies = obj['includeCookies']?.boolValue ?? true;
    if (includeCookies &&
        !headers.keys.any((k) => k.toLowerCase() == 'cookie')) {
      final cookieHeader = store.cookieHeader(url: targetURL);
      if (cookieHeader != null) headers['Cookie'] = cookieHeader;
    }

    Uint8List? bodyBytes;
    final bodyString = obj['body']?.stringValue;
    final bodyBase64 = obj['bodyBase64']?.stringValue;
    if (bodyString != null) {
      bodyBytes = Uint8List.fromList(utf8.encode(bodyString));
    } else if (bodyBase64 != null) {
      try {
        bodyBytes = base64Decode(bodyBase64);
      } on FormatException {
        bodyBytes = null;
      }
    }

    final encoding = obj['encoding']?.stringValue;
    final timeoutSeconds =
        obj['timeout']?.doubleValue ??
        (configuration.defaultRequestTimeout.inMilliseconds / 1000.0);
    final clampedSeconds = timeoutSeconds < 1.0 ? 1.0 : timeoutSeconds;
    final followRedirects = obj['followRedirects']?.boolValue ?? true;

    final spec = SourceHTTPRequestSpec(
      url: targetURL,
      method: method,
      headers: headers,
      body: bodyBytes,
      preferredEncoding: encoding,
      timeout: Duration(milliseconds: (clampedSeconds * 1000).round()),
      followRedirects: followRedirects,
    );

    final response = await httpTransport.send(spec);

    final saveCookies = obj['saveCookies']?.boolValue ?? true;
    if (saveCookies && response.setCookieHeaders.isNotEmpty) {
      try {
        await store.saveSetCookieHeaders(
          response.setCookieHeaders,
          response.finalURL,
        );
      } catch (_) {}
    }

    final headerValues = <String, SourceValue>{
      for (final entry in response.headers.entries)
        entry.key: SourceValue.string(entry.value),
    };

    final responsePayload = SourceValue.object({
      'status': SourceValue.int(response.statusCode),
      'ok': SourceValue.bool(
        response.statusCode >= 200 && response.statusCode < 300,
      ),
      'url': SourceValue.string(response.finalURL.toString()),
      'headers': SourceValue.object(headerValues),
      'body': SourceValue.string(response.decodedBody),
      'bodyBase64': SourceValue.string(base64Encode(response.rawBody)),
    });
    return responsePayload.toJSONString();
  }
}

// MARK: - Worker Isolate

class _WorkerStartupMessage {
  final String functionName;
  final bool requireFunction;
  final String argJSON;
  final String envJSON;
  final String scriptPath;
  final String entrySource;
  final Map<String, String> jsFiles;
  final int maxHTTPRequests;
  final Sendable<Mailbox> mailbox;
  final SendPort sendPort;

  const _WorkerStartupMessage({
    required this.functionName,
    required this.requireFunction,
    required this.argJSON,
    required this.envJSON,
    required this.scriptPath,
    required this.entrySource,
    required this.jsFiles,
    required this.maxHTTPRequests,
    required this.mailbox,
    required this.sendPort,
  });
}

class _WorkerState {
  int httpRequestCount = 0;
  bool requestedCookieVerification = false;
  String? cookieVerificationReason;
  String? searchFailureMessage;
  String? fatalKind;
  String? fatalMessage;
}

void _workerMain(_WorkerStartupMessage msg) {
  final mailbox = msg.mailbox.materialize();
  final sendPort = msg.sendPort;
  final state = _WorkerState();
  final htmlSession = DartHTMLBridgeSession();

  QuickJsRuntime2? runtime;
  try {
    // Construct QuickJsRuntime2 directly without enableFetch() or enableHandlePromises()
    // so network polyfills never bypass per-module cookie isolation or request budgets.
    runtime = QuickJsRuntime2();

    String callRemote(String op, List<Object?> args) {
      sendPort.send({'type': 'rpc', 'op': op, 'args': args});
      final bytes = mailbox.take();
      final text = utf8.decode(bytes);
      try {
        final decoded = jsonDecode(text);
        if (decoded is Map && decoded['fatal'] is String) {
          state.fatalKind = decoded['fatal'] as String;
          state.fatalMessage = decoded['error'] as String? ?? 'Fatal error';
        }
      } catch (_) {}
      return text;
    }

    String ok(Object? value) => jsonEncode({'ok': true, 'value': value});
    String err(String message) => jsonEncode({'ok': false, 'error': message});

    runtime.onMessage('bgm', (dynamic raw) {
      if (raw is! Map) return err('Invalid bridge payload.');
      final op = raw['op'] as String? ?? '';
      final args = raw['args'] is List ? (raw['args'] as List) : const [];

      try {
        switch (op) {
          // Console (fire-and-forget)
          case 'console.log':
            sendPort.send({
              'type': 'console',
              'level': args.isNotEmpty ? args[0].toString() : 'log',
              'message': args.length > 1 ? args[1].toString() : '',
            });
            return ok(null);

          // Control signals
          case 'bgm.requireCookieVerification':
            final reason = args.isNotEmpty ? args[0].toString().trim() : '';
            state.requestedCookieVerification = true;
            state.cookieVerificationReason = reason.isEmpty ? null : reason;
            return ok(null);

          case 'bgm.failSearch':
            final message = args.isNotEmpty ? args[0].toString().trim() : '';
            state.searchFailureMessage = message.isEmpty
                ? '搜索失败，请重试。'
                : message;
            return ok(null);

          case 'bgm.clearCookiesSilent':
            return callRemote(op, args);

          // Remote storage & cookie ops (blocking Mailbox)
          case 'storage.get':
          case 'storage.set':
          case 'storage.remove':
          case 'storage.has':
          case 'storage.keys':
          case 'storage.getAll':
          case 'storage.clear':
          case 'cookies.getAll':
          case 'cookies.getHeader':
          case 'cookies.set':
          case 'cookies.remove':
          case 'cookies.clear':
            return callRemote(op, args);

          // HTTP (budget check locally, execute on main via Mailbox)
          case 'http.request':
            if (state.httpRequestCount >= msg.maxHTTPRequests) {
              state.fatalKind = 'httpLimit';
              state.fatalMessage =
                  '搜索源单次解析发起的 HTTP 请求次数超出上限（${msg.maxHTTPRequests} 次）。';
              return err(state.fatalMessage!);
            }
            state.httpRequestCount += 1;
            return callRemote(op, args);

          // Codec (local)
          case 'codec.b64Encode':
            final text = args.isNotEmpty ? args[0].toString() : '';
            return ok(base64Encode(utf8.encode(text)));

          case 'codec.b64Decode':
            final encoded = args.isNotEmpty ? args[0].toString() : '';
            return ok(_decodeBase64Flexible(encoded));

          case 'codec.hexEncode':
            final text = args.isNotEmpty ? args[0].toString() : '';
            final bytes = utf8.encode(text);
            return ok(
              bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join(),
            );

          case 'codec.hexDecode':
            final hex = args.isNotEmpty ? args[0].toString() : '';
            return ok(_decodeHexToUtf8(hex));

          case 'codec.urlEncode':
            final text = args.isNotEmpty ? args[0].toString() : '';
            return ok(SourceRequestTemplateBuilder.formURLEncode(text));

          case 'codec.urlDecode':
            final text = args.isNotEmpty ? args[0].toString() : '';
            return ok(_urlDecode(text));

          case 'codec.md5':
            final text = args.isNotEmpty ? args[0].toString() : '';
            return ok(crypto.md5.convert(utf8.encode(text)).toString());

          case 'codec.sha1':
            final text = args.isNotEmpty ? args[0].toString() : '';
            return ok(crypto.sha1.convert(utf8.encode(text)).toString());

          case 'codec.sha256':
            final text = args.isNotEmpty ? args[0].toString() : '';
            return ok(crypto.sha256.convert(utf8.encode(text)).toString());

          case 'codec.hmacSha256':
            final message = args.isNotEmpty ? args[0].toString() : '';
            final secret = args.length > 1 ? args[1].toString() : '';
            final mac = crypto.Hmac(
              crypto.sha256,
              utf8.encode(secret),
            ).convert(utf8.encode(message));
            return ok(mac.toString());

          // URL resolution (local)
          case 'url.resolve':
            final relative = args.isNotEmpty ? args[0].toString() : '';
            final base = args.length > 1 ? args[1].toString() : '';
            final baseURL = base.isEmpty
                ? null
                : SourceURLResolver.resolve(base);
            return ok(
              SourceURLResolver.resolve(
                    relative,
                    baseURL: baseURL,
                  )?.toString() ??
                  relative,
            );

          // HTML DOM bridge (local)
          case 'html.parse':
            final rawHtml = args.isNotEmpty ? args[0].toString() : '';
            final baseURI = args.length > 1 ? args[1].toString() : '';
            final asFragment = args.length > 2 && args[2] == true;
            return ok(
              htmlSession.parseDocument(
                html: rawHtml,
                baseURI: baseURI,
                asFragment: asFragment,
              ),
            );

          case 'html.select':
            final handle = (args[0] as num).toInt();
            final selector = args[1].toString();
            return ok(htmlSession.select(handle, selector));

          case 'html.selectFirst':
            final handle = (args[0] as num).toInt();
            final selector = args[1].toString();
            return ok(htmlSession.selectFirst(handle, selector) ?? 0);

          case 'html.text':
            final handle = (args[0] as num).toInt();
            final ownOnly = args.length > 1 && args[1] == true;
            return ok(htmlSession.text(handle, ownOnly: ownOnly));

          case 'html.inner':
            return ok(htmlSession.innerHTML((args[0] as num).toInt()));

          case 'html.outer':
            return ok(htmlSession.outerHTML((args[0] as num).toInt()));

          case 'html.data':
            return ok(htmlSession.data((args[0] as num).toInt()));

          case 'html.attr':
            return ok(
              htmlSession.attribute(
                (args[0] as num).toInt(),
                args[1].toString(),
              ),
            );

          case 'html.hasAttr':
            return ok(
              htmlSession.hasAttribute(
                (args[0] as num).toInt(),
                args[1].toString(),
              ),
            );

          case 'html.absUrl':
            return ok(
              htmlSession.absoluteURL(
                (args[0] as num).toInt(),
                args[1].toString(),
              ),
            );

          case 'html.tag':
            return ok(htmlSession.tagName((args[0] as num).toInt()));

          case 'html.id':
            return ok(htmlSession.id((args[0] as num).toInt()));

          case 'html.hasClass':
            return ok(
              htmlSession.hasClass(
                (args[0] as num).toInt(),
                args[1].toString(),
              ),
            );

          case 'html.parent':
            return ok(htmlSession.parent((args[0] as num).toInt()) ?? 0);

          case 'html.children':
            return ok(htmlSession.children((args[0] as num).toInt()));

          case 'html.nextSibling':
            return ok(htmlSession.nextSibling((args[0] as num).toInt()) ?? 0);

          case 'html.prevSibling':
            return ok(
              htmlSession.previousSibling((args[0] as num).toInt()) ?? 0,
            );

          // CommonJS require (local, reading from packaged jsFiles map)
          case 'module.read':
            final requestedPath = args.isNotEmpty ? args[0].toString() : '';
            final baseDir = args.length > 1 ? args[1].toString() : '';
            final candidates = requestedPath.toLowerCase().endsWith('.js')
                ? [requestedPath]
                : [requestedPath, '$requestedPath.js'];
            for (final candidate in candidates) {
              final normalized = SourceZipArchive.resolveRelativePath(
                candidate,
                baseDirectory: baseDir,
              );
              final source = msg.jsFiles[normalized];
              if (source != null) {
                return ok({
                  'path': normalized,
                  'dir': _parentDirectory(normalized),
                  'source': source,
                });
              }
            }
            return err(
              "Cannot find required script module '$requestedPath' from '$baseDir'.",
            );

          default:
            return err("Unknown native bridge op '$op'.");
        }
      } catch (error) {
        return err(error.toString());
      }
    });

    bool sendSpecialOutcomeIfNeeded() {
      if (state.requestedCookieVerification) {
        sendPort.send({
          'type': 'result',
          'kind': 'cookieVerification',
          'reason': state.cookieVerificationReason,
        });
        return true;
      }
      if (state.searchFailureMessage != null) {
        sendPort.send({
          'type': 'result',
          'kind': 'searchFailed',
          'message': state.searchFailureMessage,
        });
        return true;
      }
      if (state.fatalKind != null) {
        sendPort.send({
          'type': 'error',
          'errorKind': state.fatalKind,
          'function': msg.functionName,
          'message': state.fatalMessage ?? 'Fatal runtime error.',
        });
        return true;
      }
      return false;
    }

    // 1. Inject `env` JSON
    final envEval = runtime.evaluate(
      'var __bgm_env_json = ${jsonEncode(msg.envJSON)};',
      name: 'bgm://runtime/env.js',
    );
    if (envEval.isError) {
      sendPort.send({
        'type': 'error',
        'errorKind': 'script',
        'function': 'bootstrap',
        'message': envEval.stringResult,
      });
      return;
    }

    // 2. Evaluate standard JS runtime prelude
    final preludeEval = runtime.evaluate(
      _bootstrapPreludeJS,
      name: 'bgm://runtime/prelude.js',
    );
    if (preludeEval.isError) {
      sendPort.send({
        'type': 'error',
        'errorKind': 'script',
        'function': 'bootstrap',
        'message': preludeEval.stringResult,
      });
      return;
    }

    // 3. Prepare CommonJS module / exports / require for entry script
    final entryDir = _parentDirectory(msg.scriptPath);
    final initEval = runtime.evaluate('''
var module = { exports: {} };
var exports = module.exports;
var require = __bgm_makeRequire(${jsonEncode(entryDir)});
''', name: 'bgm://runtime/entry-init.js');
    if (initEval.isError) {
      sendPort.send({
        'type': 'error',
        'errorKind': 'script',
        'function': 'bootstrap',
        'message': initEval.stringResult,
      });
      return;
    }

    // 4. Evaluate entry script
    final entryEval = runtime.evaluate(
      msg.entrySource,
      name: 'bgm://module/${msg.scriptPath}',
    );
    if (sendSpecialOutcomeIfNeeded()) return;
    if (entryEval.isError) {
      sendPort.send({
        'type': 'error',
        'errorKind': 'script',
        'function': msg.scriptPath,
        'message': entryEval.stringResult,
      });
      return;
    }

    // 5. Invoke target function
    final invokeEval = runtime.evaluate('''
(function() {
  const fnName = ${jsonEncode(msg.functionName)};
  const isOptional = ${msg.requireFunction ? 'false' : 'true'};
  let fn = (typeof globalThis[fnName] === 'function') ? globalThis[fnName] : null;
  if (!fn && module && module.exports && typeof module.exports[fnName] === 'function') {
    fn = module.exports[fnName].bind(module.exports);
  }
  if (!fn && exports && typeof exports[fnName] === 'function') {
    fn = exports[fnName].bind(exports);
  }
  if (typeof fn !== 'function') {
    if (isOptional) {
      return "__BGM_OPTIONAL_FUNCTION_MISSING__";
    }
    throw new Error("Function '" + fnName + "' is not defined in module script.");
  }
  const arg = JSON.parse(${jsonEncode(msg.argJSON)});
  let result = fn(arg);
  if (result && typeof result.then === 'function') {
    let settled = false;
    let resolvedValue = null;
    let rejectedError = null;
    result.then(
      function(v) { settled = true; resolvedValue = v; },
      function(e) { settled = true; rejectedError = e || new Error('Promise rejected'); }
    );
    if (rejectedError) {
      throw rejectedError;
    }
    if (!settled) {
      throw new Error("Async Promise in '" + fnName + "' did not settle synchronously.");
    }
    result = resolvedValue;
  }
  if (result === undefined) {
    return "null";
  }
  return JSON.stringify(result);
})()
''', name: 'bgm://runtime/invoke.js');
    if (sendSpecialOutcomeIfNeeded()) return;
    if (invokeEval.isError) {
      sendPort.send({
        'type': 'error',
        'errorKind': 'script',
        'function': msg.functionName,
        'message': invokeEval.stringResult,
      });
      return;
    }

    final outputText = invokeEval.stringResult;
    if (!msg.requireFunction &&
        outputText == '__BGM_OPTIONAL_FUNCTION_MISSING__') {
      sendPort.send({'type': 'result', 'kind': 'optionalMissing'});
      return;
    }
    sendPort.send({'type': 'result', 'kind': 'value', 'json': outputText});
  } catch (error) {
    sendPort.send({
      'type': 'error',
      'errorKind': 'script',
      'function': msg.functionName,
      'message': error.toString(),
    });
  } finally {
    if (runtime != null) {
      final instanceId = runtime.getEngineInstanceId();
      try {
        runtime.dispose();
      } catch (_) {}
      JavascriptRuntime.channelFunctionsRegistered.remove(instanceId);
    }
  }
}

String _parentDirectory(String path) {
  final parts = path.split('/').where((p) => p.isNotEmpty).toList();
  if (parts.length <= 1) return '';
  return parts.sublist(0, parts.length - 1).join('/');
}

String _decodeBase64Flexible(String encoded) {
  var padded = encoded.trim().replaceAll('-', '+').replaceAll('_', '/');
  final rem = padded.length % 4;
  if (rem > 0) padded += '=' * (4 - rem);
  try {
    return utf8.decode(base64Decode(padded), allowMalformed: true);
  } on FormatException {
    return '';
  }
}

String _decodeHexToUtf8(String hex) {
  final cleaned = hex.trim();
  if (!cleaned.length.isEven) return '';
  final bytes = Uint8List(cleaned.length ~/ 2);
  for (var i = 0; i < bytes.length; i++) {
    final byte = int.tryParse(cleaned.substring(i * 2, i * 2 + 2), radix: 16);
    if (byte == null) return '';
    bytes[i] = byte;
  }
  return utf8.decode(bytes, allowMalformed: true);
}

String _urlDecode(String text) {
  final plusReplaced = text.replaceAll('+', ' ');
  try {
    return Uri.decodeComponent(plusReplaced);
  } on ArgumentError {
    return plusReplaced;
  }
}

// MARK: - JavaScript Standard Runtime Prelude

const String _bootstrapPreludeJS = r'''
(function() {
    const globalObj = (typeof globalThis !== 'undefined') ? globalThis : this;
    globalObj.globalThis = globalObj;

    function __bgm_call(op, args) {
        const raw = sendMessage('bgm', JSON.stringify({ op: op, args: args || [] }));
        const envelope = JSON.parse(raw);
        if (!envelope || envelope.ok !== true) {
            throw new Error((envelope && envelope.error) ? envelope.error : ('Native bridge error in ' + op));
        }
        return envelope.value;
    }

    // Native primitive shims matching Swift SourceJSRuntime
    const __native_console_log = function(level, message) {
        sendMessage('bgm', JSON.stringify({ op: 'console.log', args: [level, message] }));
    };
    const __native_b64_encode = function(s) { return __bgm_call('codec.b64Encode', [s]); };
    const __native_b64_decode = function(s) { return __bgm_call('codec.b64Decode', [s]); };
    const __native_hex_encode = function(s) { return __bgm_call('codec.hexEncode', [s]); };
    const __native_hex_decode = function(s) { return __bgm_call('codec.hexDecode', [s]); };
    const __native_url_encode = function(s) { return __bgm_call('codec.urlEncode', [s]); };
    const __native_url_decode = function(s) { return __bgm_call('codec.urlDecode', [s]); };
    const __native_md5 = function(s) { return __bgm_call('codec.md5', [s]); };
    const __native_sha1 = function(s) { return __bgm_call('codec.sha1', [s]); };
    const __native_sha256 = function(s) { return __bgm_call('codec.sha256', [s]); };
    const __native_hmac_sha256 = function(m, k) { return __bgm_call('codec.hmacSha256', [m, k]); };
    const __native_url_resolve = function(r, b) { return __bgm_call('url.resolve', [r, b]); };

    const __native_html_parse = function(h, b, f) { return __bgm_call('html.parse', [h, b, Boolean(f)]); };
    const __native_html_select = function(h, s) { return __bgm_call('html.select', [h, s]); };
    const __native_html_select_first = function(h, s) { return __bgm_call('html.selectFirst', [h, s]); };
    const __native_html_text = function(h, o) { return __bgm_call('html.text', [h, Boolean(o)]); };
    const __native_html_inner = function(h) { return __bgm_call('html.inner', [h]); };
    const __native_html_outer = function(h) { return __bgm_call('html.outer', [h]); };
    const __native_html_data = function(h) { return __bgm_call('html.data', [h]); };
    const __native_html_attr = function(h, k) { return __bgm_call('html.attr', [h, k]); };
    const __native_html_has_attr = function(h, k) { return __bgm_call('html.hasAttr', [h, k]); };
    const __native_html_abs_url = function(h, k) { return __bgm_call('html.absUrl', [h, k]); };
    const __native_html_tag = function(h) { return __bgm_call('html.tag', [h]); };
    const __native_html_id = function(h) { return __bgm_call('html.id', [h]); };
    const __native_html_has_class = function(h, c) { return __bgm_call('html.hasClass', [h, c]); };
    const __native_html_parent = function(h) { return __bgm_call('html.parent', [h]); };
    const __native_html_children = function(h) { return __bgm_call('html.children', [h]); };
    const __native_html_next_sibling = function(h) { return __bgm_call('html.nextSibling', [h]); };
    const __native_html_prev_sibling = function(h) { return __bgm_call('html.prevSibling', [h]); };

    const __native_storage_get = function(k) { return __bgm_call('storage.get', [k]); };
    const __native_storage_set = function(k, v) { return __bgm_call('storage.set', [k, v]); };
    const __native_storage_remove = function(k) { return __bgm_call('storage.remove', [k]); };
    const __native_storage_has = function(k) { return __bgm_call('storage.has', [k]); };
    const __native_storage_keys = function() { return __bgm_call('storage.keys', []); };
    const __native_storage_get_all = function() { return __bgm_call('storage.getAll', []); };
    const __native_storage_clear = function() { return __bgm_call('storage.clear', []); };

    const __native_cookies_get_all = function(u) { return __bgm_call('cookies.getAll', [u]); };
    const __native_cookies_get_header = function(u) { return __bgm_call('cookies.getHeader', [u]); };
    const __native_cookies_set = function(n, v, d, p, s) { return __bgm_call('cookies.set', [n, v, d, p, Boolean(s)]); };
    const __native_cookies_remove = function(n, d) { return __bgm_call('cookies.remove', [n, d]); };
    const __native_cookies_clear = function() { return __bgm_call('cookies.clear', []); };

    const __native_http_request = function(optJson) { return __bgm_call('http.request', [optJson]); };
    const __native_read_module = function(reqPath, baseDir) { return __bgm_call('module.read', [reqPath, baseDir]); };

    const __native_require_cookie_verification = function(reason) {
        __bgm_call('bgm.requireCookieVerification', [reason]);
        throw new Error('__BGM_COOKIE_VERIFICATION_REQUIRED__');
    };
    const __native_clear_cookies_silent = function() {
        __bgm_call('bgm.clearCookiesSilent', []);
    };
    const __native_fail_search = function(message) {
        __bgm_call('bgm.failSearch', [message]);
        throw new Error('__BGM_SEARCH_FAILED__');
    };

    // Environment metadata
    globalObj.env = Object.freeze(JSON.parse(__bgm_env_json));

    // Console
    function formatError(error) {
        const message = String(error);
        const stack = error.stack;
        return stack ? message + '\n' + String(stack) : message;
    }
    function formatValue(item) {
        try {
            if (typeof item === 'string') return item;
            if (item instanceof Error) return formatError(item);
            const ancestors = [];
            const json = JSON.stringify(item, function(key, value) {
                if (typeof value === 'bigint') return String(value) + 'n';
                if (value instanceof Error) return formatError(value);
                if (value === null || typeof value !== 'object') return value;
                while (ancestors.length && ancestors[ancestors.length - 1] !== this) {
                    ancestors.pop();
                }
                if (ancestors.indexOf(value) >= 0) return '[Circular]';
                ancestors.push(value);
                return value;
            });
            return json === undefined ? String(item) : json;
        } catch (_) {
            try { return String(item); } catch (_) { return '[Unprintable]'; }
        }
    }
    function formatArgs(args) {
        return Array.prototype.slice.call(args).map(formatValue).join(' ');
    }
    globalObj.console = {
        log: function() { __native_console_log('log', formatArgs(arguments)); },
        debug: function() { __native_console_log('debug', formatArgs(arguments)); },
        info: function() { __native_console_log('info', formatArgs(arguments)); },
        warn: function() { __native_console_log('warn', formatArgs(arguments)); },
        error: function() { __native_console_log('error', formatArgs(arguments)); }
    };

    // Codec & standard atob/btoa
    globalObj.codec = Object.freeze({
        base64Encode: function(str) { return __native_b64_encode(String(str ?? '')); },
        base64Decode: function(b64) { return __native_b64_decode(String(b64 ?? '')); },
        hexEncode: function(str) { return __native_hex_encode(String(str ?? '')); },
        hexDecode: function(hex) { return __native_hex_decode(String(hex ?? '')); },
        urlEncode: function(str) { return __native_url_encode(String(str ?? '')); },
        urlDecode: function(str) { return __native_url_decode(String(str ?? '')); },
        md5: function(str) { return __native_md5(String(str ?? '')); },
        sha1: function(str) { return __native_sha1(String(str ?? '')); },
        sha256: function(str) { return __native_sha256(String(str ?? '')); },
        hmacSha256: function(msg, secret) { return __native_hmac_sha256(String(msg ?? ''), String(secret ?? '')); }
    });
    globalObj.btoa = globalObj.codec.base64Encode;
    globalObj.atob = globalObj.codec.base64Decode;

    // URL helpers
    globalObj.url = Object.freeze({
        resolve: function(relative, base) {
            return __native_url_resolve(String(relative ?? ''), String(base ?? ''));
        },
        parseQuery: function(input) {
            const str = String(input ?? '');
            const qIndex = str.indexOf('?');
            const raw = qIndex >= 0 ? str.slice(qIndex + 1).split('#')[0] : str.replace(/^\?/, '');
            const out = {};
            if (!raw) return out;
            raw.split('&').forEach(function(pair) {
                if (!pair) return;
                const eq = pair.indexOf('=');
                const k = eq >= 0 ? pair.slice(0, eq) : pair;
                const v = eq >= 0 ? pair.slice(eq + 1) : '';
                out[__native_url_decode(k)] = __native_url_decode(v);
            });
            return out;
        },
        buildQuery: function(params) {
            if (!params || typeof params !== 'object') return '';
            return Object.keys(params)
                .filter(function(k) { return params[k] !== undefined && params[k] !== null; })
                .map(function(k) {
                    return __native_url_encode(k) + '=' + __native_url_encode(String(params[k]));
                })
                .join('&');
        }
    });

    // HTML DOM Wrapper (package:html)
    function wrapElement(handle) {
        if (!handle || handle <= 0) return null;
        return {
            _handle: handle,
            select: function(selector) {
                const handles = __native_html_select(handle, String(selector ?? ''));
                return (handles || []).map(wrapElement).filter(Boolean);
            },
            selectFirst: function(selector) {
                const h = __native_html_select_first(handle, String(selector ?? ''));
                return wrapElement(h);
            },
            text: function() { return __native_html_text(handle, false); },
            ownText: function() { return __native_html_text(handle, true); },
            html: function() { return __native_html_inner(handle); },
            outerHtml: function() { return __native_html_outer(handle); },
            data: function() { return __native_html_data(handle); },
            attr: function(name) { return __native_html_attr(handle, String(name ?? '')); },
            hasAttr: function(name) { return Boolean(__native_html_has_attr(handle, String(name ?? ''))); },
            absUrl: function(attrName) { return __native_html_abs_url(handle, String(attrName ?? 'href')); },
            tagName: function() { return __native_html_tag(handle); },
            id: function() { return __native_html_id(handle); },
            hasClass: function(cls) { return Boolean(__native_html_has_class(handle, String(cls ?? ''))); },
            parent: function() { return wrapElement(__native_html_parent(handle)); },
            children: function() {
                const handles = __native_html_children(handle);
                return (handles || []).map(wrapElement).filter(Boolean);
            },
            nextSibling: function() { return wrapElement(__native_html_next_sibling(handle)); },
            prevSibling: function() { return wrapElement(__native_html_prev_sibling(handle)); }
        };
    }

    globalObj.html = Object.freeze({
        parse: function(rawHtml, baseUrl) {
            return wrapElement(__native_html_parse(String(rawHtml ?? ''), String(baseUrl ?? ''), false));
        },
        parseFragment: function(rawHtml, baseUrl) {
            return wrapElement(__native_html_parse(String(rawHtml ?? ''), String(baseUrl ?? ''), true));
        }
    });

    // Persistent Storage (shared across all features of this packageName)
    globalObj.storage = Object.freeze({
        get: function(key, defaultValue) {
            const fallback = (arguments.length >= 2) ? defaultValue : null;
            const raw = __native_storage_get(String(key));
            if (raw === null || raw === undefined) return fallback;
            try { return JSON.parse(raw); } catch (_) { return fallback; }
        },
        set: function(key, value) {
            if (value === undefined || value === null) {
                __native_storage_remove(String(key));
                return;
            }
            __native_storage_set(String(key), JSON.stringify(value));
        },
        remove: function(key) { __native_storage_remove(String(key)); },
        has: function(key) { return Boolean(__native_storage_has(String(key))); },
        keys: function() { return __native_storage_keys() || []; },
        getAll: function() {
            try { return JSON.parse(__native_storage_get_all()); } catch (_) { return {}; }
        },
        clear: function() { __native_storage_clear(); }
    });

    // Cookie Jar (shared across WebView verification, HTTP client, and all features of this packageName)
    globalObj.cookies = Object.freeze({
        get: function(name, targetUrl) {
            const all = __native_cookies_get_all(String(targetUrl ?? '')) || {};
            return Object.prototype.hasOwnProperty.call(all, name) ? all[name] : null;
        },
        getAll: function(targetUrl) {
            return __native_cookies_get_all(String(targetUrl ?? '')) || {};
        },
        getHeader: function(targetUrl) {
            return __native_cookies_get_header(String(targetUrl ?? '')) || '';
        },
        set: function(name, value, options) {
            const opts = (options && typeof options === 'object') ? options : {};
            __native_cookies_set(
                String(name),
                String(value ?? ''),
                String(opts.domain ?? ''),
                String(opts.path ?? '/'),
                Boolean(opts.secure ?? false)
            );
        },
        remove: function(name, domain) {
            __native_cookies_remove(String(name), String(domain ?? ''));
        },
        clear: function() {
            __native_cookies_clear();
        }
    });

    // HTTP Client
    function normalizeHttpResponse(rawJson) {
        const parsed = JSON.parse(rawJson);
        const headers = parsed.headers || {};
        return {
            status: parsed.status,
            ok: parsed.ok,
            url: parsed.url,
            headers: headers,
            body: parsed.body || '',
            bodyBase64: parsed.bodyBase64 || '',
            header: function(name) {
                const target = String(name ?? '').toLowerCase();
                const keys = Object.keys(headers);
                for (let i = 0; i < keys.length; i++) {
                    if (keys[i].toLowerCase() === target) return headers[keys[i]];
                }
                return null;
            },
            json: function() { return JSON.parse(parsed.body || 'null'); },
            dom: function() { return globalObj.html.parse(parsed.body || '', parsed.url || ''); }
        };
    }

    function requestImpl(options) {
        if (typeof options === 'string') {
            options = { url: options };
        }
        if (!options || typeof options !== 'object') {
            throw new Error('http.request expects an options object or URL string.');
        }
        const req = {
            url: String(options.url ?? ''),
            method: String(options.method ?? 'GET').toUpperCase(),
            headers: Object.assign({}, options.headers || {}),
            params: options.params || null,
            encoding: options.encoding || null,
            timeout: (typeof options.timeout === 'number') ? options.timeout : null,
            followRedirects: (options.followRedirects !== undefined) ? Boolean(options.followRedirects) : true,
            includeCookies: (options.includeCookies !== undefined) ? Boolean(options.includeCookies) : true,
            saveCookies: (options.saveCookies !== undefined) ? Boolean(options.saveCookies) : true
        };

        function hasContentType(hdrs) {
            return Object.keys(hdrs).some(function(k) { return k.toLowerCase() === 'content-type'; });
        }

        if (options.json !== undefined) {
            req.body = JSON.stringify(options.json);
            if (!hasContentType(req.headers)) {
                req.headers['Content-Type'] = 'application/json; charset=utf-8';
            }
        } else if (options.form && typeof options.form === 'object') {
            req.body = globalObj.url.buildQuery(options.form);
            if (!hasContentType(req.headers)) {
                req.headers['Content-Type'] = 'application/x-www-form-urlencoded; charset=utf-8';
            }
        } else if (options.body !== undefined && options.body !== null) {
            if (typeof options.body === 'object') {
                req.body = JSON.stringify(options.body);
                if (!hasContentType(req.headers)) {
                    req.headers['Content-Type'] = 'application/json; charset=utf-8';
                }
            } else {
                req.body = String(options.body);
            }
        } else if (options.bodyBase64) {
            req.bodyBase64 = String(options.bodyBase64);
        }

        const rawResp = __native_http_request(JSON.stringify(req));
        return normalizeHttpResponse(rawResp);
    }

    globalObj.http = Object.freeze({
        request: requestImpl,
        get: function(targetUrl, options) {
            const merged = Object.assign({}, options || {}, { url: targetUrl, method: 'GET' });
            return requestImpl(merged);
        },
        post: function(targetUrl, body, options) {
            const merged = Object.assign({}, options || {}, { url: targetUrl, method: 'POST' });
            if (body !== undefined && body !== null && merged.body === undefined && merged.form === undefined && merged.json === undefined) {
                if (typeof body === 'object') {
                    merged.form = body;
                } else {
                    merged.body = String(body);
                }
            }
            return requestImpl(merged);
        }
    });

    // CommonJS module loader across packaged ZIP files
    const moduleCache = Object.create(null);
    globalObj.__bgm_makeRequire = function(baseDir) {
        return function require(requestedPath) {
            const loaded = __native_read_module(String(requestedPath), String(baseDir || ''));
            if (!loaded) return undefined;
            const fullPath = loaded.path;
            if (Object.prototype.hasOwnProperty.call(moduleCache, fullPath)) {
                return moduleCache[fullPath].exports;
            }
            const mod = { exports: {} };
            moduleCache[fullPath] = mod;
            const childRequire = globalObj.__bgm_makeRequire(loaded.dir);
            const wrapper = new Function('exports', 'require', 'module', '__filename', '__dirname', loaded.source);
            wrapper(mod.exports, childRequire, mod, fullPath, loaded.dir);
            return mod.exports;
        };
    };

    // Control signals
    globalObj.bgm = Object.freeze({
        manifest: globalObj.env.manifest,
        requireCookieVerification: function(reason) {
            __native_require_cookie_verification(String(reason ?? ''));
        },
        invalidateCookiesAndRequireVerification: function(reason) {
            __native_clear_cookies_silent();
            __native_require_cookie_verification(String(reason ?? ''));
        },
        failSearch: function(message) {
            __native_fail_search(String(message ?? ''));
        }
    });
})();
''';
