import 'dart:collection';

import 'package:http/http.dart' as http;
import 'package:offline_first_sync_conformance/offline_first_sync_conformance.dart';
import 'package:offline_first_sync_conformance/src/checks/support.dart';
import 'package:offline_first_sync_conformance/src/wire.dart';
import 'package:test/test.dart';

/// Map wrapper that counts `operator []` lookups for `'id'` so incremental
/// counting in [Walk.counts] can be verified deterministically.
final class _CountingIdMap extends MapBase<String, Object?> {
  _CountingIdMap(this._inner, {required this.onIdRead});

  final Map<String, Object?> _inner;
  final void Function() onIdRead;

  @override
  Object? operator [](Object? key) {
    if (key == 'id') onIdRead();
    return _inner[key];
  }

  @override
  void operator []=(String key, Object? value) => _inner[key] = value;

  @override
  void clear() => _inner.clear();

  @override
  Iterable<String> get keys => _inner.keys;

  @override
  Iterable<Object?> get values => _inner.values;

  @override
  Object? remove(Object? key) => _inner.remove(key);
}

/// What a run is given, and how the kit builds its requests: as
/// RestTransport builds them.
void main() {
  group('ConformanceOptions', () {
    test('a bare token is a bearer; a value with a scheme is kept', () {
      ConformanceOptions options(String token) =>
          ConformanceOptions(baseUrl: Uri.parse('http://x'), token: token);
      expect(options('abc').authorization, 'Bearer abc');
      expect(options(' abc ').authorization, 'Bearer abc');
      expect(options('Token abc').authorization, 'Token abc');
      expect(options('Bearer abc').authorization, 'Bearer abc');
    });

    test('the feed\'s path defaults to the demo backend\'s', () {
      ConformanceOptions options(FeedKind feed, [String? path]) =>
          ConformanceOptions(
            baseUrl: Uri.parse('http://x'),
            token: 't',
            feed: feed,
            feedPath: path,
          );
      expect(options(FeedKind.ws).feedPath, '/ws');
      expect(options(FeedKind.socketio).feedPath, '/socket_io');
      expect(options(FeedKind.socketio, '/socket.io').feedPath, '/socket.io');
    });

    test('--throttle reads a method, a path and a JSON body', () {
      final hook = ThrottleHook.parse(
        'post /simulate/throttle {"requests":1,"retryAfter":1}',
      );
      expect(hook.method, 'POST');
      expect(hook.path, '/simulate/throttle');
      expect(hook.body, '{"requests":1,"retryAfter":1}');
      expect(ThrottleHook.parse('POST /hook').body, isNull);
      expect(() => ThrottleHook.parse('nothing'), throwsFormatException);
      expect(
        () => ThrottleHook.parse('POST /hook {not json'),
        throwsFormatException,
      );
    });
  });

  group('Wire', () {
    final wire = Wire(
      base: Uri.parse('https://api.example.com/v1/?tenant=7'),
      authorization: 'Bearer t',
      kind: 'todos',
      client: http.Client(),
    );

    test('an id is one path segment below the kind, under the base\'s path '
        'and with its query', () {
      expect(
        wire.entity('key a+b:ç').toString(),
        'https://api.example.com/v1/todos/key%20a+b:%C3%A7?tenant=7',
      );
      expect(
        wire.entity('a/b?c#d').toString(),
        'https://api.example.com/v1/todos/a%2Fb%3Fc%23d?tenant=7',
      );
      expect(
        wire.collection({'limit': '3'}).toString(),
        'https://api.example.com/v1/todos?tenant=7&limit=3',
      );
      expect(
        wire.path('batch').toString(),
        'https://api.example.com/v1/batch?tenant=7',
      );
    });

    test('RestTransport\'s headers, with the token or another', () {
      expect(wire.headers(), {
        'Accept': 'application/json',
        'Content-Type': 'application/json',
        'Authorization': 'Bearer t',
      });
      expect(wire.headers(authorizationOverride: ''), {
        'Accept': 'application/json',
        'Content-Type': 'application/json',
      });
    });

    test('a record is what the client takes for one', () {
      expect(recordOf({'id': 'a'}), isNotNull);
      expect(recordOf({'updated_at': 'x'}), isNotNull);
      expect(recordOf({'ok': true}), isNull);
      expect(
        recordOf({
          'data': {'id': 'a'},
        }),
        isNull,
      );
      expect(
        conflictRecordOf({
          'error': 'conflict',
          'current': {'id': 'a'},
        }),
        {'id': 'a'},
      );
      expect(
        conflictRecordOf({
          'serverData': {'id': 'b'},
        }),
        {'id': 'b'},
      );
      expect(conflictRecordOf({'error': 'conflict'}), isNull);
    });

    test('versions are read and written back as the client does', () {
      final at = parsedTimestamp('2025-01-15T12:00:00Z')!;
      expect(clientForm(at), '2025-01-15T12:00:00.000Z');
      expect(
        clientForm(parsedTimestamp('2025-01-15T12:00:00.123456789+00:00')!),
        '2025-01-15T12:00:00.123456Z',
      );
      expect(
        parsedTimestamp('2025-01-15 12:00:00.5')!.isUtc,
        isTrue,
        reason: 'zone-less is read as UTC',
      );
      expect(
        parsedTimestamp(1736942400000),
        DateTime.utc(2025, 1, 15, 12),
        reason: 'an integer is milliseconds since the epoch (core 0.3.0)',
      );
      expect(parsedTimestamp('not a time'), isNull);
    });
  });

  group('Walk', () {
    test('counts incrementally across pages in O(N) id lookups', () {
      const pageCount = 10;
      const pageSize = 10;
      const totalItems = pageCount * pageSize;
      var idReads = 0;

      final walk = Walk();
      final wanted = {
        for (var i = 0; i < pageCount; i++) 'rec-${(i * 10) + 9}',
      };

      for (var page = 0; page < pageCount; page++) {
        walk.addItems([
          for (var i = 0; i < pageSize; i++)
            _CountingIdMap({
              'id': 'rec-${page * pageSize + i}',
            }, onIdRead: () => idReads++),
        ]);
        wanted.every(walk.counts.containsKey);
      }

      final counts = walk.counts;
      expect(counts, hasLength(totalItems));
      expect(
        idReads,
        lessThanOrEqualTo(totalItems),
        reason:
            'Walk.counts should maintain id frequencies incrementally as pages '
            'are added so each record id is read at most once.',
      );
    });
  });
}
