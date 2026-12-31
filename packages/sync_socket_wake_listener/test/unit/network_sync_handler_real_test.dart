// Tests the real NetworkSyncHandler against an injected Connectivity mock.
@TestOn('vm')
library;

import 'dart:async';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:offline_first_sync_drift/offline_first_sync_drift.dart'
    show SyncDatabaseMixin, SyncEngine, SyncStats, SyncTrigger;
import 'package:sync_socket_wake_listener/src/network_sync_handler.dart';

class _MockConnectivity extends Mock implements Connectivity {}

class _MockEngine extends Mock implements SyncEngine<SyncDatabaseMixin> {}

void main() {
  setUpAll(() => registerFallbackValue(SyncTrigger.manual));

  late StreamController<List<ConnectivityResult>> controller;
  late _MockConnectivity connectivity;
  late _MockEngine engine;

  setUp(() {
    controller = StreamController<List<ConnectivityResult>>.broadcast();
    connectivity = _MockConnectivity();
    engine = _MockEngine();
    when(() => engine.isDisposed).thenReturn(false);
    when(() => connectivity.onConnectivityChanged)
        .thenAnswer((_) => controller.stream);
    // Online when asked at start, unless a test says otherwise.
    when(() => connectivity.checkConnectivity())
        .thenAnswer((_) async => const [ConnectivityResult.wifi]);
  });

  tearDown(() async {
    await controller.close();
  });

  Future<void> emit(List<ConnectivityResult> results) async {
    controller.add(results);
    // Allow the listener to drain the event.
    await Future<void>.delayed(Duration.zero);
  }

  NetworkSyncHandler<SyncDatabaseMixin> makeHandler({
    Future<void> Function()? onReconnect,
    void Function(Object error)? onError,
  }) => NetworkSyncHandler<SyncDatabaseMixin>(
    engine: engine,
    connectivity: connectivity,
    onReconnect: onReconnect,
    onError: onError == null ? null : (error, _, [_]) => onError(error),
  );

  test('does not call onReconnect on initial online event', () async {
    var calls = 0;
    final handler = makeHandler(onReconnect: () async => calls++)..start();

    await emit(const [ConnectivityResult.wifi]);

    expect(calls, equals(0));
    handler.dispose();
  });

  test('calls onReconnect once after offline → online transition', () async {
    var calls = 0;
    final handler = makeHandler(onReconnect: () async => calls++)..start();

    await emit(const [ConnectivityResult.none]);
    await emit(const [ConnectivityResult.wifi]);

    expect(calls, equals(1));
    handler.dispose();
  });

  test(
    'subsequent online events without an offline drop do not re-trigger',
    () async {
      var calls = 0;
      final handler = makeHandler(onReconnect: () async => calls++)..start();

      await emit(const [ConnectivityResult.none]);
      await emit(const [ConnectivityResult.wifi]);
      await emit(const [ConnectivityResult.mobile]);

      expect(calls, equals(1));
      handler.dispose();
    },
  );

  test('handles multiple offline/online cycles', () async {
    var calls = 0;
    final handler = makeHandler(onReconnect: () async => calls++)..start();

    for (var i = 0; i < 3; i++) {
      await emit(const [ConnectivityResult.none]);
      await emit(const [ConnectivityResult.wifi]);
    }

    expect(calls, equals(3));
    handler.dispose();
  });

  test(
    'multiple online types in a single event are still treated as online',
    () async {
      var calls = 0;
      final handler = makeHandler(onReconnect: () async => calls++)..start();

      await emit(const [ConnectivityResult.none]);
      await emit(const [ConnectivityResult.wifi, ConnectivityResult.vpn]);

      expect(calls, equals(1));
      handler.dispose();
    },
  );

  test('events delivered after dispose() are ignored', () async {
    var calls = 0;
    final handler = makeHandler(onReconnect: () async => calls++)..start();

    await emit(const [ConnectivityResult.none]);
    handler.dispose();
    await emit(const [ConnectivityResult.wifi]);

    expect(calls, equals(0));
  });

  test('dispose() is safe to call before start()', () {
    final handler = makeHandler();
    expect(handler.dispose, returnsNormally);
  });

  test(
    'a none-only emission does not flip wasOffline back to online',
    () async {
      var calls = 0;
      final handler = makeHandler(onReconnect: () async => calls++)..start();

      await emit(const [ConnectivityResult.none]);
      await emit(const [ConnectivityResult.none]);
      await emit(const [ConnectivityResult.none]);

      expect(calls, equals(0));
      handler.dispose();
    },
  );

  test('falls back to engine.sync() when no onReconnect is provided', () async {
    when(() => engine.sync(trigger: any(named: 'trigger')))
        .thenAnswer((_) async => const SyncStats());

    final handler = makeHandler()..start();

    await emit(const [ConnectivityResult.none]);
    await emit(const [ConnectivityResult.wifi]);

    verify(() => engine.sync(trigger: SyncTrigger.auto)).called(1);
    handler.dispose();
  });

  test('starting offline, the first connection syncs although the stream '
      'never said the device was offline', () async {
    when(() => connectivity.checkConnectivity())
        .thenAnswer((_) async => const [ConnectivityResult.none]);
    var calls = 0;
    final handler = makeHandler(onReconnect: () async => calls++);
    await handler.start();

    await emit(const [ConnectivityResult.wifi]);

    expect(calls, equals(1));
    handler.dispose();
  });

  test('a change the stream reports before the initial check answers is '
      'newer than that answer', () async {
    final answer = Completer<List<ConnectivityResult>>();
    when(() => connectivity.checkConnectivity())
        .thenAnswer((_) => answer.future);
    var calls = 0;
    final handler = makeHandler(onReconnect: () async => calls++);
    final started = handler.start();

    await emit(const [ConnectivityResult.wifi]);
    answer.complete(const [ConnectivityResult.none]);
    await started;
    await emit(const [ConnectivityResult.wifi]);

    expect(calls, equals(0));
    handler.dispose();
  });

  test(
    'start() twice listens once: after dispose() nothing is heard',
    () async {
      var calls = 0;
      makeHandler(onReconnect: () async => calls++)
        ..start()
        ..start()
        ..dispose();

      await emit(const [ConnectivityResult.none]);
      await emit(const [ConnectivityResult.wifi]);

      expect(calls, equals(0));
    },
  );

  test('a sync that fails is reported to onError, not thrown', () async {
    when(() => engine.sync(trigger: any(named: 'trigger')))
        .thenAnswer((_) async => throw StateError('x'));
    final errors = <Object>[];
    final handler = makeHandler(onError: errors.add)..start();

    await emit(const [ConnectivityResult.none]);
    await emit(const [ConnectivityResult.wifi]);

    expect(errors, [isA<StateError>()]);
    handler.dispose();
  });

  test(
    'a connectivity stream error is reported to onError, not uncaught',
    () async {
      final reported = <Object>[];
      final uncaught = <Object>[];

      await runZonedGuarded(() async {
        final handler = makeHandler(onError: reported.add);
        addTearDown(handler.dispose);

        await handler.start();
        controller.addError(StateError('connectivity channel error'));
        await pumpEventQueue();
      }, (error, _) => uncaught.add(error));

      expect(uncaught, isEmpty);
      expect(reported, [isA<StateError>()]);
    },
  );

  test(
    'detaches without syncing when the engine has already been disposed',
    () async {
      when(() => engine.isDisposed).thenReturn(true);
      final handler = makeHandler();
      addTearDown(handler.dispose);
      await handler.start();

      await emit(const [ConnectivityResult.none]);
      await emit(const [ConnectivityResult.wifi]);
      await emit(const [ConnectivityResult.none]);
      await emit(const [ConnectivityResult.wifi]);

      verifyNever(() => engine.sync(trigger: any(named: 'trigger')));
      expect(controller.hasListener, isFalse);
    },
  );
}
