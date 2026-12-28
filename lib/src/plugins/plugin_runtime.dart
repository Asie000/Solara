import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' as crypto;
import 'package:flutter/foundation.dart';
import 'package:flutter_qjs/flutter_qjs.dart';
import 'package:html/dom.dart' as dom;
import 'package:html/parser.dart' as html;
import 'package:pointycastle/api.dart';
import 'package:pointycastle/block/aes.dart';
import 'package:pointycastle/block/modes/cbc.dart';
import 'package:pointycastle/block/modes/ecb.dart';

import '../proxy/stream_proxy.dart';
import '../security/network_guard.dart';
import 'plugin_js_runtime_script.dart';
import 'plugin_models.dart';
import 'plugin_repository.dart';
import 'ytdlp_bridge.dart';

class PluginException implements Exception {
  const PluginException(this.message);

  final String message;

  @override
  String toString() => 'PluginException: $message';
}

class PluginRuntime {
  PluginRuntime({
    required this.repository,
    String hintSourceKey = '__draft__',
    this.ytDlpBridge,
    this.allowPrivateNetwork = false,
  }) : _sourceKey = hintSourceKey;

  final PluginRepository repository;
  final YtDlpBridge? ytDlpBridge;

  /// Test/development escape hatch. Production plugins must never reach
  /// loopback, private, or link-local addresses.
  final bool allowPrivateNetwork;
  final LinkedHashMap<int, _HtmlDocumentState> _documents = LinkedHashMap();
  final List<String> _logs = <String>[];
  static const _maxLogs = 200;

  FlutterQjs? _engine;
  HttpClient? _httpClient;
  PluginManifest? _manifest;
  String _sourceKey;
  int _nextDocumentId = 1;
  bool _started = false;
  bool _disposed = false;

  String get sourceKey => _sourceKey;
  List<String> get logs => List.unmodifiable(_logs);
  PluginManifest get manifest =>
      _manifest ?? (throw const PluginException('Plugin is not initialized.'));

  void clearLogs() {
    _logs.clear();
  }

  void _recordLog(Object? message) {
    final line = _shortText(message, 600);
    if (_logs.length >= _maxLogs) {
      _logs.removeAt(0);
    }
    _logs.add(line);
    debugPrint('Plugin[$_sourceKey] $line');
  }

  Future<void> initialize(String script, {String? expectedSourceKey}) async {
    if (_started) {
      throw const PluginException('Plugin runtime is already initialized.');
    }
    if (script.trim().isEmpty) {
      throw const PluginException('Plugin script is empty.');
    }
    if (utf8.encode(script).length > 2 * 1024 * 1024) {
      throw const PluginException('Plugin script exceeds 2 MB.');
    }
    _started = true;
    _httpClient = HttpClient()
      ..connectionTimeout = const Duration(seconds: 12)
      ..idleTimeout = const Duration(seconds: 15)
      ..autoUncompress = true;
    _engine = FlutterQjs(
      timeout: 5000,
      stackSize: 512 * 1024,
      memoryLimit: 32 * 1024 * 1024,
      hostPromiseRejectionHandler: (reason) {
        debugPrint('Plugin[$_sourceKey] promise rejected: $reason');
      },
    );
    unawaited(_engine!.dispatch());
    try {
      final setter = _engine!.evaluate(
        '(name, fn) => { globalThis[name] = fn; }',
        name: '<host-bridge>',
      );
      if (setter is! JSInvokable) {
        throw const PluginException('Unable to install host bridge.');
      }
      setter.invoke(['__solaraHost', _dispatchHostCall]);
      setter.free();

      _engine!.evaluate(
        '$pluginJsRuntimeScript\n;void 0;',
        name: '<solara-runtime>',
      );
      _engine!.evaluate(
        '$script\n;void 0;',
        name: 'plugin:${expectedSourceKey ?? _sourceKey}',
      );

      var keys = await _evaluateValue('Solara.__keys()');
      if (keys is! List || keys.isEmpty) {
        try {
          _engine!.evaluate(
            'if (globalThis.source) Solara.registerSource(globalThis.source);'
            'if (globalThis.defaultSource) '
            '  Solara.registerSource(globalThis.defaultSource);'
            ';void 0;',
            name: '<plugin-source-fallback>',
          );
        } catch (_) {
          // A missing global source is reported by the manifest lookup below.
        }
        keys = await _evaluateValue('Solara.__keys()');
      }
      if (keys is! List || keys.isEmpty) {
        throw const PluginException(
          'Plugin did not call Solara.registerSource({...}).',
        );
      }

      String? selectedKey = expectedSourceKey;
      if (selectedKey == null || !keys.contains(selectedKey)) {
        if (keys.length == 1) {
          selectedKey = keys.single.toString();
        } else if (expectedSourceKey != null) {
          throw PluginException(
            'Plugin does not expose expected source "$expectedSourceKey".',
          );
        } else {
          throw const PluginException(
            'Plugin registered multiple sources; expected one source per file.',
          );
        }
      }
      _validateSourceKey(selectedKey);
      final rawManifest = await _evaluateValue(
        'Solara.__manifest(${jsonEncode(selectedKey)})',
      );
      if (rawManifest is! Map) {
        throw const PluginException('Plugin manifest is not an object.');
      }
      _sourceKey = selectedKey;
      _manifest = PluginManifest.fromJson(
        Map<String, dynamic>.from(rawManifest),
      );
      if (_manifest!.sourceKey.isEmpty) {
        throw const PluginException('Plugin manifest has no source key.');
      }
    } catch (error) {
      await dispose();
      if (error is PluginException) {
        rethrow;
      }
      throw PluginException(_shortError(error));
    }
  }

  Future<dynamic> call(String method, [List<dynamic> args = const []]) async {
    if (_disposed || _engine == null) {
      throw const PluginException('Plugin runtime is closed.');
    }
    final expression =
        'Solara.__call(${jsonEncode(_sourceKey)}, '
        '${jsonEncode(method)}, ${jsonEncode(args)})';
    try {
      return await _evaluateValue(expression);
    } catch (error) {
      throw PluginException('$method: ${_shortError(error)}');
    }
  }

  Future<dynamic> _evaluateValue(String expression) async {
    final result = _engine!.evaluate(expression, name: '<plugin-call>');
    if (result is Future) {
      return await result;
    }
    return result;
  }

  dynamic _dispatchHostCall(dynamic rawMessage) {
    if (_disposed) {
      throw const PluginException('Plugin runtime is closed.');
    }
    if (rawMessage is! Map) {
      throw const PluginException('Invalid host bridge payload.');
    }
    final message = Map<String, dynamic>.from(rawMessage);
    final operation = message['op']?.toString() ?? '';
    try {
      return switch (operation) {
        'http' => _handleHttp(message['request']),
        'html_parse' => _htmlParse(message['html']),
        'html_dispose' => _htmlDispose(message['documentId']),
        'html_query' => _htmlQuery(message, all: false),
        'html_query_all' => _htmlQuery(message, all: true),
        'html_get_by_id' => _htmlGetById(message),
        'html_root' => _htmlRoot(message),
        'html_text' => _htmlElementString(message, (element) => element.text),
        'html_inner_html' => _htmlElementString(
          message,
          (element) => element.innerHtml,
        ),
        'html_attributes' => _htmlElementStringMap(
          message,
          (element) => element.attributes.map(
            (key, value) => MapEntry(key.toString(), value),
          ),
        ),
        'html_tag_name' => _htmlElementString(
          message,
          (element) => element.localName ?? '',
        ),
        'html_children' => _htmlRelatedElements(
          message,
          (element) => element.children,
        ),
        'html_parent' => _htmlRelatedElement(
          message,
          (element) => element.parent,
        ),
        'html_next' => _htmlRelatedElement(
          message,
          (element) => element.nextElementSibling,
        ),
        'html_previous' => _htmlRelatedElement(
          message,
          (element) => element.previousElementSibling,
        ),
        'cookie_get' => _cookieGet(message['url']),
        'cookie_set' => _cookieSet(message['url'], message['cookies']),
        'cookie_delete' => _cookieDelete(message['url']),
        'cookie_clear' => _cookieClear(),
        'kv_get' => repository.getKv(
          _sourceKey,
          message['key']?.toString() ?? '',
          fallback: message['fallback'],
        ),
        'kv_set' => _kvSet(message),
        'kv_delete' => _kvDelete(message),
        'kv_keys' => repository.listKvKeys(_sourceKey),
        'crypto_digest' => _cryptoDigest(message),
        'crypto_hmac' => _cryptoHmac(message),
        'crypto_base64_encode' => base64Encode(_toBytes(message['input'])),
        'crypto_base64_decode' => _base64Decode(message),
        'crypto_aes' => _cryptoAes(message),
        'log' => _recordLog(message['message']),
        'bridge_ytdlp' => _ytDlpBridge(message['target']),
        _ => throw PluginException('Unknown host operation "$operation".'),
      };
    } catch (error) {
      if (error is PluginException) {
        rethrow;
      }
      throw PluginException(_shortError(error));
    }
  }

  Future<Map<String, dynamic>> _ytDlpBridge(dynamic rawTarget) async {
    final bridge = ytDlpBridge;
    if (bridge == null || !bridge.available) {
      throw const PluginException('yt-dlp bridge is not available.');
    }
    final target = Uri.tryParse(rawTarget?.toString().trim() ?? '');
    if (target == null ||
        (target.scheme != 'http' && target.scheme != 'https') ||
        target.host.isEmpty) {
      throw const PluginException('yt-dlp bridge requires an http/https URL.');
    }
    if (!allowPrivateNetwork) {
      await NetworkGuard.assertPublicHttpUri(target);
    }
    // Plugins never receive the user's global yt-dlp cookies.
    return bridge.dumpJson(target.toString(), includeCookies: false);
  }

  Future<Map<String, dynamic>> _handleHttp(dynamic rawRequest) async {
    final request = rawRequest is Map
        ? Map<String, dynamic>.from(rawRequest)
        : <String, dynamic>{};
    final rawUrl = request['url']?.toString().trim() ?? '';
    final initialUri = Uri.tryParse(rawUrl);
    if (initialUri == null ||
        !initialUri.hasScheme ||
        (initialUri.scheme != 'http' && initialUri.scheme != 'https') ||
        initialUri.host.isEmpty) {
      return {
        'status': 0,
        'headers': <String, String>{},
        'body': '',
        'url': rawUrl,
        'error': 'Invalid http or https URL.',
      };
    }
    var method = (request['method']?.toString() ?? 'GET').toUpperCase();
    final followRedirects = request['followRedirects'] != false;
    final timeoutMs = _asInt(
      request['timeout'],
      fallback: 15000,
    ).clamp(1000, 60000);
    final timeout = Duration(milliseconds: timeoutMs);
    final headers = request['headers'] is Map
        ? Map<String, dynamic>.from(request['headers'] as Map)
        : <String, dynamic>{};
    var bodyBytes = _encodeBody(request['data']);
    var currentUri = initialUri;
    try {
      const maxBytes = 32 * 1024 * 1024;
      HttpClientResponse? response;
      for (var hop = 0; ; hop++) {
        if (!allowPrivateNetwork) {
          await NetworkGuard.assertPublicHttpUri(currentUri);
        }
        final outgoing = await _httpClient!
            .openUrl(method, currentUri)
            .timeout(timeout);
        outgoing
          ..followRedirects = false
          ..maxRedirects = 0;
        outgoing.headers.set('user-agent', defaultProxyUserAgent);
        headers.forEach((key, value) {
          outgoing.headers.set(key, value.toString());
        });
        if (outgoing.headers.value(HttpHeaders.cookieHeader) == null) {
          final cookie = repository.cookieHeaderFor(_sourceKey, currentUri);
          if (cookie != null && cookie.isNotEmpty) {
            outgoing.headers.set(HttpHeaders.cookieHeader, cookie);
          }
        }
        if (bodyBytes != null) {
          outgoing.contentLength = bodyBytes.length;
          outgoing.add(bodyBytes);
        }
        response = await outgoing.close().timeout(timeout);
        final isRedirect = response.statusCode == 301 ||
            response.statusCode == 302 ||
            response.statusCode == 303 ||
            response.statusCode == 307 ||
            response.statusCode == 308;
        final location = response.headers.value(HttpHeaders.locationHeader);
        if (!followRedirects || !isRedirect || location == null || hop >= 8) {
          break;
        }
        // Persist cookies set on intermediate redirect hops as well.
        _storeResponseCookies(currentUri, response.headers[HttpHeaders.setCookieHeader] ?? const []);
        await response.drain<void>();
        final nextUri = currentUri.resolve(location);
        if (nextUri.scheme != 'http' && nextUri.scheme != 'https') {
          throw const PluginException('Redirect target must be http/https.');
        }
        if (currentUri.host != nextUri.host || currentUri.port != nextUri.port) {
          // Do not leak explicit credentials to a different origin.
          for (final key in headers.keys.toList()) {
            if (key.toLowerCase() == 'authorization' ||
                key.toLowerCase() == 'cookie') {
              headers.remove(key);
            }
          }
        }
        if (response.statusCode == 303 ||
            ((response.statusCode == 301 || response.statusCode == 302) &&
                method != 'GET' &&
                method != 'HEAD')) {
          method = 'GET';
          bodyBytes = null;
        }
        currentUri = nextUri;
      }

      final responseHeaders = <String, String>{};
      final setCookies = <String>[];
      response.headers.forEach((name, values) {
        if (name.toLowerCase() == 'set-cookie') {
          setCookies.addAll(values);
        } else {
          responseHeaders[name] = values.join(', ');
        }
      });
      _storeResponseCookies(currentUri, setCookies);

      final builder = BytesBuilder(copy: false);
      await for (final chunk in response.timeout(timeout)) {
        if (builder.length + chunk.length > maxBytes) {
          throw const PluginException('HTTP response exceeds 32 MB.');
        }
        builder.add(chunk);
      }
      final responseBytes = builder.takeBytes();
      final wantsBytes =
          request['responseType']?.toString().toLowerCase() == 'bytes' ||
          request['bytes'] == true;
      Object body;
      if (wantsBytes) {
        body = responseBytes;
      } else {
        body = utf8.decode(responseBytes, allowMalformed: true);
      }
      return {
        'status': response.statusCode,
        'headers': responseHeaders,
        'body': body,
        'url': currentUri.toString(),
        'error': null,
      };
    } catch (error) {
      return {
        'status': 0,
        'headers': <String, String>{},
        'body': '',
        'url': currentUri.toString(),
        'error': _shortError(error),
      };
    }
  }

  static Uint8List? _encodeBody(dynamic rawData) {
    if (rawData == null) {
      return null;
    }
    if (rawData is String) {
      return Uint8List.fromList(utf8.encode(rawData));
    }
    if (rawData is List || rawData is Uint8List) {
      return _toBytes(rawData);
    }
    return Uint8List.fromList(utf8.encode(jsonEncode(rawData)));
  }

  void _storeResponseCookies(Uri uri, List<String> headers) {
    final cookies = <PluginCookie>[];
    for (final header in headers) {
      try {
        final parsed = Cookie.fromSetCookieValue(header);
        if (!_validCookiePair(parsed.name, parsed.value)) {
          continue;
        }
        final rawDomain = (parsed.domain ?? '').trim();
        final hasDomain = rawDomain.isNotEmpty;
        final domain = hasDomain
            ? rawDomain.toLowerCase().replaceFirst(RegExp(r'^\.'), '')
            : uri.host.toLowerCase();
        if (!_isCookieDomainAllowed(uri, domain)) {
          continue;
        }
        final path = (parsed.path ?? '').startsWith('/')
            ? parsed.path!
            : _defaultCookiePath(uri);
        final hostOnly = InternetAddress.tryParse(uri.host) != null
            ? true
            : !hasDomain;
        DateTime? expiresAt;
        if (parsed.maxAge != null) {
          expiresAt = DateTime.now().add(Duration(seconds: parsed.maxAge!));
        } else if (parsed.expires != null) {
          expiresAt = parsed.expires;
        }
        cookies.add(
          PluginCookie(
            name: parsed.name,
            value: parsed.value,
            domain: domain,
            path: path,
            hostOnly: hostOnly,
            secure: parsed.secure,
            httpOnly: parsed.httpOnly,
            expiresAt: expiresAt,
          ),
        );
      } catch (_) {
        // Ignore malformed Set-Cookie headers from a remote server.
      }
    }
    if (cookies.isNotEmpty) {
      repository.storeCookies(_sourceKey, uri, cookies);
    }
  }

  List<Map<String, dynamic>> _cookieGet(dynamic rawUrl) {
    final uri = _parseUri(rawUrl, 'cookie URL');
    return [
      for (final cookie in repository.cookiesForUrl(_sourceKey, uri))
        cookie.toJs(),
    ];
  }

  dynamic _cookieSet(dynamic rawUrl, dynamic rawCookies) {
    final uri = _parseUri(rawUrl, 'cookie URL');
    final list = rawCookies is List ? rawCookies : [rawCookies];
    final cookies = <PluginCookie>[];
    final now = DateTime.now();
    for (final item in list) {
      if (item is! Map) {
        continue;
      }
      final map = Map<String, dynamic>.from(item);
      final name = map['name']?.toString() ?? '';
      final value = map['value']?.toString() ?? '';
      if (!_validCookiePair(name, value)) {
        continue;
      }
      final rawDomain = map['domain']?.toString().trim() ?? '';
      final hasDomain = rawDomain.isNotEmpty;
      final domain = hasDomain
          ? rawDomain.toLowerCase().replaceFirst(RegExp(r'^\.'), '')
          : uri.host.toLowerCase();
      if (!_isCookieDomainAllowed(uri, domain)) {
        continue;
      }
      final rawPath = map['path']?.toString().trim() ?? '';
      DateTime? expiresAt;
      final rawExpires = map['expires'];
      if (rawExpires is num) {
        final value = rawExpires.toInt();
        if (value <= 0) {
          expiresAt = DateTime.fromMillisecondsSinceEpoch(0);
        } else if (value.abs() > 100000000000) {
          expiresAt = DateTime.fromMillisecondsSinceEpoch(value);
        } else {
          expiresAt = DateTime.fromMillisecondsSinceEpoch(value * 1000);
        }
      }
      final rawMaxAge = map['maxAge'] ?? map['max-age'];
      if (rawMaxAge is num) {
        expiresAt = rawMaxAge <= 0
            ? DateTime.fromMillisecondsSinceEpoch(0)
            : now.add(Duration(seconds: rawMaxAge.toInt()));
      }
      cookies.add(
        PluginCookie(
          name: name,
          value: value,
          domain: domain,
          path: rawPath.startsWith('/') ? rawPath : _defaultCookiePath(uri),
          hostOnly: InternetAddress.tryParse(uri.host) != null
              ? true
              : !hasDomain,
          secure: map['secure'] == true,
          httpOnly: (map['httpOnly'] ?? map['http_only']) == true,
          expiresAt: expiresAt,
        ),
      );
    }
    repository.storeCookies(_sourceKey, uri, cookies);
    return null;
  }

  dynamic _cookieDelete(dynamic rawUrl) {
    final uri = _parseUri(rawUrl, 'cookie URL');
    repository.deleteCookiesForUrl(_sourceKey, uri);
    return null;
  }

  dynamic _cookieClear() {
    repository.clearCookies(_sourceKey);
    return null;
  }

  dynamic _kvSet(Map<String, dynamic> message) {
    final key = message['key']?.toString() ?? '';
    repository.setKv(_sourceKey, key, message['value']);
    return true;
  }

  dynamic _kvDelete(Map<String, dynamic> message) {
    final key = message['key']?.toString() ?? '';
    repository.deleteKv(_sourceKey, key);
    return true;
  }

  int _htmlParse(dynamic rawHtml) {
    if (_documents.length >= 16) {
      _documents.remove(_documents.keys.first);
    }
    final id = _nextDocumentId++;
    _documents[id] = _HtmlDocumentState(html.parse(rawHtml?.toString() ?? ''));
    return id;
  }

  dynamic _htmlDispose(dynamic rawId) {
    _documents.remove(_asNullableInt(rawId));
    return null;
  }

  dynamic _htmlQuery(Map<String, dynamic> message, {required bool all}) {
    final state = _htmlState(message['documentId']);
    final selector = message['selector']?.toString() ?? '';
    final element = _htmlElementOrNull(state, message['elementId']);
    if (all) {
      final found = element == null
          ? state.document.querySelectorAll(selector)
          : element.querySelectorAll(selector);
      return [for (final item in found) state.addElement(item)];
    }
    final found = element == null
        ? state.document.querySelector(selector)
        : element.querySelector(selector);
    return found == null ? null : state.addElement(found);
  }

  dynamic _htmlGetById(Map<String, dynamic> message) {
    final state = _htmlState(message['documentId']);
    final element = state.document.getElementById(
      message['id']?.toString() ?? '',
    );
    return element == null ? null : state.addElement(element);
  }

  dynamic _htmlRoot(Map<String, dynamic> message) {
    final state = _htmlState(message['documentId']);
    final root = state.document.documentElement;
    return root == null ? null : state.addElement(root);
  }

  dynamic _htmlElementString(
    Map<String, dynamic> message,
    String Function(dom.Element element) read,
  ) {
    return read(_htmlElement(message));
  }

  dynamic _htmlElementStringMap(
    Map<String, dynamic> message,
    Map<String, String> Function(dom.Element element) read,
  ) {
    return read(_htmlElement(message));
  }

  dynamic _htmlRelatedElements(
    Map<String, dynamic> message,
    List<dom.Element> Function(dom.Element element) read,
  ) {
    final state = _htmlState(message['documentId']);
    return [
      for (final item in read(_htmlElement(message))) state.addElement(item),
    ];
  }

  dynamic _htmlRelatedElement(
    Map<String, dynamic> message,
    dom.Element? Function(dom.Element element) read,
  ) {
    final state = _htmlState(message['documentId']);
    final element = read(_htmlElement(message));
    return element == null ? null : state.addElement(element);
  }

  dom.Element _htmlElement(Map<String, dynamic> message) {
    final state = _htmlState(message['documentId']);
    final index = _asNullableInt(message['elementId']);
    if (index == null || index < 0 || index >= state.elements.length) {
      throw const PluginException('Stale HTML element reference.');
    }
    return state.elements[index];
  }

  dom.Element? _htmlElementOrNull(_HtmlDocumentState state, dynamic rawIndex) {
    if (rawIndex == null) {
      return null;
    }
    final index = _asNullableInt(rawIndex);
    if (index == null || index < 0 || index >= state.elements.length) {
      throw const PluginException('Stale HTML element reference.');
    }
    return state.elements[index];
  }

  _HtmlDocumentState _htmlState(dynamic rawId) {
    final id = _asNullableInt(rawId);
    final state = id == null ? null : _documents[id];
    if (state == null) {
      throw const PluginException('Unknown or disposed HTML document.');
    }
    return state;
  }

  dynamic _cryptoDigest(Map<String, dynamic> message) {
    final hash = _hash(message['algorithm']?.toString().toLowerCase() ?? '');
    final digest = hash.convert(_toBytes(message['input']));
    return _formatBytes(
      Uint8List.fromList(digest.bytes),
      message['format']?.toString() ?? 'hex',
    );
  }

  dynamic _cryptoHmac(Map<String, dynamic> message) {
    final hash = _hash(message['algorithm']?.toString().toLowerCase() ?? '');
    final digest = crypto.Hmac(
      hash,
      _toBytes(message['key']),
    ).convert(_toBytes(message['input']));
    return _formatBytes(
      Uint8List.fromList(digest.bytes),
      message['format']?.toString() ?? 'hex',
    );
  }

  dynamic _base64Decode(Map<String, dynamic> message) {
    final bytes = base64Decode(message['input']?.toString() ?? '');
    if (message['asText'] == true) {
      return utf8.decode(bytes, allowMalformed: true);
    }
    return bytes;
  }

  dynamic _cryptoAes(Map<String, dynamic> message) {
    final mode = message['mode']?.toString().toLowerCase() ?? 'cbc';
    final encrypt = message['encrypt'] == true;
    final key = _toBytes(message['key']);
    if (key.length != 16 && key.length != 24 && key.length != 32) {
      throw const PluginException('AES key must be 16, 24 or 32 bytes.');
    }
    final input = _toBytes(message['input']);
    if (input.isEmpty || input.length % 16 != 0) {
      throw const PluginException('AES input must be a non-empty block size.');
    }
    late final Uint8List output;
    if (mode == 'ecb') {
      final cipher = ECBBlockCipher(AESEngine())
        ..init(encrypt, KeyParameter(key));
      output = Uint8List(input.length);
      for (var offset = 0; offset < input.length; offset += 16) {
        cipher.processBlock(input, offset, output, offset);
      }
    } else if (mode == 'cbc') {
      final iv = _toBytes(message['iv']);
      if (iv.length != 16) {
        throw const PluginException('AES-CBC IV must be 16 bytes.');
      }
      final cipher = CBCBlockCipher(AESEngine())
        ..init(encrypt, ParametersWithIV(KeyParameter(key), iv));
      output = Uint8List(input.length);
      for (var offset = 0; offset < input.length; offset += 16) {
        cipher.processBlock(input, offset, output, offset);
      }
    } else {
      throw PluginException('Unsupported AES mode "$mode".');
    }
    return _formatBytes(output, message['format']?.toString() ?? 'hex');
  }

  static crypto.Hash _hash(String name) {
    return switch (name) {
      'md5' => crypto.md5,
      'sha1' || 'sha-1' => crypto.sha1,
      'sha256' || 'sha-256' => crypto.sha256,
      'sha512' || 'sha-512' => crypto.sha512,
      _ => throw PluginException('Unsupported hash "$name".'),
    };
  }

  static dynamic _formatBytes(Uint8List bytes, String format) {
    return switch (format.toLowerCase()) {
      'hex' =>
        bytes.map((byte) => byte.toRadixString(16).padLeft(2, '0')).join(),
      'base64' => base64Encode(bytes),
      'bytes' || 'array' || 'list' => bytes.toList(growable: false),
      _ => throw PluginException('Unsupported byte format "$format".'),
    };
  }

  static Uint8List _toBytes(dynamic value) {
    if (value is Uint8List) {
      return value;
    }
    if (value is List) {
      return Uint8List.fromList([
        for (final item in value) (item as num).toInt() & 0xff,
      ]);
    }
    if (value is String) {
      return Uint8List.fromList(utf8.encode(value));
    }
    return Uint8List(0);
  }

  static Uri _parseUri(dynamic value, String label) {
    final raw = value?.toString().trim() ?? '';
    final uri = Uri.tryParse(raw);
    if (uri == null ||
        !uri.hasScheme ||
        (uri.scheme != 'http' && uri.scheme != 'https') ||
        uri.host.isEmpty) {
      throw PluginException('$label is not a valid http/https URL.');
    }
    return uri;
  }

  static bool _validCookiePair(String name, String value) {
    if (name.isEmpty || name.length > 1024) {
      return false;
    }
    return !RegExp(r'''[\x00-\x20\x7f();<>@,;:\\"/\[\]?={}]''').hasMatch(name) &&
        !RegExp(r'[\x00-\x08\x0a-\x1f\x7f;]').hasMatch(value);
  }

  /// RFC 6265 domain-match check: cookie domain must domain-match the origin
  /// host and must not be a bare top-level/public suffix.
  static bool _isCookieDomainAllowed(Uri originUri, String domain) {
    final host = originUri.host.toLowerCase();
    final d = domain.toLowerCase();
    if (d.isEmpty || d.startsWith('.') || d.endsWith('.')) {
      return false;
    }
    if (RegExp(r'[\x00-\x20\x7f/\\:;]').hasMatch(d)) {
      return false;
    }
    if (InternetAddress.tryParse(host) != null) {
      return d == host;
    }
    if (host != d && !host.endsWith('.$d')) {
      return false;
    }
    if (host != d && !d.contains('.')) {
      return false;
    }
    return true;
  }

  static String _defaultCookiePath(Uri uri) {
    final path = uri.path;
    if (path.isEmpty || !path.startsWith('/')) {
      return '/';
    }
    final index = path.lastIndexOf('/');
    return index <= 0 ? '/' : path.substring(0, index);
  }

  static int _asInt(dynamic value, {required int fallback}) {
    if (value is int) {
      return value;
    }
    if (value is num) {
      return value.toInt();
    }
    return int.tryParse(value?.toString() ?? '') ?? fallback;
  }

  static int? _asNullableInt(dynamic value) {
    if (value == null) {
      return null;
    }
    return _asInt(value, fallback: -1) < 0 ? null : _asInt(value, fallback: -1);
  }

  static void _validateSourceKey(String value) {
    if (!RegExp(r'^[A-Za-z0-9][A-Za-z0-9_.-]{0,63}$').hasMatch(value)) {
      throw const PluginException(
        'Plugin source key must contain only letters, digits, dot, dash or '
        'underscore (1-64 characters).',
      );
    }
  }

  static String _shortError(Object error) {
    final value = error.toString().replaceAll(RegExp(r'\s+'), ' ').trim();
    return value.length <= 500 ? value : '${value.substring(0, 497)}...';
  }

  static String _shortText(dynamic value, int maxLength) {
    final text = value?.toString().replaceAll(RegExp(r'\s+'), ' ').trim() ?? '';
    return text.length <= maxLength
        ? text
        : '${text.substring(0, maxLength - 3)}...';
  }

  Future<void> dispose() async {
    if (_disposed) {
      return;
    }
    _disposed = true;
    _documents.clear();
    _httpClient?.close(force: true);
    _httpClient = null;
    final engine = _engine;
    _engine = null;
    if (engine != null) {
      try {
        engine.port.close();
        engine.close();
      } catch (error) {
        debugPrint('Plugin[$_sourceKey] dispose warning: $error');
      }
    }
  }
}

class _HtmlDocumentState {
  _HtmlDocumentState(this.document);

  final dom.Document document;
  final List<dom.Element> elements = [];

  int addElement(dom.Element element) {
    elements.add(element);
    return elements.length - 1;
  }
}
