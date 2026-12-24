import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:dio/io.dart';

/// The transport for clients that do not bring their own Dio.
HttpClientAdapter createHttpAdapter() => KeepAliveAdapter();

/// Closes the connections of [adapter] that are not in use, so that they do
/// not keep a finished program running. It can still be used afterwards.
void closeIdleConnections(HttpClientAdapter adapter) {
  if (adapter is KeepAliveAdapter) {
    adapter._client?.idleTimeout = Duration.zero;
  }
}

/// Keeps connections open between requests for longer than Dio's three
/// seconds, so that opening a post after reading the list does not pay for a
/// new TCP and TLS handshake.
///
/// A server that says how long it keeps connections (`Keep-Alive: timeout=5`)
/// is followed, with a second to spare. A read that still meets a connection
/// the server has just closed is sent again on a new one, as browsers do.
/// Writes are not, because the server may have handled them.
final class KeepAliveAdapter implements HttpClientAdapter {
  KeepAliveAdapter() {
    _inner = IOHttpClientAdapter(
      createHttpClient: () => _client = HttpClient()..idleTimeout = _idle,
    );
  }

  static const Duration _longest = Duration(seconds: 15);
  static final RegExp _timeout = RegExp(r'timeout=(\d+)');

  late final IOHttpClientAdapter _inner;
  Duration _idle = _longest;
  HttpClient? _client;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    if (_client case final client? when client.idleTimeout != _idle) {
      client.idleTimeout = _idle;
    }

    ResponseBody response;
    try {
      response = await _inner.fetch(options, requestStream, cancelFuture);
    } on DioException catch (error) {
      if (!_isStaleConnection(error) ||
          requestStream != null ||
          (options.method != 'GET' && options.method != 'HEAD')) {
        rethrow;
      }
      response = await _inner.fetch(options, null, cancelFuture);
    }

    _follow(response.headers['keep-alive']?.first);
    return response;
  }

  static bool _isStaleConnection(DioException error) {
    final cause = error.error;

    return cause is HttpException &&
        cause.message.startsWith('Connection closed before full header');
  }

  void _follow(String? keepAlive) {
    final match = keepAlive == null ? null : _timeout.firstMatch(keepAlive);
    if (match == null) {
      return;
    }

    final seconds = int.tryParse(match[1]!) ?? 0;
    final idle = Duration(seconds: seconds > 1 ? seconds - 1 : 0);
    if (idle < _idle) {
      _idle = idle;
      _client?.idleTimeout = idle;
    }
  }

  @override
  void close({bool force = false}) => _inner.close(force: force);
}
