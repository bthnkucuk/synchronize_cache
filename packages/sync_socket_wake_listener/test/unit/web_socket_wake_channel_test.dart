// The plain WebSocket wire, end to end, against a feed shaped like the
// example backend's `GET /ws`.
@TestOn('vm')
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart' show GeneratedDatabase;
import 'package:flutter_test/flutter_test.dart';
import 'package:sync_socket_wake_listener/sync_socket_wake_listener.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

import '../support/fake_feed_server.dart';

const _timeout = Duration(seconds: 5);
const _quiet = Duration(milliseconds: 300);

/// The example app's reading of the feed.
WakeMessage? _parseFeed(Object? message) {
  final frame = jsonDecode(message! as String) as Map<String, Object?>;
  final kind = frame['kind'];
  return frame['type'] == 'changed' && kind is String
      ? WakeMessage(kind)
      : null;
}

Map<String, Object?> _changed(String kind) => {
  'type': 'changed',
  'kind': kind,
  'userId': 'alice',
  'id': '$kind-1',
  'at': '2026-09-27T10:00:00.000Z',
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  // The test binding answers every HTTP request with a mock; these tests
  // talk to a real server on the loopback interface.
  late HttpOverrides? mocked;
  setUpAll(() {
    mocked = HttpOverrides.current;
    HttpOverrides.global = null;
  });
  tearDownAll(() => HttpOverrides.global = mocked);

  late FakeFeedServer server;
  late List<WakeChannelEvent> events;
  final channels = <WebSocketWakeChannel>[];

  setUp(() async {
    server = await FakeFeedServer.start();
    events = [];
  });

  tearDown(() async {
    for (final channel in channels) {
      await channel.dispose();
    }
    channels.clear();
    await server.close();
  });

  WebSocketWakeChannel open({
    WakeMessageParser parse = _parseFeed,
    WebSocketAuthProvider? authProvider,
  }) {
    final channel = WebSocketWakeChannel(
      url: server.url,
      parse: parse,
      authProvider: authProvider,
    );
    channels.add(channel);
    channel.events.listen(events.add);
    return channel;
  }

  Future<T> next<T extends WakeChannelEvent>(WebSocketWakeChannel channel) =>
      channel.events
          .firstWhere((e) => e is T)
          .timeout(_timeout)
          .then((e) => e as T);

  group('WebSocketWakeChannel', () {
    test('reads the /ws feed: hello is no wake, changed is, and both reach '
        'messages', () async {
      final channel = open();
      final messages = <Object?>[];
      channel.messages.listen(messages.add);
      final connected = next<WakeChannelConnected>(channel);
      unawaited(channel.connect());
      await server.connectionNumber(1).timeout(_timeout);
      await connected;

      final woken = next<WakeReceived>(channel);
      server.broadcast(_changed('todos'));

      expect((await woken).message, const WakeMessage('todos'));
      expect(messages.map((m) => jsonDecode(m! as String)['type']), [
        'hello',
        'changed',
      ]);
      expect(events.whereType<WakeReceived>(), hasLength(1));
    });

    test(
      'the auth provider\'s query and headers go with the handshake',
      () async {
        final channel = open(
          authProvider: () async => const WebSocketAuth(
            query: {'token': 't-1'},
            headers: {'Authorization': 'Bearer t-1'},
          ),
        );
        unawaited(channel.connect());
        final client = await server.connectionNumber(1).timeout(_timeout);

        expect(client.uri.path, '/ws');
        expect(client.uri.queryParameters, {'token': 't-1'});
        expect(client.headers.value('authorization'), 'Bearer t-1');
      },
    );

    test('a closed feed is reported, and the channel does not come back by '
        'itself', () async {
      final channel = open();
      unawaited(channel.connect());
      final client = await server.connectionNumber(1).timeout(_timeout);
      await next<WakeChannelConnected>(channel);

      final dropped = next<WakeChannelDisconnected>(channel);
      await client.close(WebSocketStatus.goingAway, 'restarting');
      final event = await dropped;

      expect(event.reason, 'connection closed (1001 restarting)');
      expect(event.retrying, isFalse);
      expect(event.refused, isFalse);
      await Future<void>.delayed(_quiet);
      expect(server.clients, hasLength(1));
    });

    test(
      'a close with 1008 and a handshake answered 401 are refusals',
      () async {
        final channel = open();
        unawaited(channel.connect());
        final client = await server.connectionNumber(1).timeout(_timeout);
        await next<WakeChannelConnected>(channel);
        final closed = next<WakeChannelDisconnected>(channel);
        await client.close(WebSocketStatus.policyViolation, 'bad token');
        expect((await closed).refused, isTrue);

        server.refuseWith = HttpStatus.unauthorized;
        final refused = next<WakeChannelDisconnected>(channel);
        unawaited(channel.connect());
        final event = await refused;
        expect(event.refused, isTrue);
        expect(event.reason, contains('401'));
      },
    );

    test(
      'a parser that throws is reported, and the feed keeps going',
      () async {
        final channel = open(
          parse: (message) => message == 'boom'
              ? throw const FormatException('not a frame')
              : _parseFeed(message),
        );
        unawaited(channel.connect());
        await server.connectionNumber(1).timeout(_timeout);

        final woken = next<WakeReceived>(channel);
        server
          ..broadcast('boom')
          ..broadcast(_changed('notes'));

        expect((await woken).message, const WakeMessage('notes'));
        expect(
          events.whereType<WakeChannelError>().single.error,
          isA<FormatException>(),
        );
      },
    );

    test('a channel that cannot be listened to is a failed connection, and '
        'the next connect() tries again', () async {
      var attempts = 0;
      final used = StreamController<Object?>()..stream.listen((_) {});
      final channel = WebSocketWakeChannel(
        url: server.url,
        parse: _parseFeed,
        connector: (url, _) {
          attempts++;
          return attempts == 1
              ? _StreamOnlyChannel(used.stream)
              : WebSocketChannel.connect(url);
        },
      );
      channels.add(channel);

      final dropped = next<WakeChannelDisconnected>(channel);
      unawaited(channel.connect());
      expect((await dropped).retrying, isFalse);

      final connected = next<WakeChannelConnected>(channel);
      unawaited(channel.connect());
      await connected;
      expect(attempts, 2);
      await used.close();
    });

    test('disconnect() closes the connection and reports nothing', () async {
      final channel = open();
      unawaited(channel.connect());
      final client = await server.connectionNumber(1).timeout(_timeout);
      await next<WakeChannelConnected>(channel);

      await channel.disconnect();
      await client.done.timeout(_timeout);
      await Future<void>.delayed(_quiet);

      expect(events, [isA<WakeChannelConnected>()]);
    });
  });

  test(
    'SocketWakeListener over the /ws feed: a burst of changed frames ends '
    'in one onWake, and a closed feed is reconnected and caught up',
    () async {
      final woken = <String>[];
      var catchUps = 0;
      final listener = SocketWakeListener<GeneratedDatabase>.channel(
        channel: open(),
        onWake: (kind) async => woken.add(kind),
        catchUp: () async => catchUps++,
        debounce: const Duration(milliseconds: 20),
        reconnectionDelay: const Duration(milliseconds: 50),
        reconnectionDelayMax: const Duration(milliseconds: 200),
        randomizationFactor: 0,
      );
      await listener.start();
      final client = await server.connectionNumber(1).timeout(_timeout);
      await _until(() => catchUps == 1);

      for (var i = 0; i < 3; i++) {
        server.broadcast(_changed('todos'));
      }
      await _until(() => woken.isNotEmpty);
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(woken, ['todos']);

      await client.close(WebSocketStatus.goingAway);
      await server.connectionNumber(2).timeout(_timeout);
      await _until(() => catchUps == 2);
      expect(listener.status.value.state, WakeLinkState.connected);

      await listener.dispose();
    },
  );
}

Future<void> _until(bool Function() condition) async {
  final deadline = DateTime.now().add(_timeout);
  while (!condition()) {
    if (DateTime.now().isAfter(deadline)) {
      fail('timed out waiting for a condition');
    }
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
}

/// A channel whose stream somebody else listens to already.
final class _StreamOnlyChannel implements WebSocketChannel {
  _StreamOnlyChannel(this.stream);

  @override
  final Stream<dynamic> stream;

  @override
  Future<void> get ready => Future.value();

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
