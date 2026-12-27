import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

/// Per-user single-instance handoff. The OS releases the file lock if the
/// primary process exits or crashes. The endpoint is loopback-only and
/// protected by a fresh random token in the user's app support directory.
class WindowsSingleInstance {
  final RandomAccessFile _lock;
  final HttpServer _server;
  final File _endpoint;
  final String _token;
  final _requests = StreamController<List<String>>();
  final _received = <String>{};

  Stream<List<String>> get files => _requests.stream;

  WindowsSingleInstance._(this._lock, this._server, this._endpoint, this._token);

  static String _randomId() {
    final random = Random.secure();
    return base64Url.encode(List.generate(32, (_) => random.nextInt(256)));
  }

  static File _endpointFor(Directory directory) =>
      File(directory.path + Platform.pathSeparator + 'endpoint.json');

  /// Returns a host for the primary process, or null once the existing
  /// process has acknowledged this launch. Retry while the host starts.
  static Future<WindowsSingleInstance?> start(
      Directory directory, List<String> arguments) async {
    await directory.create(recursive: true);
    final endpoint = _endpointFor(directory);
    final requestId = _randomId();
    for (var attempt = 0; attempt < 40; attempt++) {
      final lock = await File(directory.path + Platform.pathSeparator + 'instance.lock')
          .open(mode: FileMode.append);
      var acquired = false;
      try {
        await lock.lock(FileLock.exclusive, 0, 1);
        acquired = true;
      } on FileSystemException {
        await lock.close();
      }
      if (acquired) {
        HttpServer? server;
        try {
          server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
          final host = WindowsSingleInstance._(lock, server, endpoint, _randomId());
          server.listen((request) => unawaited(host._handle(request)));
          await endpoint.writeAsString(jsonEncode({
            'port': server.port, 'token': host._token,
          }), flush: true);
          return host;
        } catch (_) {
          await server?.close(force: true);
          await lock.close();
          rethrow;
        }
      }
      if (await forward(directory, arguments, requestId: requestId)) return null;
      await Future<void>.delayed(const Duration(milliseconds: 150));
    }
    throw StateError('Die laufende MP3-by-Glasi-Instanz antwortet nicht.');
  }

  // Also used by tests to exercise the real local transport.
  static Future<bool> forward(Directory directory, List<String> arguments,
      {String? requestId}) async {
    final client = HttpClient()..connectionTimeout = const Duration(milliseconds: 500);
    try {
      final data = jsonDecode(await _endpointFor(directory).readAsString()) as Map;
      final port = data['port'] as int;
      final token = data['token'] as String;
      final request = await client.postUrl(Uri(
        scheme: 'http', host: '127.0.0.1', port: port, path: '/open',
      )).timeout(const Duration(milliseconds: 800));
      request.headers.set('x-glasi-token', token);
      request.headers.contentType = ContentType.json;
      request.add(utf8.encode(jsonEncode({
        'id': requestId ?? _randomId(), 'files': arguments,
      })));
      final response = await request.close().timeout(const Duration(seconds: 1));
      await response.drain<void>().timeout(const Duration(seconds: 1));
      return response.statusCode == HttpStatus.ok;
    } catch (_) {
      return false;
    } finally {
      client.close(force: true);
    }
  }

  Future<void> _handle(HttpRequest request) async {
    try {
      if (request.method != 'POST' || request.uri.path != '/open' ||
          request.headers.value('x-glasi-token') != _token) {
        request.response.statusCode = HttpStatus.forbidden;
        return;
      }
      final bytes = <int>[];
      await for (final chunk in request.timeout(const Duration(seconds: 2))) {
        bytes.addAll(chunk);
        if (bytes.length > 256 * 1024) {
          request.response.statusCode = HttpStatus.requestEntityTooLarge;
          return;
        }
      }
      final data = jsonDecode(utf8.decode(bytes)) as Map;
      final id = data['id'] as String;
      final files = (data['files'] as List).cast<String>().toList(growable: false);
      if (_received.add(id)) {
        if (_received.length > 1024) _received.remove(_received.first);
        if (files.isNotEmpty) _requests.add(files);
      }
      request.response.statusCode = HttpStatus.ok;
    } catch (_) {
      request.response.statusCode = HttpStatus.badRequest;
    } finally {
      await request.response.close();
    }
  }

  Future<void> close() async {
    await _server.close(force: true);
    try { await _endpoint.delete(); } on FileSystemException {}
    await _lock.close();
    unawaited(_requests.close());
  }
}
