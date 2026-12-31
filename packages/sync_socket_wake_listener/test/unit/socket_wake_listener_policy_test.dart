// The listener's policy — when to connect, collecting wakes, retrying,
// the app lifecycle — against a channel the test drives by hand, on a fake
// clock: every delay below is exact.
@TestOn('vm')
library;

import 'dart:async';
import 'dart:ui' show AppLifecycleState;

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:offline_first_sync_drift/offline_first_sync_drift.dart'
    show SyncDatabaseMixin, SyncEngine, SyncStats, SyncTrigger;
import 'package:sync_socket_wake_listener/sync_socket_wake_listener.dart';

import '../support/fake_wake_channel.dart';

class _MockEngine extends Mock implements SyncEngine<SyncDatabaseMixin> {}

final class _SyncThrowConnectChannel implements WakeChannel {
  final _events = StreamController<WakeChannelEvent>.broadcast();
  int attempts = 0;

  @override
  Stream<WakeChannelEvent> get events => _events.stream;

  @override
  Future<void> connect() {
    attempts++;
    throw StateError('sync connect failure');
  }

  @override
  Future<void> disconnect() => Future<void>.value();

  Future<void> close() => _events.close();
}

const _window = Duration(milliseconds: 300);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() {
    registerFallbackValue(<String>{});
    registerFallbackValue(SyncTrigger.manual);
  });

  late _MockEngine engine;
  late FakeWakeChannel channel;
  late List<String> woken;
  late int catchUps;
  late List<Object> errors;

  setUp(() {
    engine = _MockEngine();
    when(() => engine.isDisposed).thenReturn(false);
    when(() => engine.kinds).thenReturn(const {'todos', 'notes'});
    when(() => engine.pullableKinds).thenReturn(const {'todos', 'notes'});
    when(() => engine.sync(trigger: any(named: 'trigger')))
        .thenAnswer((_) async => const SyncStats());
    when(
      () => engine.sync(
        pushKinds: any(named: 'pushKinds'),
        pullKinds: any(named: 'pullKinds'),
        trigger: any(named: 'trigger'),
      ),
    ).thenAnswer((_) async => const SyncStats());
    channel = FakeWakeChannel();
    woken = [];
    catchUps = 0;
    errors = [];
  });

  SocketWakeListener<SyncDatabaseMixin> listener({
    Stream<bool>? authStateChanges,
    Future<void> Function(WakeEvent event)? onWake,
    Future<void> Function()? catchUp,
    Future<void> Function(String reason)? onRefused,
    bool engineDefaults = false,
  }) => SocketWakeListener<SyncDatabaseMixin>.channel(
    channel: channel,
    engine: engine,
    authStateChanges: authStateChanges,
    onWake: engineDefaults
        ? null
        : onWake ?? (event) async => woken.add(event.kind),
    catchUp: engineDefaults ? null : catchUp ?? () async => catchUps++,
    onRefused: onRefused,
    reconnectionDelay: const Duration(seconds: 1),
    reconnectionDelayMax: const Duration(seconds: 8),
    randomizationFactor: 0,
    onError: (error, _, [_]) => errors.add(error),
  );

  /// Starts [l] with the channel connected and the first catch-up done.
  void connect(FakeAsync async, SocketWakeListener<SyncDatabaseMixin> l) {
    unawaited(l.start());
    async.flushMicrotasks();
    channel.accept();
    async.elapse(_window);
  }

  group('when to connect', () {
    test('without an auth stream it connects on start, closes when the app '
        'is hidden and connects again when it is shown', () {
      fakeAsync((async) {
        final l = listener();
        connect(async, l);
        expect(channel.connects, 1);
        expect(catchUps, 1);
        expect(l.status.value, const WakeLinkStatus(WakeLinkState.connected));

        l.didChangeAppLifecycleState(AppLifecycleState.hidden);
        async.flushMicrotasks();
        expect(channel.open, isFalse);
        expect(l.status.value, WakeLinkStatus.off);

        l
          ..didChangeAppLifecycleState(AppLifecycleState.paused)
          ..didChangeAppLifecycleState(AppLifecycleState.hidden)
          ..didChangeAppLifecycleState(AppLifecycleState.inactive);
        async.flushMicrotasks();
        expect(channel.connects, 2);
        expect(l.status.value.state, WakeLinkState.connecting);
        unawaited(l.dispose());
      });
    });

    test('resuming while signed out opens nothing, asks for nothing and '
        'syncs nothing', () {
      fakeAsync((async) {
        final auth = StreamController<bool>.broadcast();
        final l = listener(authStateChanges: auth.stream);
        unawaited(l.start());
        async.flushMicrotasks();

        l
          ..didChangeAppLifecycleState(AppLifecycleState.hidden)
          ..didChangeAppLifecycleState(AppLifecycleState.resumed);
        async.elapse(const Duration(minutes: 5));

        expect(channel.connects, 0);
        expect(catchUps, 0);
        expect(l.status.value, WakeLinkStatus.off);

        auth.add(false);
        l
          ..didChangeAppLifecycleState(AppLifecycleState.hidden)
          ..didChangeAppLifecycleState(AppLifecycleState.resumed);
        async.elapse(const Duration(minutes: 5));
        expect(channel.connects, 0);

        auth.add(true);
        async.flushMicrotasks();
        expect(channel.connects, 1);
        unawaited(l.dispose());
        unawaited(auth.close());
      });
    });

    test('inactive is still on screen: a Control Center glance costs no '
        'handshake and no catch-up', () {
      fakeAsync((async) {
        final l = listener();
        connect(async, l);

        for (var i = 0; i < 3; i++) {
          l
            ..didChangeAppLifecycleState(AppLifecycleState.inactive)
            ..didChangeAppLifecycleState(AppLifecycleState.resumed);
          async.elapse(_window);
        }

        expect(channel.connects, 1);
        expect(channel.disconnects, 0);
        expect(catchUps, 1);
        unawaited(l.dispose());
      });
    });

    test('a sign-in while connected opens a fresh connection; a sign-out '
        'closes it and forgets the wakes that have not run', () {
      fakeAsync((async) {
        final auth = StreamController<bool>.broadcast();
        final l = listener(authStateChanges: auth.stream);
        unawaited(l.start());
        auth.add(true);
        async.flushMicrotasks();
        channel.accept();
        async.elapse(_window);
        expect(channel.connects, 1);

        auth.add(true);
        async.flushMicrotasks();
        expect(channel.disconnects, 1);
        expect(channel.connects, 2);

        channel
          ..accept()
          ..wake('todos');
        async.flushMicrotasks();
        auth.add(false);
        async.elapse(const Duration(seconds: 5));

        expect(channel.open, isFalse);
        expect(catchUps, 1, reason: 'the second catch-up had not started');
        expect(woken, isEmpty);
        unawaited(l.dispose());
        unawaited(auth.close());
      });
    });

    test('start() twice subscribes once; dispose() closes the channel', () {
      fakeAsync((async) {
        final l = listener();
        unawaited(l.start());
        unawaited(l.start());
        async.flushMicrotasks();
        channel
          ..accept()
          ..wake('todos');
        async.elapse(_window);
        expect(channel.connects, 1);
        expect(catchUps, 1);

        unawaited(l.dispose());
        async.flushMicrotasks();
        expect(channel.open, isFalse);
        expect(l.status.value, WakeLinkStatus.off);
      });
    });

    test(
      'stop() disconnects the channel before notifying status off, so '
      'restarting inside a status listener keeps the new connection open',
      () {
        fakeAsync((async) {
          final activeListener = listener();
          var channelWasOpenOnOff = true;
          var restarted = false;
          activeListener.status.addListener(() {
            if (activeListener.status.value.state == WakeLinkState.off &&
                !restarted) {
              channelWasOpenOnOff = channel.open;
              restarted = true;
              unawaited(activeListener.start());
            }
          });
          connect(async, activeListener);
          expect(channel.open, isTrue);

          unawaited(activeListener.stop());
          async.flushMicrotasks();

          expect(channelWasOpenOnOff, isFalse);
          expect(channel.disconnects, 1);
          expect(channel.connects, 2);
          expect(channel.open, isTrue);
          expect(activeListener.status.value.state, WakeLinkState.connecting);
          unawaited(activeListener.dispose());
        });
      },
    );

    test('dispose() inside a status listener on connect leaves no pending '
        'timers and runs no catch-up', () {
      fakeAsync((async) {
        final activeListener = listener();
        activeListener.status.addListener(() {
          if (activeListener.status.value.state == WakeLinkState.connected) {
            unawaited(activeListener.dispose());
          }
        });
        unawaited(activeListener.start());
        async.flushMicrotasks();

        channel.accept();
        async.flushMicrotasks();
        final pendingAfterDispose = async.pendingTimers.length;
        async.elapse(const Duration(seconds: 1));

        expect(pendingAfterDispose, 0);
        expect(catchUps, 0);
        expect(activeListener.status.value, WakeLinkStatus.off);
      });
    });

    test('clean initial connect leaves no pending timers once initial '
        'catch-up completes', () {
      fakeAsync((async) {
        final activeListener = listener();
        connect(async, activeListener);

        expect(catchUps, 1);
        expect(async.pendingTimers, isEmpty);
        unawaited(activeListener.dispose());
      });
    });
  });

  group('wakes', () {
    test('a burst becomes one onWake per kind', () {
      fakeAsync((async) {
        final l = listener();
        connect(async, l);

        for (var i = 0; i < 5; i++) {
          channel.wake('todos');
        }
        channel.wake('notes');
        async.elapse(_window);

        expect(woken, ['todos', 'notes']);
        unawaited(l.dispose());
      });
    });

    test('wakes during a run of their kind cause exactly one more run, '
        'after it', () {
      fakeAsync((async) {
        final gate = Completer<void>();
        var running = 0;
        var mostAtOnce = 0;
        final l = listener(
          onWake: (event) async {
            running++;
            mostAtOnce = running > mostAtOnce ? running : mostAtOnce;
            woken.add(event.kind);
            if (woken.length == 1) await gate.future;
            running--;
          },
        );
        connect(async, l);

        channel.wake('todos');
        async.elapse(_window);
        expect(woken, ['todos']);

        for (var i = 0; i < 3; i++) {
          channel.wake('todos');
        }
        async.elapse(const Duration(seconds: 2));
        expect(woken, ['todos'], reason: 'not while the first run is going');

        gate.complete();
        async.elapse(_window);
        expect(woken, ['todos', 'todos']);
        expect(mostAtOnce, 1);
        unawaited(l.dispose());
      });
    });

    test('a wake that arrives before the catch-up starts is part of it', () {
      fakeAsync((async) {
        final l = listener();
        unawaited(l.start());
        async.flushMicrotasks();
        channel
          ..accept()
          ..wake('todos');
        async.elapse(_window);

        expect(catchUps, 1);
        expect(woken, isEmpty);
        unawaited(l.dispose());
      });
    });

    test('by default a wake pushes and pulls its kind, and a connect syncs '
        'everything — both named as wakes', () {
      fakeAsync((async) {
        final l = listener(engineDefaults: true);
        connect(async, l);
        verify(() => engine.sync(trigger: SyncTrigger.wake)).called(1);

        channel.wake('todos');
        async.elapse(_window);

        final call = verify(
          () => engine.sync(
            pushKinds: captureAny(named: 'pushKinds'),
            pullKinds: captureAny(named: 'pullKinds'),
            trigger: SyncTrigger.wake,
          ),
        )..called(1);
        expect(call.captured, [
          {'todos'},
          {'todos'},
        ]);
        unawaited(l.dispose());
      });
    });

    test('by default a wake of a kind the engine does not sync pulls '
        'nothing and is no error', () {
      fakeAsync((async) {
        final l = listener(engineDefaults: true);
        connect(async, l);
        clearInteractions(engine);

        // Another engine's kind on the same database, say: the engine syncs
        // its own kinds only, and naming another is an ArgumentError.
        channel.wake('readings');
        async.elapse(_window);

        verifyNever(
          () => engine.sync(
            pushKinds: any(named: 'pushKinds'),
            pullKinds: any(named: 'pullKinds'),
            trigger: any(named: 'trigger'),
          ),
        );
        expect(errors, isEmpty);
        unawaited(l.dispose());
      });
    });

    test('wake() from elsewhere is collected with the channel\'s wakes', () {
      fakeAsync((async) {
        final l = listener();
        connect(async, l);

        l.wake('notes');
        channel.wake('notes');
        async.elapse(_window);

        expect(woken, ['notes']);
        unawaited(l.dispose());
      });
    });

    test('a failing onWake is reported, and the next wake still runs', () {
      fakeAsync((async) {
        final l = listener(
          onWake: (event) async {
            woken.add(event.kind);
            if (woken.length == 1) throw StateError('pull failed');
          },
        );
        connect(async, l);

        channel.wake('todos');
        async.elapse(_window);
        channel.wake('todos');
        async.elapse(_window);

        expect(woken, ['todos', 'todos']);
        expect(errors, [isA<StateError>()]);
        unawaited(l.dispose());
      });
    });
  });

  group('reconnecting', () {
    test('a kick is retried by the listener after reconnectionDelay, and '
        'the new connection catches up', () {
      fakeAsync((async) {
        final l = listener();
        connect(async, l);

        channel.drop('io server disconnect');
        async.flushMicrotasks();
        expect(
          l.status.value,
          const WakeLinkStatus(
            WakeLinkState.reconnecting,
            reason: 'io server disconnect',
            retryIn: Duration(seconds: 1),
          ),
        );

        async.elapse(const Duration(milliseconds: 999));
        expect(channel.connects, 1);
        async.elapse(const Duration(milliseconds: 1));
        expect(channel.connects, 2);

        channel.accept();
        async.elapse(_window);
        expect(catchUps, 2);
        expect(l.status.value.state, WakeLinkState.connected);
        unawaited(l.dispose());
      });
    });

    test('a refusal is reported as unauthorized and to onError, and retried '
        'with doubling delays up to reconnectionDelayMax', () {
      fakeAsync((async) {
        final l = listener();
        unawaited(l.start());
        async.flushMicrotasks();

        final delays = <Duration?>[];
        for (var i = 0; i < 5; i++) {
          channel.drop('not authorized', refused: true);
          async.flushMicrotasks();
          delays.add(l.status.value.retryIn);
          expect(l.status.value.state, WakeLinkState.unauthorized);
          expect(l.status.value.reason, 'not authorized');
          async.elapse(l.status.value.retryIn!);
          expect(channel.connects, i + 2);
        }

        expect(delays, const [
          Duration(seconds: 1),
          Duration(seconds: 2),
          Duration(seconds: 4),
          Duration(seconds: 8),
          Duration(seconds: 8),
        ]);
        expect(errors, hasLength(5));
        expect(errors.first, isA<WakeRefusedException>());
        unawaited(l.dispose());
      });
    });

    // WK-1 (QA F4): a refused handshake (4401 — an expired sign-in) is no
    // network blip. Retried with the same stale token it was refused for
    // 11 minutes, every 15–30 s, and nothing renewed the token.
    group('a refusal with onRefused', () {
      test('asks onRefused, and connects again as soon as it returns — with '
          'what the auth provider hands out then', () {
        fakeAsync((async) {
          final renewals = <String>[];
          final l = listener(
            onRefused: (reason) async {
              renewals.add(reason);
              await Future<void>.delayed(const Duration(milliseconds: 100));
            },
          );
          connect(async, l);

          channel.drop('4401 Sign in first', refused: true);
          async.flushMicrotasks();
          expect(renewals, ['4401 Sign in first']);
          expect(
            l.status.value,
            const WakeLinkStatus(
              WakeLinkState.unauthorized,
              reason: '4401 Sign in first',
            ),
          );
          expect(errors.single, isA<WakeRefusedException>());

          async.elapse(const Duration(milliseconds: 99));
          expect(channel.connects, 1, reason: 'not before the renewal');
          async.elapse(const Duration(milliseconds: 1));
          expect(channel.connects, 2, reason: 'at once after it');

          channel.accept();
          async.elapse(_window);
          expect(l.status.value.state, WakeLinkState.connected);
          expect(catchUps, 2);
          unawaited(l.dispose());
        });
      });

      test('a refusal right after a renewal waits for the backoff before it '
          'renews again: a server that keeps refusing is not hammered', () {
        fakeAsync((async) {
          var renewals = 0;
          final l = listener(onRefused: (_) async => renewals++);
          unawaited(l.start());
          async.flushMicrotasks();

          channel.drop('4401', refused: true);
          async.flushMicrotasks();
          expect(renewals, 1);
          expect(channel.connects, 2);

          channel.drop('4401', refused: true);
          async.flushMicrotasks();
          expect(renewals, 1);
          expect(l.status.value.retryIn, const Duration(seconds: 1));
          async.elapse(const Duration(seconds: 1));
          expect(renewals, 2);
          expect(channel.connects, 3);

          // A connection that holds starts the count again.
          channel.accept();
          async.elapse(const Duration(seconds: 8));
          channel.drop('4401', refused: true);
          async.flushMicrotasks();
          expect(renewals, 3, reason: 'the first refusal since one held');
          unawaited(l.dispose());
        });
      });

      test('a feed that accepts the handshake and then refuses (a 4401 '
          'close) is renewed once at once, then after the backoff', () {
        fakeAsync((async) {
          var renewals = 0;
          final l = listener(onRefused: (_) async => renewals++);
          unawaited(l.start());
          async.flushMicrotasks();

          for (var i = 0; i < 3; i++) {
            channel.accept();
            async.flushMicrotasks();
            channel.drop('4401', refused: true);
            async.flushMicrotasks();
          }
          expect(renewals, 1, reason: 'not once per accepted handshake');
          expect(l.status.value.retryIn, const Duration(seconds: 1));
          unawaited(l.dispose());
        });
      });

      test('a renewal that fails is reported, and the listener connects '
          'again all the same', () {
        fakeAsync((async) {
          final l = listener(
            onRefused: (_) async => throw StateError('sign-in refused'),
          );
          unawaited(l.start());
          async.flushMicrotasks();

          channel.drop('4401', refused: true);
          async.flushMicrotasks();

          expect(errors.whereType<StateError>(), hasLength(1));
          expect(channel.connects, 2);
          unawaited(l.dispose());
        });
      });

      test('a renewal that ends after a sign-out connects nothing', () {
        fakeAsync((async) {
          final auth = StreamController<bool>.broadcast(sync: true);
          final gate = Completer<void>();
          final l = listener(
            authStateChanges: auth.stream,
            onRefused: (_) => gate.future,
          );
          unawaited(l.start());
          auth.add(true);
          async.flushMicrotasks();
          channel.drop('4401', refused: true);
          async.flushMicrotasks();
          final connects = channel.connects;

          auth.add(false);
          async.flushMicrotasks();
          gate.complete();
          async.flushMicrotasks();

          expect(channel.connects, connects);
          expect(l.status.value, WakeLinkStatus.off);
          unawaited(l.dispose());
          unawaited(auth.close());
        });
      });
    });

    group('retryNow', () {
      test('connects at once instead of waiting for the retry that is due', () {
        fakeAsync((async) {
          final l = listener();
          unawaited(l.start());
          async.flushMicrotasks();
          channel.drop('4401', refused: true);
          async.flushMicrotasks();
          expect(l.status.value.retryIn, const Duration(seconds: 1));

          l.retryNow();
          async.flushMicrotasks();

          expect(channel.connects, 2);
          async.elapse(const Duration(seconds: 2));
          expect(channel.connects, 2, reason: 'the retry that was due is off');
          unawaited(l.dispose());
        });
      });

      test('does nothing while connected, or while not wanted', () {
        fakeAsync((async) {
          final l = listener()..retryNow();
          async.flushMicrotasks();
          expect(channel.connects, 0, reason: 'not started');

          connect(async, l);
          l.retryNow();
          async.flushMicrotasks();
          expect(channel.connects, 1, reason: 'connected');

          l.didChangeAppLifecycleState(AppLifecycleState.paused);
          async.flushMicrotasks();
          l.retryNow();
          async.flushMicrotasks();
          expect(channel.connects, 1, reason: 'in the background');
          unawaited(l.dispose());
        });
      });
    });

    test('only a connection that holds for reconnectionDelayMax earns the '
        'short delay back', () {
      fakeAsync((async) {
        final l = listener();
        unawaited(l.start());
        async.flushMicrotasks();
        channel.drop('closed');
        async.elapse(const Duration(seconds: 1));
        channel.drop('closed');
        async.elapse(const Duration(seconds: 2));

        // Up for a second, then kicked: the delays keep growing.
        channel.accept();
        async.elapse(const Duration(seconds: 1));
        channel.drop('io server disconnect');
        async.flushMicrotasks();
        expect(l.status.value.retryIn, const Duration(seconds: 4));

        // Up for longer than reconnectionDelayMax: back to the start.
        async.elapse(const Duration(seconds: 4));
        channel.accept();
        async.elapse(const Duration(seconds: 9));
        channel.drop('io server disconnect');
        async.flushMicrotasks();
        expect(l.status.value.retryIn, const Duration(seconds: 1));
        unawaited(l.dispose());
      });
    });

    test('a drop the channel retries by itself is left to it: the listener '
        'arms no timer of its own', () {
      fakeAsync((async) {
        final l = listener();
        connect(async, l);

        channel.drop('transport close', retrying: true);
        async.flushMicrotasks();
        expect(
          l.status.value,
          const WakeLinkStatus(
            WakeLinkState.reconnecting,
            reason: 'transport close',
          ),
        );
        async.elapse(const Duration(minutes: 10));
        expect(channel.connects, 1);

        channel.accept();
        async.elapse(_window);
        expect(catchUps, 2);
        unawaited(l.dispose());
      });
    });

    test('hiding the app drops a pending retry; showing it connects at '
        'once', () {
      fakeAsync((async) {
        final l = listener();
        connect(async, l);
        channel.drop('io server disconnect');
        async.flushMicrotasks();

        l.didChangeAppLifecycleState(AppLifecycleState.hidden);
        async.elapse(const Duration(minutes: 1));
        expect(channel.connects, 1);
        expect(l.status.value, WakeLinkStatus.off);

        l.didChangeAppLifecycleState(AppLifecycleState.resumed);
        async.flushMicrotasks();
        expect(channel.connects, 2);
        unawaited(l.dispose());
      });
    });

    test('a flapping connection catches up once', () {
      fakeAsync((async) {
        final l = listener();
        unawaited(l.start());
        async.flushMicrotasks();
        for (var i = 0; i < 3; i++) {
          channel
            ..accept()
            ..drop('transport close', retrying: true);
          async.elapse(const Duration(milliseconds: 50));
        }
        channel.accept();
        async.elapse(_window);

        expect(catchUps, 1);
        unawaited(l.dispose());
      });
    });

    test('dispose() inside onError on refusal leaves no pending timers and '
        'status off', () {
      fakeAsync((async) {
        late final SocketWakeListener<SyncDatabaseMixin> activeListener;
        activeListener = SocketWakeListener<SyncDatabaseMixin>.channel(
          channel: channel,
          onWake: (_) async {},
          catchUp: () async {},
          reconnectionDelay: const Duration(seconds: 2),
          reconnectionDelayMax: const Duration(seconds: 20),
          randomizationFactor: 0,
          onError: (error, _, [_]) {
            if (error is WakeRefusedException) {
              unawaited(activeListener.dispose());
            }
          },
        );
        unawaited(activeListener.start());
        async.flushMicrotasks();

        channel.drop('4401 expired', refused: true);
        async.flushMicrotasks();

        expect(async.pendingTimers, isEmpty);
        expect(activeListener.status.value, WakeLinkStatus.off);
      });
    });

    test('a channel whose connect() throws synchronously reports the error '
        'and retries with backoff', () {
      fakeAsync((async) {
        final failingChannel = _SyncThrowConnectChannel();
        final reported = <Object>[];
        final activeListener = SocketWakeListener<SyncDatabaseMixin>.channel(
          channel: failingChannel,
          onWake: (_) async {},
          catchUp: () async {},
          reconnectionDelay: const Duration(seconds: 1),
          reconnectionDelayMax: const Duration(seconds: 8),
          randomizationFactor: 0,
          onError: (error, _, [_]) => reported.add(error),
        );

        expect(() => unawaited(activeListener.start()), returnsNormally);
        async.flushMicrotasks();

        expect(reported, [isA<StateError>()]);
        expect(activeListener.status.value.state, WakeLinkState.reconnecting);
        expect(failingChannel.attempts, 1);

        async.elapse(const Duration(seconds: 1));
        expect(failingChannel.attempts, 2);

        unawaited(activeListener.dispose());
        async.flushMicrotasks();
        unawaited(failingChannel.close());
      });
    });
  });

  group('a disposed engine', () {
    test('opens nothing and stops the listener', () {
      fakeAsync((async) {
        when(() => engine.isDisposed).thenReturn(true);
        final l = listener();
        unawaited(l.start());
        l
          ..didChangeAppLifecycleState(AppLifecycleState.hidden)
          ..didChangeAppLifecycleState(AppLifecycleState.resumed);
        async.elapse(const Duration(minutes: 1));

        expect(channel.connects, 0);
        expect(l.status.value, WakeLinkStatus.off);
        verifyNever(() => engine.sync(trigger: any(named: 'trigger')));
        unawaited(l.dispose());
      });
    });

    test('found at a wake stops the listener without syncing', () {
      fakeAsync((async) {
        final l = listener(engineDefaults: true);
        connect(async, l);
        clearInteractions(engine);
        when(() => engine.isDisposed).thenReturn(true);

        channel.wake('todos');
        async.elapse(_window);

        expect(channel.open, isFalse);
        expect(l.status.value, WakeLinkStatus.off);
        verifyNever(
          () => engine.sync(
            pushKinds: any(named: 'pushKinds'),
            pullKinds: any(named: 'pullKinds'),
            trigger: any(named: 'trigger'),
          ),
        );
        unawaited(l.dispose());
      });
    });

    test('wakes for outbox-only kinds or push-only engines are skipped '
        'without calling engine.sync or throwing', () {
      fakeAsync((async) {
        when(() => engine.kinds).thenReturn(const {'todos', 'telemetry'});
        when(() => engine.pullableKinds).thenReturn(const {'todos'});

        final l = listener(engineDefaults: true);
        connect(async, l);
        clearInteractions(engine);

        channel
          ..wake('telemetry')
          ..wake('todos');
        async.elapse(_window);

        expect(errors, isEmpty);
        verifyNever(
          () => engine.sync(
            pushKinds: const {'telemetry'},
            pullKinds: const {'telemetry'},
            trigger: any(named: 'trigger'),
          ),
        );
        verify(
          () => engine.sync(
            pushKinds: const {'todos'},
            pullKinds: const {'todos'},
            trigger: SyncTrigger.wake,
          ),
        ).called(1);

        // Push-only engine (`pullEnabled: false` -> `pullableKinds` empty).
        clearInteractions(engine);
        when(() => engine.pullableKinds).thenReturn(const {});
        channel.wake('todos');
        async.elapse(_window);

        expect(errors, isEmpty);
        verifyNever(
          () => engine.sync(
            pushKinds: any(named: 'pushKinds'),
            pullKinds: any(named: 'pullKinds'),
            trigger: any(named: 'trigger'),
          ),
        );
        unawaited(l.dispose());
      });
    });
  });

  // QA round 3, item 7: the example backend's `changed` frame names the
  // device that wrote the change; an app skips its own writes by it.
  group('onWake WakeEvent payload', () {
    SocketWakeListener<SyncDatabaseMixin> eventListener(
      List<WakeEvent> events,
    ) => SocketWakeListener<SyncDatabaseMixin>.channel(
      channel: channel,
      engine: engine,
      onWake: (event) async => events.add(event),
      catchUp: () async => catchUps++,
      reconnectionDelay: const Duration(seconds: 1),
      reconnectionDelayMax: const Duration(seconds: 8),
      randomizationFactor: 0,
      onError: (error, _, [_]) => errors.add(error),
    );

    test('gets what woke the kind: every wake of the burst, with the record '
        'and the device each names', () {
      fakeAsync((async) {
        final events = <WakeEvent>[];
        final l = eventListener(events);
        connect(async, l);

        channel
          ..wake('todos', id: 't1', device: 'B')
          ..wake('todos', id: 't2', device: 'B')
          ..wake('notes', id: 'n1', device: 'A');
        async.elapse(_window);

        expect(events, hasLength(2));
        final todos = events.singleWhere((e) => e.kind == 'todos');
        expect([for (final m in todos.messages) m.id], ['t1', 't2']);
        expect(todos.device, 'B');
        expect(todos.id, isNull, reason: 'two records');
        expect(todos.onlyFrom('B'), isTrue);
        final notes = events.singleWhere((e) => e.kind == 'notes');
        expect((notes.id, notes.device), ('n1', 'A'));
        expect(notes.onlyFrom('B'), isFalse);
        verifyNever(
          () => engine.sync(
            pushKinds: any(named: 'pushKinds'),
            pullKinds: any(named: 'pullKinds'),
            trigger: any(named: 'trigger'),
          ),
        );
        unawaited(l.dispose());
      });
    });

    test('a wake the catch-up took in is not handed to a later run', () {
      fakeAsync((async) {
        final events = <WakeEvent>[];
        final l = eventListener(events);
        unawaited(l.start());
        async.flushMicrotasks();
        channel
          ..accept()
          // Before the catch-up starts: part of it.
          ..wake('todos', id: 't1', device: 'B');
        async.elapse(_window);
        expect(catchUps, 1);
        expect(events, isEmpty);

        channel.wake('todos', id: 't2', device: 'C');
        async.elapse(_window);

        expect(events.single.messages.map((m) => m.id), ['t2']);
        unawaited(l.dispose());
      });
    });

    test('a wake from elsewhere — wake(kind) — carries no message', () {
      fakeAsync((async) {
        final events = <WakeEvent>[];
        final l = eventListener(events);
        connect(async, l);

        l.wake('notes');
        async.elapse(_window);

        expect(events.single.kind, 'notes');
        expect(events.single.messages, isEmpty);
        expect(events.single.device, isNull);
        expect(events.single.onlyFrom('B'), isFalse);
        unawaited(l.dispose());
      });
    });

    test('external wake(kind) coalesced with a self-device wake makes '
        'onlyFrom(self) false in either order', () {
      fakeAsync((async) {
        final events = <WakeEvent>[];
        final activeListener = eventListener(events);
        connect(async, activeListener);

        channel.wake('todos', id: 't1', device: 'device-A');
        activeListener.wake('todos');
        async.elapse(_window);

        activeListener.wake('notes');
        channel.wake('notes', id: 'n1', device: 'device-A');
        async.elapse(_window);

        expect(events, hasLength(2));
        expect(events[0].onlyFrom('device-A'), isFalse);
        expect(events[1].onlyFrom('device-A'), isFalse);
        unawaited(activeListener.dispose());
      });
    });

    test('WakeEvent equality compares kind and ordered messages', () {
      const first = WakeEvent('todos', [
        WakeMessage('todos', id: '1', device: 'A'),
      ]);
      const same = WakeEvent('todos', [
        WakeMessage('todos', id: '1', device: 'A'),
      ]);
      const different = WakeEvent('todos', [
        WakeMessage('todos', id: '2', device: 'A'),
      ]);
      expect(first, equals(same));
      expect(first.hashCode, equals(same.hashCode));
      expect(first, isNot(equals(different)));
    });
  });

  test('without an engine, onWake and catchUp are both required', () {
    expect(
      () => SocketWakeListener<SyncDatabaseMixin>.channel(
        channel: channel,
        onWake: (_) async {},
      ),
      throwsArgumentError,
    );
  });
}
