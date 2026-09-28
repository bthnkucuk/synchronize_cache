// Tests the real AppLifecycleSyncHandler against the Flutter
// WidgetsBinding, with a mocked SyncEngine — full engine wiring is exercised
// by the integration tests in offline_first_sync_drift.
@TestOn('vm')
library;

import 'dart:async';

import 'package:drift/drift.dart' show GeneratedDatabase;
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:offline_first_sync_drift/offline_first_sync_drift.dart'
    show SyncEngine, SyncStats, SyncTrigger;
import 'package:sync_socket_wake_listener/src/app_lifecycle_sync_handler.dart';

class _MockEngine extends Mock implements SyncEngine<GeneratedDatabase> {}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() {
    registerFallbackValue(Duration.zero);
    registerFallbackValue(SyncTrigger.manual);
  });

  late _MockEngine engine;

  setUp(() {
    engine = _MockEngine();
    when(() => engine.isDisposed).thenReturn(false);
    when(() => engine.sync(trigger: any(named: 'trigger')))
        .thenAnswer((_) async => const SyncStats());
    when(() => engine.startAuto(interval: any(named: 'interval')))
        .thenAnswer((_) {});
    when(() => engine.stopAuto()).thenAnswer((_) {});
  });

  AppLifecycleSyncHandler<GeneratedDatabase> makeHandler({
    void Function()? onResume,
    void Function()? onPause,
    Duration? autoSyncInterval,
    void Function(Object error)? onError,
  }) => AppLifecycleSyncHandler<GeneratedDatabase>(
    engine: engine,
    autoSyncInterval: autoSyncInterval,
    onResume: onResume,
    onPause: onPause,
    onError: onError == null ? null : (error, _, [_]) => onError(error),
  );

  void deliver(AppLifecycleState state, AppLifecycleSyncHandler<dynamic> h) {
    h.didChangeAppLifecycleState(state);
  }

  /// Hidden, and back on screen — the way a phone reports it.
  void roundTrip(AppLifecycleSyncHandler<dynamic> h) {
    for (final state in [
      AppLifecycleState.inactive,
      AppLifecycleState.hidden,
      AppLifecycleState.paused,
      AppLifecycleState.hidden,
      AppLifecycleState.inactive,
      AppLifecycleState.resumed,
    ]) {
      deliver(state, h);
    }
  }

  group('lifecycle dispatch (custom callbacks)', () {
    test('hidden → onPause once; back on screen → onResume once; inactive '
        'stays on screen', () {
      var resumed = 0;
      var paused = 0;
      final h = makeHandler(onResume: () => resumed++, onPause: () => paused++)
        ..start();

      // A Control Center glance: inactive and back. Still on screen.
      deliver(AppLifecycleState.inactive, h);
      deliver(AppLifecycleState.resumed, h);
      expect((resumed, paused), (0, 0));

      deliver(AppLifecycleState.hidden, h);
      deliver(AppLifecycleState.paused, h);
      deliver(AppLifecycleState.detached, h);
      expect((resumed, paused), (0, 1));

      deliver(AppLifecycleState.hidden, h);
      deliver(AppLifecycleState.inactive, h);
      deliver(AppLifecycleState.resumed, h);
      expect((resumed, paused), (1, 1));
      h.dispose();
    });

    test('start/dispose can be called multiple times safely', () {
      makeHandler(onResume: () {}, onPause: () {})
        ..start()
        ..start()
        ..dispose()
        ..dispose();
      // No exception means start/dispose tolerated double invocation.
    });

    test('start() twice, then dispose(): nothing is left registered with '
        'the binding', () {
      final h = makeHandler(onResume: () {}, onPause: () {})
        ..start()
        ..start()
        ..dispose();

      // removeObserver says whether it found one to remove.
      expect(WidgetsBinding.instance.removeObserver(h), isFalse);
    });

    test('callback errors propagate (Flutter binding catches them)', () {
      final h = makeHandler(
        onResume: () => throw StateError('boom'),
        onPause: () {},
      )..start();

      deliver(AppLifecycleState.hidden, h);
      expect(() => deliver(AppLifecycleState.resumed, h), throwsStateError);
      h.dispose();
    });
  });

  group('default lifecycle paths (no custom callbacks)', () {
    test('back on screen: catches up, and leaves the app\'s automatic sync '
        'alone', () async {
      final h = makeHandler()..start();
      roundTrip(h);
      await pumpEventQueue();

      verify(() => engine.sync(trigger: SyncTrigger.auto)).called(1);
      verifyNever(() => engine.startAuto(interval: any(named: 'interval')));
      verifyNever(() => engine.stopAuto());
      h.dispose();
    });

    test('with autoSyncInterval: hidden stops the automatic sync, and back '
        'on screen it restarts at that interval after the catch-up', () async {
      final h = makeHandler(autoSyncInterval: const Duration(minutes: 5))
        ..start();

      deliver(AppLifecycleState.hidden, h);
      deliver(AppLifecycleState.paused, h);
      verify(() => engine.stopAuto()).called(1);

      deliver(AppLifecycleState.resumed, h);
      await pumpEventQueue();
      verifyInOrder([
        () => engine.sync(trigger: SyncTrigger.auto),
        () => engine.startAuto(interval: const Duration(minutes: 5)),
      ]);
      h.dispose();
    });

    test('a disposed engine is neither synced nor armed, and the handler '
        'lets go of the binding', () async {
      when(() => engine.isDisposed).thenReturn(true);
      final h = makeHandler(autoSyncInterval: const Duration(minutes: 5))
        ..start();

      roundTrip(h);
      await pumpEventQueue();
      verifyNever(() => engine.sync(trigger: any(named: 'trigger')));
      verifyNever(() => engine.startAuto(interval: any(named: 'interval')));

      clearInteractions(engine);
      WidgetsBinding.instance
        ..handleAppLifecycleStateChanged(AppLifecycleState.hidden)
        ..handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await pumpEventQueue();
      verifyNever(() => engine.stopAuto());
      verifyNever(() => engine.sync(trigger: any(named: 'trigger')));
    });

    test('a failing catch-up is reported to onError, not thrown, and the '
        'timer is still armed', () async {
      when(() => engine.sync(trigger: any(named: 'trigger')))
          .thenAnswer((_) async => throw StateError('x'));
      final errors = <Object>[];
      final h = makeHandler(
        autoSyncInterval: const Duration(minutes: 5),
        onError: errors.add,
      )..start();

      roundTrip(h);
      await pumpEventQueue();

      expect(errors, [isA<StateError>()]);
      verify(() => engine.startAuto(interval: const Duration(minutes: 5)))
          .called(1);
      h.dispose();
    });

    test('a catch-up that ends after the app was hidden again arms no '
        'timer', () async {
      final running = Completer<SyncStats>();
      when(() => engine.sync(trigger: any(named: 'trigger')))
          .thenAnswer((_) => running.future);
      final h = makeHandler(autoSyncInterval: const Duration(minutes: 5))
        ..start();

      roundTrip(h);
      deliver(AppLifecycleState.hidden, h);
      running.complete(const SyncStats());
      await pumpEventQueue();

      verifyNever(() => engine.startAuto(interval: any(named: 'interval')));
      h.dispose();
    });
  });
}
