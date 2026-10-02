import 'dart:async';
import 'dart:math' as math;

import 'package:drift/native.dart';
import 'package:fake_async/fake_async.dart';
import 'package:offline_first_sync_drift/offline_first_sync_drift.dart';
import 'package:offline_first_sync_drift_rest/offline_first_sync_drift_rest.dart';
import 'package:soak/src/day/fake_server.dart';
import 'package:soak/src/device/device_database.dart';
import 'package:soak/src/device/kinds.dart';

/// What a run of days on a fake clock does: how often the device syncs by
/// itself and writes, when the server is down, when it answers `429` with a
/// day's `Retry-After`, how long a token lasts, and how often a full resync
/// is due.
final class const DayPlan({
  final int days = 8,
  final Duration autoSync = const Duration(minutes: 5),
  final Duration writeEvery = const Duration(minutes: 10),
  final Duration outageFrom = const Duration(hours: 2),
  final Duration outageLength = const Duration(hours: 1),
  final Duration throttleFrom = const Duration(hours: 5),
  final Duration throttleLength = const Duration(minutes: 10),
  final Duration retryAfter = const Duration(days: 1),
  final Duration tokenLifetime = const Duration(hours: 1),
  final Duration fullResyncInterval = const Duration(days: 7),
  final Duration backoffMin = const Duration(seconds: 1),
  final Duration backoffMax = const Duration(minutes: 2),
}) {
  Map<String, Object?> toJson() => {
    'days': days,
    'autoSync': '$autoSync',
    'writeEvery': '$writeEvery',
    'outage': '$outageFrom + $outageLength',
    'throttle': '$throttleFrom + $throttleLength, Retry-After $retryAfter',
    'tokenLifetime': '$tokenLifetime',
    'fullResyncInterval': '$fullResyncInterval',
    'backoff': '$backoffMin … $backoffMax',
  };
}

/// What happened, by the fake clock.
final class DayResult {
  new(this.plan);

  final DayPlan plan;

  /// Runs started, by trigger.
  final Map<String, int> runs = {};

  /// When each run started, by trigger (seconds since the start).
  final Map<String, List<double>> runTimes = {};

  /// When each full resync started (seconds since the start).
  final List<double> fullResyncs = [];

  /// The timers pending at every hour: `(hour, all, periodic)`.
  final List<(int, int, int)> timers = [];

  var written = 0;
  var pushed = 0;
  var renewals = 0;
  var errors = <String, int>{};
  var serverRows = 0;
  var pendingAtEnd = -1;
  var logins = 0;
  var refusedConnections = 0;
  Map<String, int> requests = {};

  /// Seconds from the throttled write to its arrival on the server.
  double? throttledWriteDelay;
  Duration realTime = Duration.zero;

  int timersMax() => timers.fold(0, (max, t) => math.max(max, t.$2));

  Map<String, Object?> toJson() => {
    'plan': plan.toJson(),
    'realTimeMs': realTime.inMilliseconds,
    'runs': runs,
    'fullResyncsAtHours': [for (final t in fullResyncs) t / 3600],
    'retryRunsAtSeconds': runTimes['retry'] ?? const [],
    'timersPendingMax': timersMax(),
    'timersPendingByHour': [
      for (final (hour, all, periodic) in timers) [hour, all, periodic],
    ],
    'written': written,
    'pushed': pushed,
    'serverRows': serverRows,
    'pendingAtEnd': pendingAtEnd,
    'renewals': renewals,
    'logins': logins,
    'refusedConnections': refusedConnections,
    'throttledWriteDelaySeconds': throttledWriteDelay,
    'errors': errors,
    'requests': requests,
  };
}

/// Drives [plan] on a fake clock: a device database in memory, a
/// `SyncEngine` with `pushOnEnqueue` and a `RestTransport` on a
/// [FakeSyncServer], `startAuto`, a write every [DayPlan.writeEvery] — for
/// [DayPlan.days] days, in seconds of real time.
DayResult runDay(DayPlan plan) {
  final result = DayResult(plan);
  final real = Stopwatch()..start();
  final start = DateTime.utc(2026, 1, 5);
  fakeAsync((async) {
    DateTime now() => start.add(async.elapsed);
    double seconds() => async.elapsed.inMicroseconds / 1e6;
    final outageEnd = plan.outageFrom + plan.outageLength;
    final throttleEnd = plan.throttleFrom + plan.throttleLength;
    final server = FakeSyncServer(
      now: now,
      tokenLifetime: plan.tokenLifetime,
      retryAfter: plan.retryAfter,
      down: (at) {
        final since = at.difference(start);
        return since >= plan.outageFrom && since < outageEnd;
      },
      throttled: (at) {
        final since = at.difference(start);
        return since >= plan.throttleFrom && since < throttleEnd;
      },
    );
    final db = DeviceDatabase(NativeDatabase.memory());
    String? token;
    final transport = RestTransport(
      base: Uri.parse('http://day.test'),
      client: server.client(),
      token: () async => 'Bearer ${token ??= server.issueToken()}',
      refreshToken: () async {
        result.renewals++;
        token = server.issueToken();
        return 'Bearer $token';
      },
      backoffMin: plan.backoffMin,
      backoffMax: plan.backoffMax,
    );
    const todos = TodoKind();
    final engine = SyncEngine<DeviceDatabase>(
      db: db,
      transport: transport,
      tables: [todos.syncTable(db)],
      config: SyncConfig(
        clock: now,
        pushOnEnqueue: true,
        fullResyncInterval: plan.fullResyncInterval,
        backoffMin: plan.backoffMin,
        backoffMax: plan.backoffMax,
      ),
    );
    String? throttledId;
    double? throttledAt;
    final subscription = engine.events.listen((event) {
      switch (event) {
        case SyncRunStarted(:final trigger):
          result.runs[trigger.name] = (result.runs[trigger.name] ?? 0) + 1;
          (result.runTimes[trigger.name] ??= []).add(seconds());
        case FullResyncStarted():
          result.fullResyncs.add(seconds());
        case OperationPushedEvent(:final entityId):
          result.pushed++;
          if (entityId == throttledId && throttledAt != null) {
            result.throttledWriteDelay = seconds() - throttledAt!;
          }
        case SyncErrorEvent(:final errorInfo):
          final key = 'sync:${errorInfo.category.name}';
          result.errors[key] = (result.errors[key] ?? 0) + 1;
        case OperationFailedEvent(:final errorInfo):
          final key =
              'op:${errorInfo.category.name}:${errorInfo.statusCode ?? '-'}';
          result.errors[key] = (result.errors[key] ?? 0) + 1;
        default:
      }
    });
    final writer = db.syncWriter();
    final random = math.Random(1);
    final writes = Timer.periodic(plan.writeEvery, (_) {
      final n = result.written++;
      final id = 'day-${n.toString().padLeft(6, '0')}';
      final since = now().difference(start);
      if (throttledId == null &&
          since >= plan.throttleFrom &&
          since < plan.throttleFrom + plan.throttleLength) {
        throttledId = id;
        throttledAt = seconds();
      }
      unawaited(
        todos.createAndEnqueue(
          writer,
          db,
          id: id,
          user: 'day',
          device: 'DAY',
          n: n,
          now: now(),
          random: random,
        ),
      );
    });
    unawaited(engine.sync().catchError((Object _) => const SyncStats()));
    engine.startAuto(interval: plan.autoSync);
    final hours = plan.days * 24;
    for (var hour = 1; hour <= hours; hour++) {
      async.elapse(const Duration(hours: 1));
      result.timers.add((
        hour,
        async.pendingTimers.length,
        async.periodicTimerCount,
      ));
    }
    writes.cancel();
    engine.stopAuto();
    // What is still queued goes out with one more sync.
    unawaited(engine.sync().catchError((Object _) => const SyncStats()));
    async.elapse(const Duration(minutes: 10));
    var pending = -1;
    unawaited(
      db
          .customSelect('SELECT count(*) AS n FROM sync_outbox')
          .getSingle()
          .then((row) => pending = row.data['n'] as int),
    );
    async.elapse(const Duration(seconds: 1));
    result
      ..pendingAtEnd = pending
      ..serverRows = server.records['todos']?.length ?? 0
      ..logins = server.logins
      ..refusedConnections = server.refusedConnections
      ..requests = Map.of(server.requests);
    unawaited(subscription.cancel());
    engine.dispose();
    transport.close();
    unawaited(db.close());
    async.flushMicrotasks();
  });
  result.realTime = real.elapsed;
  return result;
}
