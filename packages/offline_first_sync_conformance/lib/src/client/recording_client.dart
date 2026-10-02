import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:offline_first_sync_conformance/src/wire.dart';

/// The real client's HTTP: the run's client, every request recorded in the
/// run's [Wire] as the kit's own are, and `X-Device-Id` added to each — what
/// an app that names its device does with a client of its own.
final class RecordingClient extends http.BaseClient {
  RecordingClient(this._inner, this._wire, {this.device});

  final http.Client _inner;
  final Wire _wire;
  final String? device;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    final named = device;
    if (named != null) request.headers['X-Device-Id'] = named;
    final body = request is http.Request ? request.body : null;
    final watch = Stopwatch()..start();
    try {
      final response = await _inner.send(request);
      final bytes = await response.stream.toBytes();
      _wire.record(
        Exchange(
          method: request.method,
          url: request.url,
          requestHeaders: {...request.headers},
          requestBody: body,
          status: response.statusCode,
          responseHeaders: {
            for (final MapEntry(:key, :value) in response.headers.entries)
              key.toLowerCase(): value,
          },
          responseBody: utf8.decode(bytes, allowMalformed: true),
          took: watch.elapsed,
        ),
      );
      return http.StreamedResponse(
        http.ByteStream.fromBytes(bytes),
        response.statusCode,
        contentLength: bytes.length,
        request: response.request,
        headers: response.headers,
        isRedirect: response.isRedirect,
        persistentConnection: response.persistentConnection,
        reasonPhrase: response.reasonPhrase,
      );
    } on Object catch (error) {
      _wire.record(
        Exchange(
          method: request.method,
          url: request.url,
          requestHeaders: {...request.headers},
          requestBody: body,
          error: '$error',
          took: watch.elapsed,
        ),
      );
      rethrow;
    }
  }

  /// The run's client is the run's to close.
  @override
  void close() {}
}
