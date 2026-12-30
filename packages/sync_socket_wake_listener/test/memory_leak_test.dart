@TestOn('vm')
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:fake_async/fake_async.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:leak_tracker/leak_tracker.dart';
import 'package:leak_tracker_flutter_testing/leak_tracker_flutter_testing.dart';
import 'package:offline_first_sync_drift/offline_first_sync_drift.dart'
    show SyncDatabaseMixin, SyncEngine, SyncStats, SyncTrigger;
import 'package:sync_socket_wake_listener/sync_socket_wake_listener.dart';

import 'support/fake_feed_server.dart';
import 'support/fake_socket_io_server.dart';
import 'support/fake_wake_channel.dart';

const _timeout = Duration(seconds: 5);

void _noop() {}

Future<void> _offlineThenOnline(
  StreamController<List<ConnectivityResult>> controller,
) async {
  controller.add(const [ConnectivityResult.none]);
  await pumpEventQueue();
  controller.add(const [ConnectivityResult.wifi]);
  await pumpEventQueue();
}

void _tick(FakeAsync async, [Duration duration = Duration.zero]) => async
  ..flushMicrotasks()
  ..elapse(duration)
  ..flushMicrotasks();

Future<void> _gcAndExpect(List<(WeakReference<Object>, String)> targets) async {
  await forceGC(
    fullGcCycles: defaultNumberOfGcCycles,
    timeout: const Duration(seconds: 10),
  );
  for (final (ref, label) in targets) {
    String? retainingPath;
    if (ref.target != null) {
      try {
        retainingPath = await formattedRetainingPath(ref);
      } on Object {
        // VM service unavailable without `--enable-vmservice`.
      }
    }
    expect(
      ref.target,
      isNull,
      reason: retainingPath ?? '$label was not GC-collected.',
    );
  }
}

void _cycleLifecycle() => WidgetsBinding.instance
  ..handleAppLifecycleStateChanged(AppLifecycleState.inactive)
  ..handleAppLifecycleStateChanged(AppLifecycleState.paused)
  ..handleAppLifecycleStateChanged(AppLifecycleState.resumed);

final class _FakeEngine extends Fake implements SyncEngine<SyncDatabaseMixin> {
  @override
  bool isDisposed = false;

  @override
  Set<String> get kinds => const {'todos', 'notes'};

  @override
  Set<String> get pullableKinds => kinds;

  int startAutoCalls = 0;
  Future<SyncStats> Function()? onSync;

  @override
  Future<SyncStats> sync({
    @Deprecated('legacy') Set<String>? kinds,
    Set<String>? pushKinds,
    Set<String>? pullKinds,
    SyncTrigger trigger = SyncTrigger.manual,
  }) => onSync?.call() ?? Future.value(const SyncStats());

  @override
  void startAuto({Duration interval = const Duration(minutes: 5)}) =>
      startAutoCalls++;

  @override
  void stopAuto() {}
}

final class _FakeConnectivity implements Connectivity {
  _FakeConnectivity(this._stream);

  final Stream<List<ConnectivityResult>> _stream;
  Future<List<ConnectivityResult>> Function()? onCheck;

  @override
  Stream<List<ConnectivityResult>> get onConnectivityChanged => _stream;

  @override
  Future<List<ConnectivityResult>> checkConnectivity() =>
      onCheck?.call() ?? Future.value(const [ConnectivityResult.wifi]);
}

WakeMessage? _parseFeed(Object? message) {
  final frame = jsonDecode(message! as String) as Map<String, Object?>;
  return frame['type'] == 'changed' && frame['kind'] is String
      ? WakeMessage(frame['kind']! as String, id: frame['id'] as String?)
      : null;
}

SocketWakeListener<SyncDatabaseMixin> _createListener(
  WakeChannel channel, {
  _FakeEngine? engine,
  Stream<bool>? authStateChanges,
  Duration debounce = Duration.zero,
  Duration retryDelay = const Duration(milliseconds: 20),
  Future<void> Function(WakeEvent)? onWakeEvent,
  Future<void> Function()? catchUp,
  Future<void> Function(String)? onRefused,
}) => SocketWakeListener<SyncDatabaseMixin>.channel(
  channel: channel,
  engine: engine ?? _FakeEngine(),
  authStateChanges: authStateChanges,
  debounce: debounce,
  reconnectionDelay: retryDelay,
  reconnectionDelayMax: retryDelay * 4,
  randomizationFactor: 0,
  onWakeEvent: onWakeEvent,
  catchUp: catchUp,
  onRefused: onRefused,
  onError: (_, _, [_]) {},
);

// Scope-isolated helpers: return only WeakReference before forceGC() runs.

Future<WeakReference<Object>> _exerciseAppLifecycle(
  _FakeEngine engine, {
  void Function()? onResume,
  void Function()? onPause,
  bool? midFlightFail,
}) async {
  final gate = midFlightFail != null ? Completer<SyncStats>() : null;
  engine.onSync = gate == null ? null : () => gate.future;
  final errors = <Object>[];
  final handler = AppLifecycleSyncHandler<SyncDatabaseMixin>(
    engine: engine,
    autoSyncInterval: const Duration(minutes: 5),
    onResume: onResume,
    onPause: onPause,
    onError: (error, _, [_]) => errors.add(error),
  );
  try {
    handler.start();
    _cycleLifecycle();
    await pumpEventQueue();
    if (gate != null) {
      handler.dispose();
      midFlightFail!
          ? gate.completeError(StateError('catch-up failed'))
          : gate.complete(const SyncStats());
      await pumpEventQueue();
      expect(engine.startAutoCalls, 0);
      expect(errors, midFlightFail ? [isA<StateError>()] : isEmpty);
    }
    return WeakReference<Object>(handler);
  } finally {
    engine.onSync = null;
    handler.dispose();
  }
}

Future<void> _runAppLifecycleWidgetCycle(WidgetTester tester) async {
  var resumed = 0;
  final handler = AppLifecycleSyncHandler<SyncDatabaseMixin>(
    engine: _FakeEngine(),
    onResume: () => resumed++,
    onPause: _noop,
  )..start();
  try {
    _cycleLifecycle();
    await tester.pump();
    expect(resumed, 1);

    handler.dispose();
    _cycleLifecycle();
    await tester.pump();
    expect(resumed, 1);
  } finally {
    handler.dispose();
  }
}

Future<WeakReference<Object>> _exerciseNetwork(
  _FakeEngine engine,
  _FakeConnectivity connectivity,
  StreamController<List<ConnectivityResult>> controller, {
  void Function()? onReconnect,
  bool? midFlightFail,
}) async {
  final checkGate = midFlightFail != null
      ? Completer<List<ConnectivityResult>>()
      : null;
  final reconnectGate = midFlightFail != null ? Completer<void>() : null;
  connectivity.onCheck = checkGate == null ? null : () => checkGate.future;
  final handler = NetworkSyncHandler<SyncDatabaseMixin>(
    engine: engine,
    connectivity: connectivity,
    onReconnect: reconnectGate != null
        ? () => reconnectGate.future
        : () async => onReconnect?.call(),
    onError: (_, _, [_]) {},
  );
  try {
    final started = handler.start();
    if (checkGate == null) await started;
    await _offlineThenOnline(controller);
    if (checkGate != null && reconnectGate != null) {
      handler.dispose();
      midFlightFail!
          ? checkGate.completeError(StateError('check failed'))
          : checkGate.complete(const [ConnectivityResult.none]);
      midFlightFail
          ? reconnectGate.completeError(StateError('reconnect failed'))
          : reconnectGate.complete();
      await started;
      await pumpEventQueue();
    }
    return WeakReference<Object>(handler);
  } finally {
    connectivity.onCheck = null;
    handler.dispose();
  }
}

Future<WeakReference<Object>> _exerciseListener(
  FakeWakeChannel channel,
  _FakeEngine engine,
  StreamController<bool> authController, {
  bool failMidFlight = false,
  bool autoStopOnDisposedEngine = false,
}) async {
  final catchUpDone = Completer<void>();
  final wakeStarted = Completer<void>();
  final wakeGate = Completer<void>();
  final wakeFinished = Completer<void>();
  if (autoStopOnDisposedEngine) {
    engine.onSync = () async {
      if (!catchUpDone.isCompleted) catchUpDone.complete();
      return const SyncStats();
    };
  }
  final listener = _createListener(
    channel,
    engine: engine,
    authStateChanges: authController.stream,
    onWakeEvent: autoStopOnDisposedEngine
        ? null
        : (_) async {
            if (!wakeStarted.isCompleted) wakeStarted.complete();
            try {
              await wakeGate.future;
            } finally {
              if (!wakeFinished.isCompleted) wakeFinished.complete();
            }
          },
    catchUp: autoStopOnDisposedEngine
        ? null
        : () async {
            if (!catchUpDone.isCompleted) catchUpDone.complete();
          },
  );
  try {
    await listener.start();
    authController.add(true);
    await pumpEventQueue();
    channel.accept();
    await catchUpDone.future.timeout(_timeout);
    await pumpEventQueue();

    if (autoStopOnDisposedEngine) {
      final stopped = Completer<void>();
      void onStatus() {
        if (listener.status.value.state == WakeLinkState.off &&
            !stopped.isCompleted) {
          stopped.complete();
        }
      }

      listener.status.addListener(onStatus);
      try {
        engine.isDisposed = true;
        channel.wake('todos');
        await stopped.future.timeout(_timeout);
        await pumpEventQueue();
      } finally {
        listener.status.removeListener(onStatus);
      }
    } else {
      channel
        ..wake('todos', id: '1', device: 'other')
        ..wake('todos', id: '2', device: 'other');
      await wakeStarted.future.timeout(_timeout);
      channel.drop('restart');
      await pumpEventQueue();
      await listener.dispose();
      failMidFlight
          ? wakeGate.completeError(StateError('wake failed'))
          : wakeGate.complete();
      await wakeFinished.future.timeout(_timeout);
      await pumpEventQueue();
    }
    return WeakReference<Object>(listener);
  } finally {
    engine.onSync = null;
    await listener.dispose();
  }
}

Future<void> _runRestartableListenerCycle(FakeWakeChannel channel) async {
  final states = <WakeLinkState>[];
  final listener = _createListener(channel);
  void onStatus() => states.add(listener.status.value.state);
  listener.status.addListener(onStatus);
  try {
    await listener.start();
    channel.accept();
    await pumpEventQueue();
    expect(listener.status.value.state, WakeLinkState.connected);

    await listener.dispose();
    expect(listener.status.value.state, WakeLinkState.off);

    // Restartable contract: start() after dispose() reconnects cleanly.
    await listener.start();
    channel.accept();
    await pumpEventQueue();
    expect(listener.status.value.state, WakeLinkState.connected);

    await listener.dispose();
    expect(listener.status.value.state, WakeLinkState.off);
    expect(states, contains(WakeLinkState.connected));
  } finally {
    listener.status.removeListener(onStatus);
    await listener.dispose();
  }
}

Future<WeakReference<Object>> _exerciseDefaultSocketIoListener(
  FakeSocketIoServer server,
  StreamController<bool> authController,
) async {
  final caughtUp = Completer<void>();
  final woken = Completer<String>();
  final engine = _FakeEngine()
    ..onSync = () async {
      if (!caughtUp.isCompleted) caughtUp.complete();
      return const SyncStats();
    };
  final listener = SocketWakeListener<SyncDatabaseMixin>(
    urlProvider: () async => server.url,
    pathProvider: () async => '/realtime.io',
    authProvider: () async => const {'token': 't'},
    authStateChanges: authController.stream,
    engine: engine,
    debounce: Duration.zero,
    reconnectionDelay: const Duration(milliseconds: 50),
    reconnectionDelayMax: const Duration(milliseconds: 100),
    onWake: (kind) async {
      if (!woken.isCompleted) woken.complete(kind);
    },
    onError: (_, _, [_]) {},
  );
  try {
    await listener.start();
    authController.add(true);
    final client = await server.acceptedNumber(1).timeout(_timeout);
    await caughtUp.future.timeout(_timeout);
    client.wake('todos');
    await woken.future.timeout(_timeout);
    await listener.dispose();
    await client.done.timeout(_timeout);
    return WeakReference<Object>(listener);
  } finally {
    await listener.dispose();
  }
}

Future<WeakReference<Object>> _exerciseWebSocket(
  FakeFeedServer server, {
  bool midFlightAuth = false,
}) async {
  final authGate = midFlightAuth ? Completer<WebSocketAuth>() : null;
  final channel = WebSocketWakeChannel(
    url: server.url,
    parse: _parseFeed,
    authProvider: authGate == null
        ? () async => const WebSocketAuth(query: {'token': 't1'})
        : () => authGate.future,
  );
  try {
    if (authGate != null) {
      final connectFuture = channel.connect();
      await pumpEventQueue();
      await channel.dispose();
      authGate.complete(const WebSocketAuth());
      await connectFuture;
      expect(server.clients, isEmpty);
    } else {
      final woken = channel.events
          .firstWhere((event) => event is WakeReceived)
          .timeout(_timeout);
      final connectFuture = channel.connect();
      final client = await server.connectionNumber(1).timeout(_timeout);
      await connectFuture;
      server.broadcast(const {'type': 'changed', 'kind': 'todos'});
      await woken;
      await channel.dispose();
      await client.done.timeout(_timeout);
    }
    expect(await channel.events.isEmpty.timeout(_timeout), isTrue);
    expect(await channel.messages.isEmpty.timeout(_timeout), isTrue);
    return WeakReference<Object>(channel);
  } finally {
    await channel.dispose();
  }
}

Future<WeakReference<Object>> _exerciseSocketIo(
  FakeSocketIoServer server, {
  bool midFlightLookup = false,
}) async {
  final urlGate = midFlightLookup ? Completer<String>() : null;
  final channel = SocketIoWakeChannel(
    urlProvider: urlGate == null
        ? () async => server.url
        : () => urlGate.future,
    pathProvider: () async => '/realtime.io',
    authProvider: () async => const {'token': 'abc'},
    reconnectionDelay: const Duration(milliseconds: 50),
    reconnectionDelayMax: const Duration(milliseconds: 100),
    randomizationFactor: 0,
  );
  try {
    if (urlGate != null) {
      final connectFuture = channel.connect();
      await pumpEventQueue();
      await channel.dispose();
      urlGate.complete(server.url);
      await connectFuture;
      expect(server.clients, isEmpty);
    } else {
      final woken = channel.events
          .firstWhere((event) => event is WakeReceived)
          .timeout(_timeout);
      unawaited(channel.connect());
      final client = await server.acceptedNumber(1).timeout(_timeout);
      client.wake('todos');
      await woken;
      await channel.dispose();
      await client.done.timeout(_timeout);
    }
    expect(await channel.events.isEmpty.timeout(_timeout), isTrue);
    return WeakReference<Object>(channel);
  } finally {
    await channel.dispose();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  LeakTesting.enable();
  LeakTesting.settings = LeakTesting.settings.withTracked(
    experimentalAllNotGCed: true,
  );
  LeakTesting.collectedLeaksReporter = (Leaks leaks) {
    final actionable = Leaks({
      if (leaks.notDisposed.isNotEmpty) LeakType.notDisposed: leaks.notDisposed,
      if (leaks.notGCed.isNotEmpty) LeakType.notGCed: leaks.notGCed,
    });
    expect(actionable, isLeakFree);
  };

  late HttpOverrides? savedOverrides;
  setUpAll(() {
    savedOverrides = HttpOverrides.current;
    HttpOverrides.global = null;
  });
  tearDownAll(() => HttpOverrides.global = savedOverrides);
  tearDown(
    () => WidgetsBinding.instance.handleAppLifecycleStateChanged(
      AppLifecycleState.resumed,
    ),
  );

  group('AppLifecycleSyncHandler', () {
    test('detaches, ignores events & GC (+ mid-flight & 20x churn)', () async {
      final engine = _FakeEngine();
      var (resumes, pauses) = (0, 0);
      final ref = await _exerciseAppLifecycle(
        engine,
        onResume: () => resumes++,
        onPause: () => pauses++,
      );
      expect((resumes, pauses), (1, 1));
      _cycleLifecycle();
      await pumpEventQueue();
      expect((resumes, pauses), (1, 1));

      await _gcAndExpect([
        (ref, 'AppLifecycleSyncHandler'),
        (await _exerciseAppLifecycle(engine, midFlightFail: false), 'mid val'),
        (await _exerciseAppLifecycle(engine, midFlightFail: true), 'mid err'),
        for (var i = 0; i < 20; i++)
          (
            await _exerciseAppLifecycle(
              engine,
              onResume: _noop,
              onPause: _noop,
            ),
            '#$i',
          ),
      ]);
    });

    testWidgets(
      'flutter_test LeakTesting is clean across handler lifecycle',
      experimentalLeakTesting: LeakTesting.settings.withTracked(
        experimentalAllNotGCed: true,
      ),
      (tester) async {
        await _runAppLifecycleWidgetCycle(tester);
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpAndSettle();
      },
    );
  });

  test('NetworkSyncHandler detaches & GC (+ mid-flight & 20x churn)', () async {
    final controller = StreamController<List<ConnectivityResult>>.broadcast();
    addTearDown(controller.close);
    final connectivity = _FakeConnectivity(controller.stream);
    final engine = _FakeEngine();
    var reconnects = 0;
    final ref = await _exerciseNetwork(
      engine,
      connectivity,
      controller,
      onReconnect: () => reconnects++,
    );
    expect((reconnects, controller.hasListener), (1, false));
    await _offlineThenOnline(controller);
    expect(reconnects, 1);

    final refs = [
      (ref, 'NetworkSyncHandler'),
      (
        await _exerciseNetwork(
          engine,
          connectivity,
          controller,
          midFlightFail: false,
        ),
        'mid-flight value',
      ),
      (
        await _exerciseNetwork(
          engine,
          connectivity,
          controller,
          midFlightFail: true,
        ),
        'mid-flight error',
      ),
      for (var i = 0; i < 20; i++)
        (
          await _exerciseNetwork(
            engine,
            connectivity,
            controller,
            onReconnect: _noop,
          ),
          '#$i',
        ),
    ];
    expect(controller.hasListener, isFalse);
    await _gcAndExpect(refs);
  });

  group('SocketWakeListener', () {
    test('fakeAsync: 0 pending timers & 0 zombie reconnects', () {
      fakeAsync((async) {
        final channel = FakeWakeChannel();
        final authController = StreamController<bool>.broadcast();
        final (wakeGate, catchUpGate) = (Completer<void>(), Completer<void>());
        var (wakes, catchUps) = (0, 0);
        const debounce = Duration(milliseconds: 300);
        final listener = _createListener(
          channel,
          authStateChanges: authController.stream,
          debounce: debounce,
          retryDelay: const Duration(seconds: 2),
          onWakeEvent: (_) async {
            wakes++;
            await wakeGate.future;
          },
          catchUp: () async {
            catchUps++;
            await catchUpGate.future;
          },
        );
        unawaited(listener.start());
        authController.add(true);
        async.flushMicrotasks();
        channel.accept();
        _tick(async, debounce);
        expect(catchUps, 1);

        channel
          ..wake('todos', id: '1')
          ..wake('notes', id: '2');
        catchUpGate.complete();
        _tick(async, debounce);
        expect(wakes, 2);

        channel
          ..wake('todos', id: '3')
          ..drop('server kick');
        async.flushMicrotasks();
        expect(async.pendingTimers, isNotEmpty);

        final connectsAtDispose = channel.connects;
        unawaited(listener.dispose());
        async.flushMicrotasks();
        expect(async.pendingTimers, isEmpty);

        wakeGate.complete();
        _tick(async, const Duration(days: 30));
        expect(
          (async.pendingTimers.length, channel.connects, wakes, catchUps),
          (0, connectsAtDispose, 2, 1),
        );
        unawaited(authController.close());
        unawaited(channel.close());

        for (final fail in const [false, true]) {
          final refusedChannel = FakeWakeChannel();
          final gate = Completer<void>();
          final refusedListener = _createListener(
            refusedChannel,
            retryDelay: const Duration(seconds: 1),
            onRefused: (_) => gate.future,
          );
          unawaited(refusedListener.start());
          async.flushMicrotasks();
          refusedChannel.drop('4401', refused: true);
          async.flushMicrotasks();
          final connectsBeforeDispose = refusedChannel.connects;
          unawaited(refusedListener.dispose());
          async.flushMicrotasks();
          fail ? gate.completeError(StateError('fail')) : gate.complete();
          _tick(async, const Duration(days: 7));
          expect(
            (async.pendingTimers.length, refusedChannel.connects),
            (0, connectsBeforeDispose),
          );
          unawaited(refusedChannel.close());
        }
        async.flushMicrotasks();
      });
    });

    test('GC-collected (+ auto-stop, 10x churn & default socket.io)', () async {
      final channel = FakeWakeChannel();
      addTearDown(channel.close);
      final authController = StreamController<bool>.broadcast();
      addTearDown(authController.close);
      final server = await FakeSocketIoServer.start();
      addTearDown(server.close);
      final engine = _FakeEngine();

      final refs = [
        (
          await _exerciseListener(channel, engine, authController),
          'SocketWakeListener',
        ),
        for (var i = 0; i < 10; i++)
          (
            await _exerciseListener(
              channel,
              engine,
              authController,
              failMidFlight: i.isOdd,
            ),
            '#$i',
          ),
        (
          await _exerciseListener(
            channel,
            _FakeEngine(),
            authController,
            autoStopOnDisposedEngine: true,
          ),
          'auto-stop',
        ),
        (
          await _exerciseDefaultSocketIoListener(server, authController),
          'default socket.io',
        ),
      ];
      expect(authController.hasListener, isFalse);
      final connectsBefore = channel.connects;
      _cycleLifecycle();
      await pumpEventQueue();
      expect(channel.connects, connectsBefore);
      await _gcAndExpect(refs);
    });

    testWidgets(
      'flutter_test LeakTesting is clean across restartable start/dispose',
      experimentalLeakTesting: LeakTesting.settings.withTracked(
        experimentalAllNotGCed: true,
      ),
      (tester) async {
        final channel = FakeWakeChannel();
        addTearDown(() => tester.runAsync(channel.close));
        await tester.runAsync(() => _runRestartableListenerCycle(channel));
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpAndSettle();
      },
    );
  });

  test('WebSocketWakeChannel & SocketIoWakeChannel cleanup + GC', () async {
    final wsServer = await FakeFeedServer.start();
    addTearDown(wsServer.close);
    final ioServer = await FakeSocketIoServer.start();
    addTearDown(ioServer.close);
    await _gcAndExpect([
      (await _exerciseWebSocket(wsServer, midFlightAuth: true), 'ws auth'),
      (await _exerciseWebSocket(wsServer), 'ws loopback'),
      (await _exerciseSocketIo(ioServer, midFlightLookup: true), 'io lookup'),
      (await _exerciseSocketIo(ioServer), 'io loopback'),
    ]);
  });
}
