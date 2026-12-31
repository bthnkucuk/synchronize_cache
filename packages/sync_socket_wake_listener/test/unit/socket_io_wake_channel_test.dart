// The socket.io wire, end to end: the real `socket_io_client` against an
// Engine.IO v4 / Socket.IO v5 server running inside the test.
@TestOn('vm')
library;

import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:offline_first_sync_drift/offline_first_sync_drift.dart'
    show SyncDatabaseMixin, SyncEngine, SyncStats, SyncTrigger;
import 'package:sync_socket_wake_listener/sync_socket_wake_listener.dart';

import '../support/fake_socket_io_server.dart';

class _MockEngine extends Mock implements SyncEngine<SyncDatabaseMixin> {}

const _timeout = Duration(seconds: 5);
const _quiet = Duration(milliseconds: 400);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  // The test binding answers every HTTP request with a mock; these tests
  // talk to a real server on the loopback interface.
  late HttpOverrides? mocked;
  setUpAll(() {
    registerFallbackValue(SyncTrigger.manual);
    mocked = HttpOverrides.current;
    HttpOverrides.global = null;
  });
  tearDownAll(() => HttpOverrides.global = mocked);

  late FakeSocketIoServer server;
  late List<WakeChannelEvent> events;
  final channels = <SocketIoWakeChannel>[];

  setUp(() async {
    server = await FakeSocketIoServer.start();
    events = [];
  });

  tearDown(() async {
    for (final channel in channels) {
      await channel.dispose();
    }
    channels.clear();
    await server.close();
  });

  SocketIoWakeChannel open({
    SocketAuthProvider? auth,
    SocketUrlProvider? url,
    String path = '/realtime.io',
  }) {
    final channel = SocketIoWakeChannel(
      urlProvider: url ?? () async => server.url,
      pathProvider: () async => path,
      authProvider: auth ?? () async => {'Authorization': 'Bearer t'},
      reconnectionDelay: const Duration(milliseconds: 50),
      reconnectionDelayMax: const Duration(milliseconds: 100),
      randomizationFactor: 0,
    );
    channels.add(channel);
    channel.events.listen(events.add);
    return channel;
  }

  Future<T> next<T extends WakeChannelEvent>(SocketIoWakeChannel channel) =>
      channel.events
          .firstWhere((e) => e is T)
          .timeout(_timeout)
          .then((e) => e as T);

  group('SocketIoWakeChannel', () {
    test('connects with the auth payload and turns sync:wake into a '
        'wake', () async {
      final channel = open();
      final connected = next<WakeChannelConnected>(channel);
      unawaited(channel.connect());
      final client = await server.acceptedNumber(1).timeout(_timeout);
      await connected;

      final woken = next<WakeReceived>(channel);
      client.wake('todos');

      expect((await woken).message, const WakeMessage('todos'));
      expect(await client.auth.future, {'Authorization': 'Bearer t'});
      expect(client.uri.path, '/realtime.io/');
    });

    test('the record and the device a wake names reach its message', () async {
      final channel = open();
      unawaited(channel.connect());
      final client = await server.acceptedNumber(1).timeout(_timeout);

      final woken = next<WakeReceived>(channel);
      client.wake('todos', extra: {'id': 't1', 'device': 'B'});

      expect(
        (await woken).message,
        const WakeMessage('todos', id: 't1', device: 'B'),
      );
    });

    test('a wake sent with an ack arrives and is acknowledged', () async {
      final channel = open();
      unawaited(channel.connect());
      final client = await server.acceptedNumber(1).timeout(_timeout);

      final woken = next<WakeReceived>(channel);
      client.wake('notes', ackId: 7);

      expect((await woken).message, const WakeMessage('notes'));
      await client.acked(7).timeout(_timeout);
      expect(events.whereType<WakeChannelError>(), isEmpty);
    });

    test('a kick ends the connection, and socket.io does not come back by '
        'itself', () async {
      final channel = open();
      unawaited(channel.connect());
      final client = await server.acceptedNumber(1).timeout(_timeout);

      final dropped = next<WakeChannelDisconnected>(channel);
      client.kick();
      final event = await dropped;

      expect(event.reason, 'io server disconnect');
      expect(event.retrying, isFalse);
      expect(event.refused, isFalse);
      await Future<void>.delayed(_quiet);
      expect(server.clients, hasLength(1));

      unawaited(channel.connect());
      await server.acceptedNumber(2).timeout(_timeout);
    });

    test('a refusal by the connection middleware is reported as refused, '
        'and socket.io does not retry it', () async {
      server.decide = (_) => 'not authorized';
      final channel = open();

      final dropped = next<WakeChannelDisconnected>(channel);
      unawaited(channel.connect());
      final event = await dropped;

      expect(event.reason, 'not authorized');
      expect(event.refused, isTrue);
      expect(event.retrying, isFalse);
      await Future<void>.delayed(_quiet);
      expect(server.clients, hasLength(1));
    });

    test(
      'an auth provider that throws leaves no half-open transport',
      () async {
        final channel = open(auth: () async => throw StateError('no token'));

        final dropped = next<WakeChannelDisconnected>(channel);
        unawaited(channel.connect());
        final event = await dropped;

        expect(event.retrying, isFalse);
        expect(
          events.whereType<WakeChannelError>().single.error,
          isA<StateError>(),
        );
        await server.clients.single.done.timeout(_timeout);
      },
    );

    test('a dropped transport is retried by socket.io itself, and the '
        'connection is announced again', () async {
      final channel = open();
      unawaited(channel.connect());
      final client = await server.acceptedNumber(1).timeout(_timeout);
      await next<WakeChannelConnected>(channel);

      final dropped = next<WakeChannelDisconnected>(channel);
      final reconnected = next<WakeChannelConnected>(channel);
      await client.drop();

      expect((await dropped).retrying, isTrue);
      await server.acceptedNumber(2).timeout(_timeout);
      await reconnected;
    });

    test(
      'disconnect() while the address is being looked up opens nothing',
      () async {
        final address = Completer<String>();
        final channel = open(url: () => address.future);

        unawaited(channel.connect());
        await channel.disconnect();
        address.complete(server.url);
        await Future<void>.delayed(_quiet);

        expect(server.clients, isEmpty);
        expect(events, isEmpty);
      },
    );

    test('connect() twice while the address is being looked up opens one '
        'socket', () async {
      final address = Completer<String>();
      final channel = open(url: () => address.future);

      unawaited(channel.connect());
      unawaited(channel.connect());
      address.complete(server.url);
      await server.acceptedNumber(1).timeout(_timeout);
      await Future<void>.delayed(_quiet);

      expect(server.clients, hasLength(1));
    });

    test('a synchronous factory throw clears the opening guard so a retry '
        'connects once the url recovers', () async {
      var attempts = 0;
      final channel = open(
        url: () => ++attempts == 1 ? 'http://[::1' : server.url,
      );

      final failed = next<WakeChannelDisconnected>(channel);
      unawaited(channel.connect());
      await failed;
      expect(
        events.whereType<WakeChannelError>().single.error,
        isA<FormatException>(),
      );

      final connected = next<WakeChannelConnected>(channel);
      unawaited(channel.connect());
      await server.acceptedNumber(1).timeout(_timeout);
      await connected;
      expect(attempts, 2);
    });
  });

  group('SocketWakeListener over socket.io', () {
    late _MockEngine engine;
    late StreamController<bool> auth;
    late List<String> woken;
    late List<Object> errors;
    final listeners = <SocketWakeListener<SyncDatabaseMixin>>[];

    setUp(() {
      engine = _MockEngine();
      when(() => engine.isDisposed).thenReturn(false);
      when(() => engine.sync(trigger: any(named: 'trigger')))
          .thenAnswer((_) async => const SyncStats());
      auth = StreamController<bool>.broadcast();
      woken = [];
      errors = [];
    });

    tearDown(() async {
      for (final listener in listeners) {
        await listener.dispose();
      }
      listeners.clear();
      await auth.close();
    });

    SocketWakeListener<SyncDatabaseMixin> listen({
      required Future<Map<String, Object?>> Function() authProvider,
      String path = '/realtime.io',
    }) {
      final listener = SocketWakeListener<SyncDatabaseMixin>(
        urlProvider: () async => server.url,
        pathProvider: () async => path,
        authProvider: authProvider,
        authStateChanges: auth.stream,
        engine: engine,
        onWake: (event) async => woken.add(event.kind),
        reconnectionDelay: const Duration(milliseconds: 50),
        reconnectionDelayMax: const Duration(milliseconds: 200),
        debounce: const Duration(milliseconds: 20),
        onError: (error, _, [_]) => errors.add(error),
      );
      listeners.add(listener);
      return listener;
    }

    Future<void> until(bool Function() condition) async {
      final deadline = DateTime.now().add(_timeout);
      while (!condition()) {
        if (DateTime.now().isAfter(deadline)) {
          fail('timed out waiting for a condition');
        }
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
    }

    test('a second listener on the same host connects with its own auth '
        'payload and path, not the first one\'s', () async {
      final first = listen(authProvider: () async => {'user': 'A'});
      await first.start();
      auth.add(true);
      await server.acceptedNumber(1).timeout(_timeout);
      // The user signs out; the next one gets a listener of their own.
      await first.dispose();

      final second = listen(
        authProvider: () async => {'user': 'B'},
        path: '/other.io',
      );
      await second.start();
      auth.add(true);
      final client = await server.acceptedNumber(2).timeout(_timeout);

      expect(await client.auth.future, {'user': 'B'});
      expect(client.uri.path, '/other.io/');
    });

    test('signed in, it connects, catches up, and a burst of sync:wake ends '
        'in one onWake', () async {
      var catchUps = 0;
      when(() => engine.sync(trigger: any(named: 'trigger')))
          .thenAnswer((_) async {
            catchUps++;
            return const SyncStats();
          });
      final listener = listen(authProvider: () async => {'user': 'A'});
      await listener.start();
      auth.add(true);
      final client = await server.acceptedNumber(1).timeout(_timeout);
      await until(() => listener.status.value.state == WakeLinkState.connected);
      await until(() => catchUps == 1);

      for (var i = 0; i < 3; i++) {
        client.wake('todos');
      }
      await until(() => woken.isNotEmpty);
      await Future<void>.delayed(const Duration(milliseconds: 100));

      expect(woken, ['todos']);
    });

    test('a kick is retried with a fresh handshake that asks the auth '
        'provider again', () async {
      var authCalls = 0;
      final listener = listen(
        authProvider: () async => {'call': '${++authCalls}'},
      );
      await listener.start();
      auth.add(true);
      final client = await server.acceptedNumber(1).timeout(_timeout);

      client.kick();
      final again = await server.acceptedNumber(2).timeout(_timeout);

      expect(await again.auth.future, {'call': '2'});
      await until(() => listener.status.value.state == WakeLinkState.connected);
    });

    test('a refused handshake reads unauthorized and is reported, and the '
        'retry gets through with the refreshed token', () async {
      var token = 'expired';
      server.decide = (auth) =>
          auth?['token'] == 'expired' ? 'token expired' : null;
      final listener = listen(authProvider: () async => {'token': token});
      await listener.start();
      auth.add(true);

      await until(
        () => listener.status.value.state == WakeLinkState.unauthorized,
      );
      expect(listener.status.value.reason, 'token expired');
      expect(errors.whereType<WakeRefusedException>(), isNotEmpty);

      token = 'fresh';
      final client = await server.acceptedNumber(1).timeout(_timeout);
      expect(await client.auth.future, {'token': 'fresh'});
      await until(() => listener.status.value.state == WakeLinkState.connected);
    });
  });
}
