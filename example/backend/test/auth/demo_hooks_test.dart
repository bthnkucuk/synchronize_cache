import 'dart:io';

import 'package:dart_frog/dart_frog.dart';
import 'package:demo_backend/auth/demo_hooks.dart';
import 'package:mocktail/mocktail.dart';
import 'package:test/test.dart';

class _MockRequestContext extends Mock implements RequestContext {}

/// The test hooks act for whoever a request names, without a token: a
/// server that others reach must not answer them (security pass,
/// 2026-10-02).
void main() {
  group('demoHooksEnabled', () {
    test('DEMO_HOOKS=on and off decide', () {
      expect(demoHooksEnabled(environment: {'DEMO_HOOKS': 'on'}), isTrue);
      expect(demoHooksEnabled(environment: {'DEMO_HOOKS': 'off'}), isFalse);
    });

    test('without it, a server with asserts on (dart_frog dev, the tests) '
        'answers them', () {
      var asserts = false;
      assert(asserts = true, 'never fails');
      expect(demoHooksEnabled(environment: const {}), asserts);
      expect(asserts, isTrue, reason: 'dart test runs with asserts on');
    });
  });

  group('demoHooks', () {
    late bool handled;

    Future<Response> send(bool enabled, String method, String path) async {
      handled = false;
      final context = _MockRequestContext();
      when(() => context.request)
          .thenReturn(Request(method, Uri.parse('http://localhost$path')));
      return demoHooks(enabled: enabled)((_) {
        handled = true;
        return Response();
      })(context);
    }

    for (final (method, path) in [
      ('POST', '/reset'),
      ('POST', '/simulate/edit'),
      ('GET', '/simulate/state?user=alice'),
    ]) {
      test('off: $method $path is a 404, and reaches nothing', () async {
        final response = await send(false, method, path);

        expect(response.statusCode, HttpStatus.notFound);
        expect(handled, isFalse);
      });

      test('on: $method $path is answered', () async {
        await send(true, method, path);

        expect(handled, isTrue);
      });
    }

    for (final path in ['/todos', '/health', '/auth/login', '/ws']) {
      test('off: $path is answered as ever', () async {
        await send(false, 'GET', path);

        expect(handled, isTrue);
      });
    }
  });
}
