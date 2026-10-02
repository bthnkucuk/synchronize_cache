import 'dart:io';
import 'dart:typed_data';

import 'package:dart_frog/dart_frog.dart';
import 'package:demo_backend/utils/body_limit.dart';
import 'package:mocktail/mocktail.dart';
import 'package:test/test.dart';

class _MockRequestContext extends Mock implements RequestContext {}

/// One request with a body of 300 MB took the server from 673 MB to 1.79 GB
/// (security pass, 2026-10-02): a body is read up to a limit, no further.
void main() {
  const limit = 1024;

  /// What the route behind the limit read of the body, or the error it got.
  late Object? read;
  late bool handled;

  Future<Response> send(Request request) async {
    handled = false;
    read = null;
    final context = _MockRequestContext();
    when(() => context.request).thenReturn(request);
    return bodyLimit(limit: limit)((context) async {
      handled = true;
      try {
        read = await context.request.body();
        return Response();
      } on Object catch (error) {
        read = error;
        return Response(statusCode: HttpStatus.badRequest);
      }
    })(context);
  }

  Uri url(String path) => Uri.parse('http://localhost$path');

  test(
    'a Content-Length over the limit is a 413, and the route never runs',
    () async {
      final response = await send(
        Request(
          'PUT',
          url('/tags/big'),
          headers: {'content-length': '${limit + 1}'},
          body: 'x' * (limit + 1),
        ),
      );

      expect(response.statusCode, HttpStatus.requestEntityTooLarge);
      expect(handled, isFalse);
    },
  );

  test(
    'a body sent without a length fails to read once it is over the limit',
    () async {
      final response = await send(
        Request(
          'POST',
          url('/batch'),
          body: Stream<List<int>>.fromIterable([
            for (var i = 0; i < 4; i++) Uint8List(limit ~/ 2),
          ]),
        ),
      );

      expect(response.statusCode, HttpStatus.badRequest);
      expect(read, isA<RequestTooLarge>());
    },
  );

  test('a body within the limit reaches the route as it was sent', () async {
    final response = await send(
      Request('PUT', url('/todos/a'), body: '{"title": "A"}'),
    );

    expect(response.statusCode, HttpStatus.ok);
    expect(read, '{"title": "A"}');
  });

  test('a GET is passed on untouched', () async {
    final response = await send(Request('GET', url('/todos')));

    expect(response.statusCode, HttpStatus.ok);
    expect(handled, isTrue);
  });
}
