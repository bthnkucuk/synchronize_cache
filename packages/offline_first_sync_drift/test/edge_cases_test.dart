// Edge cases of the engine — the "edge cases" review round
// (.claude/reviews/2026-10-02/edge_cases.md): a burst of writes, a sync
// longer than its interval, tens of thousands of queued operations and
// pulled rows, a clock set a year ahead, servers that keep nanoseconds,
// seconds or epoch numbers, two kinds that fail apart, a full disk.
//
// Every test is named by its id in the review's catalogue, asserts what
// should happen and prints what it measured (`[ID] …`); the same text is the
// `reason` of its expectations. A test skipped as a finding still asserts the
// expected behaviour: `dart test --run-skipped` shows it red.
import 'dart:async';
import 'dart:math' as math;

import 'package:drift/drift.dart'
    show CouldNotRollBackException, DatabaseConnection, driftRuntimeOptions;
import 'package:drift/isolate.dart';
import 'package:drift/native.dart';
import 'package:offline_first_sync_drift/offline_first_sync_drift.dart';
import 'package:test/test.dart';

import 'fixtures/test_database.dart';

const _itemKind = 'test_item';
const _cardKind = 'card';

/// The page size of a default [SyncConfig]: the most rows one pull page
/// holds and the most operations one push call takes.
final _pageSize = const SyncConfig().pageSize;

/// Prints what a test measured, so that a passing run shows its numbers too.
void _report(String id, String measured) {
  // ignore: avoid_print
  print('[$id] $measured');
}

/// A database for one test, closed after it.
TestDatabase _database() {
  final db = TestDatabase();
  addTearDown(db.close);
  return db;
}

SyncableTable<TestItem> _items(
  TestDatabase db, {
  TestItem Function(Map<String, dynamic> json) fromJson = TestItem.fromJson,
}) => SyncableTable<TestItem>(
  kind: _itemKind,
  table: db.testItems,
  fromJson: fromJson,
  toJson: (item) => item.toJson(),
  toInsertable: (item) => item.toInsertable(),
  getId: (item) => item.id,
  getUpdatedAt: (item) => item.updatedAt,
);

SyncableTable<Card> _cards(TestDatabase db) => SyncableTable<Card>(
  kind: _cardKind,
  table: db.cards,
  fromJson: Card.fromJson,
  toJson: (card) => card.toJson(),
  toInsertable: (card) => card.toInsertable(),
  getId: (card) => card.id,
  getUpdatedAt: (card) => card.updatedAt,
);

/// An engine for one test, disposed after it; the kind `test_item` unless
/// [tables] say otherwise.
SyncEngine<TestDatabase> _engine(
  TestDatabase db,
  TransportAdapter transport, {
  List<SyncableTable<dynamic>>? tables,
  SyncConfig config = const SyncConfig(),
}) {
  final engine = SyncEngine<TestDatabase>(
    db: db,
    transport: transport,
    tables: tables ?? [_items(db)],
    config: config,
  );
  addTearDown(engine.dispose);
  return engine;
}

/// Every event of [engine] from now on.
List<SyncEvent> _events(SyncEngine<TestDatabase> engine) {
  final events = <SyncEvent>[];
  final subscription = engine.events.listen(events.add);
  addTearDown(subscription.cancel);
  return events;
}

/// Records a full resync as done at [at] (now): the syncs of a test are then
/// the incremental ones it is about, not the database's first full resync.
Future<void> _fullResyncDone(TestDatabase db, [DateTime? at]) => db.setCursor(
  CursorKinds.fullResync,
  Cursor(ts: (at ?? DateTime.now()).toUtc(), lastId: ''),
);

Future<int> _count(TestDatabase db, String table) async =>
    (await db.customSelect('SELECT COUNT(*) AS c FROM $table').getSingle())
        .read<int>('c');

Future<int> _outboxSize(TestDatabase db) => _count(db, 'sync_outbox');

/// The value of `PRAGMA [pragma]`, which may set it too.
Future<int> _pragma(TestDatabase db, String pragma) async =>
    (await db.customSelect('PRAGMA $pragma').getSingle()).data.values.first!
        as int;

Future<TestItem> _local(TestDatabase db, String id) =>
    (db.select(db.testItems)..where((t) => t.id.equals(id))).getSingle();

/// Waits until [done] holds, for at most [limit]; whether it did.
Future<bool> _until(
  FutureOr<bool> Function() done, {
  required Duration limit,
}) async {
  final deadline = DateTime.now().add(limit);
  while (!await done()) {
    if (DateTime.now().isAfter(deadline)) return false;
    await Future<void>.delayed(const Duration(milliseconds: 5));
  }
  return true;
}

/// [SyncEngine.sync], with what it threw instead of throwing it.
Future<(SyncStats?, Object?)> _syncCatching(
  SyncEngine<TestDatabase> engine,
) async {
  try {
    return (await engine.sync(), null);
  } on Object catch (error) {
    return (null, error);
  }
}

/// The first line of [error], at most [max] characters: an SQLite error
/// carries its statement and every parameter, kilobytes of them here.
String _short(Object? error, [int max = 240]) {
  final line = '$error'.split('\n').first;
  return line.length <= max ? line : '${line.substring(0, max)}…';
}

/// [error] and what caused it, a short line each: the `cause` of a
/// [SyncException], the `cause` of drift's [CouldNotRollBackException].
String _chain(Object? error) {
  final links = <String>[];
  Object? current = error;
  for (var depth = 0; current != null && depth < 5; depth++) {
    links.add(_short(current, 160));
    current = switch (current) {
      SyncException(:final cause) => cause,
      CouldNotRollBackException(:final cause) => cause,
      _ => null,
    };
  }
  return links.join(' <- caused by ');
}

/// Two devices in one test: two databases of one class, each on an
/// in-memory executor of its own — not the shared executor drift warns of.
void _twoDevices() {
  final warns = driftRuntimeOptions.dontWarnAboutMultipleDatabases;
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  addTearDown(() => driftRuntimeOptions.dontWarnAboutMultipleDatabases = warns);
}

/// Queues [count] upserts of as many rows (`r00000`, …) in one transaction,
/// the way a device that was offline has them queued; their op ids, in the
/// order they are queued.
Future<List<String>> _queueUpserts(TestDatabase db, int count) async {
  final at = DateTime.utc(2026, 5, 1, 11);
  final opIds = <String>[];
  await db.transaction(() async {
    for (var i = 0; i < count; i++) {
      final id = 'r${'$i'.padLeft(5, '0')}';
      final op = UpsertOp(
        opId: 'op-$id',
        kind: _itemKind,
        id: id,
        localTimestamp: at,
        payloadJson: {
          'id': id,
          'name': 'offline edit $i',
          'updated_at': at.toIso8601String(),
        },
      );
      await db.enqueue(op);
      opIds.add(op.opId);
    }
  });
  return opIds;
}

DateTime? _baseOf(Op op) => switch (op) {
  UpsertOp(:final baseUpdatedAt) => baseUpdatedAt,
  DeleteOp(:final baseUpdatedAt) => baseUpdatedAt,
};

/// A clock a test moves by hand.
final class _Clock(var DateTime now) {
  DateTime call() => now;
}

/// An in-memory server for large numbers. It follows the protocol of
/// docs/backend-transport.md the way `VersionedServer` does — every write
/// gets a new version, a pull pages by `(updated_at, id)` — but keeps the
/// versions as `DateTime`s and sorts a kind's rows once per change rather
/// than once per page, so that a pull of 100 000 rows is not quadratic. It
/// takes every write (no conflicts): the tests that use it are about how
/// many operations and rows go over the wire, and when.
final class _FastServer({
  final Duration pushDelay = Duration.zero,
  final Duration pullDelay = Duration.zero,
}) implements TransportAdapter {
  /// The rows of each kind, by id, as JSON.
  final Map<String, Map<String, Map<String, Object?>>> rows = {};

  final Map<String, Map<String, DateTime>> _versions = {};

  /// Each kind's `(version, id)`s in pull order, until its next write.
  final Map<String, List<(DateTime, String)>> _order = {};

  /// The server's clock: the version of its latest write.
  var now = DateTime.utc(2026, 5, 1, 12);

  /// The ops of every push call, in order.
  final List<List<Op>> pushes = [];

  /// Every pull that was answered: its kind, where it started, how many
  /// rows it returned.
  final List<({String kind, DateTime since, String? afterId, int rows})> pulls =
      [];

  /// Every call in the order it arrived: `push`, or `pull <kind>`.
  final List<String> calls = [];

  /// How long the pull of a kind takes, when not [pullDelay].
  final Map<String, Duration> pullDelays = {};

  /// What the pull of a kind throws instead of answering.
  final Map<String, Object> pullFailures = {};

  /// Runs at the start of every push call, before it is answered.
  Future<void> Function(List<Op> ops)? onPush;

  final Map<String, int> _pullsInFlight = {};

  /// The most pulls of one kind that were under way at the same time.
  var maxPullsInFlight = 0;

  /// The pulls under way.
  int get pullsInFlight => _pullsInFlight.values.fold(0, (a, b) => a + b);

  /// A write: [fields] as the row of [kind] they name, with a new version.
  Map<String, Object?> write(String kind, Map<String, Object?> fields) {
    final id = fields['id']! as String;
    now = now.add(const Duration(milliseconds: 1));
    final row = {
      ...fields,
      'deleted_at': null,
      'updated_at': now.toIso8601String(),
    };
    (rows[kind] ??= {})[id] = row;
    (_versions[kind] ??= {})[id] = now;
    _order.remove(kind);
    return row;
  }

  /// The last row of [kind] in pull order: its version and its id.
  (DateTime, String) lastOf(String kind) =>
      (_order[kind] ??= _sorted(kind)).last;

  List<(DateTime, String)> _sorted(String kind) =>
      [
        for (final MapEntry(key: id, value: version)
            in (_versions[kind] ?? const <String, DateTime>{}).entries)
          (version, id),
      ]..sort((a, b) {
        final byVersion = a.$1.compareTo(b.$1);
        return byVersion != 0 ? byVersion : a.$2.compareTo(b.$2);
      });

  @override
  Future<BatchPushResult> push(List<Op> ops) async {
    calls.add('push');
    pushes.add(ops);
    await onPush?.call(ops);
    if (pushDelay > Duration.zero) await Future<void>.delayed(pushDelay);
    return BatchPushResult(
      results: [
        for (final op in ops) OpPushResult(opId: op.opId, result: _apply(op)),
      ],
    );
  }

  PushResult _apply(Op op) => switch (op) {
    UpsertOp(:final payloadJson) => PushSuccess(
      serverData: write(op.kind, {...payloadJson, 'id': op.id}),
    ),
    DeleteOp() => const PushSuccess(),
  };

  @override
  Future<PushResult> forcePush(Op op) async => _apply(op);

  @override
  Future<PullPage> pull({
    required String kind,
    required DateTime updatedSince,
    required int pageSize,
    String? pageToken,
    String? afterId,
    bool includeDeleted = true,
  }) async {
    calls.add('pull $kind');
    final inFlight = _pullsInFlight[kind] = (_pullsInFlight[kind] ?? 0) + 1;
    maxPullsInFlight = math.max(maxPullsInFlight, inFlight);
    try {
      final delay = pullDelays[kind] ?? pullDelay;
      if (delay > Duration.zero) await Future<void>.delayed(delay);
      if (pullFailures[kind] case final failure?) throw failure;

      final order = _order[kind] ??= _sorted(kind);
      final since = updatedSince.toUtc();
      final after = afterId ?? '';
      // The first row past `(since, after)`.
      var low = 0;
      var high = order.length;
      while (low < high) {
        final middle = (low + high) ~/ 2;
        final (version, id) = order[middle];
        final passed =
            version.isBefore(since) ||
            (version.isAtSameMomentAs(since) && id.compareTo(after) <= 0);
        if (passed) {
          low = middle + 1;
        } else {
          high = middle;
        }
      }
      final items = [
        for (final (_, id) in order.skip(low).take(pageSize)) rows[kind]![id]!,
      ];
      pulls.add((
        kind: kind,
        since: since,
        afterId: afterId,
        rows: items.length,
      ));
      return PullPage(items: items);
    } finally {
      _pullsInFlight[kind] = _pullsInFlight[kind]! - 1;
    }
  }

  @override
  Future<FetchResult> fetch({required String kind, required String id}) async =>
      switch (rows[kind]?[id]) {
        final row? => FetchSuccess(data: row),
        null => const FetchNotFound(),
      };

  @override
  Future<bool> health() async => true;
}

/// A server that keeps its versions in nanoseconds — Go's `time.Time` written
/// with `RFC3339Nano` (`…12:00:00.123456789Z`), the format the Go example of
/// docs/backend-transport.md parses `_baseUpdatedAt` with — and otherwise
/// follows the protocol: a new version on every write, `409` with its row
/// when `_baseUpdatedAt` is not its version (compared as instants, at the
/// precision it stores), keyset pages over `(updated_at, id)`. It reads what
/// a client sends the way a REST server receives it: `_baseUpdatedAt` as
/// `RestTransport` writes it (`baseUpdatedAt.toUtc().toIso8601String()`),
/// `updatedSince` from the `DateTime` the engine passes.
final class _NanosecondServer implements TransportAdapter {
  final Map<String, Map<String, Object?>> rows = {};

  /// The version of each row, in nanoseconds since the epoch.
  final Map<String, int> versions = {};

  /// Its clock, in nanoseconds: 12:00:00.123456789.
  var _now =
      DateTime.utc(2026, 5, 1, 12).microsecondsSinceEpoch * 1000 + 123456789;

  var conflicts = 0;

  /// The `_baseUpdatedAt` of every conditional write, as sent.
  final List<String> basesSent = [];

  /// How many rows each pull returned.
  final List<int> pulled = [];

  static String format(int nanoseconds) {
    final seconds = nanoseconds ~/ 1000000000;
    final whole = DateTime.fromMillisecondsSinceEpoch(
      seconds * 1000,
      isUtc: true,
    ).toIso8601String();
    final fraction = '${nanoseconds % 1000000000}'.padLeft(9, '0');
    return '${whole.substring(0, 19)}.${fraction}Z';
  }

  static int parse(String version) {
    final match = RegExp(r'^(.{19})(?:\.(\d{1,9}))?Z$').firstMatch(version)!;
    final seconds =
        DateTime.parse('${match[1]}Z').millisecondsSinceEpoch ~/ 1000;
    return seconds * 1000000000 + int.parse((match[2] ?? '').padRight(9, '0'));
  }

  /// A write: [fields] over the row [id], with a new version — a second and
  /// 7 ns after the last, so that it never falls on a whole microsecond.
  Map<String, Object?> write(String id, Map<String, Object?> fields) {
    _now += 1000000007;
    versions[id] = _now;
    return rows[id] = {
      ...?rows[id],
      ...fields,
      'id': id,
      'deleted_at': null,
      'updated_at': format(_now),
    };
  }

  PushResult _apply(Op op, {required bool force}) {
    final base = _baseOf(op);
    final current = versions[op.id];
    if (!force && current != null && base != null) {
      final sent = base.toUtc().toIso8601String();
      basesSent.add(sent);
      if (parse(sent) != current) {
        conflicts++;
        final row = rows[op.id]!;
        return PushConflict(
          serverData: row,
          serverTimestamp: DateTime.parse(row['updated_at']! as String),
        );
      }
    }
    return switch (op) {
      UpsertOp(:final payloadJson) => PushSuccess(
        serverData: write(op.id, payloadJson),
      ),
      DeleteOp() => const PushNotFound(),
    };
  }

  @override
  Future<BatchPushResult> push(List<Op> ops) async => BatchPushResult(
    results: [
      for (final op in ops)
        OpPushResult(opId: op.opId, result: _apply(op, force: false)),
    ],
  );

  @override
  Future<PushResult> forcePush(Op op) async => _apply(op, force: true);

  @override
  Future<PullPage> pull({
    required String kind,
    required DateTime updatedSince,
    required int pageSize,
    String? pageToken,
    String? afterId,
    bool includeDeleted = true,
  }) async {
    final since = updatedSince.toUtc().microsecondsSinceEpoch * 1000;
    final after = afterId ?? '';
    final ids =
        rows.keys.where((id) {
          final version = versions[id]!;
          return version > since ||
              (version == since && id.compareTo(after) > 0);
        }).toList()..sort((a, b) {
          final byVersion = versions[a]!.compareTo(versions[b]!);
          return byVersion != 0 ? byVersion : a.compareTo(b);
        });
    final page = [for (final id in ids.take(pageSize)) rows[id]!];
    pulled.add(page.length);
    return PullPage(items: page);
  }

  @override
  Future<FetchResult> fetch({required String kind, required String id}) async =>
      const FetchNotFound();

  @override
  Future<bool> health() async => true;
}

/// A server whose versions are its wall clock cut to the second — a
/// `timestamp(0)` column, a `DATETIME` without fractions, a version taken
/// from `time()` — so that two writes within one second get the same
/// version. Otherwise like `VersionedServer`: `409` when `_baseUpdatedAt` is
/// not the version, keyset pages over `(updated_at, id)`.
final class _SecondPrecisionServer(var DateTime wallClock)
    implements TransportAdapter {
  final Map<String, Map<String, Object?>> rows = {};

  var conflicts = 0;

  DateTime get _stamp => DateTime.utc(
    wallClock.year,
    wallClock.month,
    wallClock.day,
    wallClock.hour,
    wallClock.minute,
    wallClock.second,
  );

  DateTime versionOf(String id) =>
      DateTime.parse(rows[id]!['updated_at']! as String);

  PushResult _apply(Op op, {required bool force}) {
    final current = rows[op.id];
    final base = _baseOf(op);
    if (!force &&
        current != null &&
        base != null &&
        !versionOf(op.id).isAtSameMomentAs(base)) {
      conflicts++;
      return PushConflict(
        serverData: current,
        serverTimestamp: versionOf(op.id),
      );
    }
    switch (op) {
      case UpsertOp(:final payloadJson):
        final row = {
          ...payloadJson,
          'id': op.id,
          'deleted_at': null,
          'updated_at': _stamp.toIso8601String(),
        };
        rows[op.id] = row;
        return PushSuccess(serverData: row);
      case DeleteOp():
        return const PushNotFound();
    }
  }

  @override
  Future<BatchPushResult> push(List<Op> ops) async => BatchPushResult(
    results: [
      for (final op in ops)
        OpPushResult(opId: op.opId, result: _apply(op, force: false)),
    ],
  );

  @override
  Future<PushResult> forcePush(Op op) async => _apply(op, force: true);

  @override
  Future<PullPage> pull({
    required String kind,
    required DateTime updatedSince,
    required int pageSize,
    String? pageToken,
    String? afterId,
    bool includeDeleted = true,
  }) async {
    final since = updatedSince.toUtc();
    final after = afterId ?? '';
    final ids =
        rows.keys.where((id) {
          final at = versionOf(id);
          return at.isAfter(since) ||
              (at.isAtSameMomentAs(since) && id.compareTo(after) > 0);
        }).toList()..sort((a, b) {
          final byVersion = versionOf(a).compareTo(versionOf(b));
          return byVersion != 0 ? byVersion : a.compareTo(b);
        });
    return PullPage(items: [for (final id in ids.take(pageSize)) rows[id]!]);
  }

  @override
  Future<FetchResult> fetch({required String kind, required String id}) async =>
      const FetchNotFound();

  @override
  Future<bool> health() async => true;
}

Object _asMilliseconds(int milliseconds) => milliseconds;

/// A server whose versions are numbers: `updated_at` is the epoch in
/// milliseconds (`1777636801000`), as an API that hands out `Date.now()` or
/// a `BIGINT` column does — or whatever [sends] makes of them. It pages by
/// `(updated_at, id)`, reading `updatedSince` as the engine passes it.
final class _EpochServer({
  final Object Function(int milliseconds) sends = _asMilliseconds,
}) implements TransportAdapter {
  final Map<String, Map<String, Object?>> rows = {};

  /// Each row's version, in milliseconds since the epoch.
  final Map<String, int> _versions = {};

  /// How many rows each pull returned.
  final List<int> pulled = [];

  var _now = DateTime.utc(2026, 5, 1, 12).millisecondsSinceEpoch;

  void write(String id, String name) {
    _now += 1000;
    _versions[id] = _now;
    rows[id] = {
      'id': id,
      'name': name,
      'deleted_at': null,
      'updated_at': sends(_now),
    };
  }

  @override
  Future<PullPage> pull({
    required String kind,
    required DateTime updatedSince,
    required int pageSize,
    String? pageToken,
    String? afterId,
    bool includeDeleted = true,
  }) async {
    final since = updatedSince.toUtc().millisecondsSinceEpoch;
    final after = afterId ?? '';
    int versionOf(String id) => _versions[id]!;
    final ids =
        rows.keys.where((id) {
          final at = versionOf(id);
          return at > since || (at == since && id.compareTo(after) > 0);
        }).toList()..sort((a, b) {
          final byVersion = versionOf(a).compareTo(versionOf(b));
          return byVersion != 0 ? byVersion : a.compareTo(b);
        });
    final page = [for (final id in ids.take(pageSize)) rows[id]!];
    pulled.add(page.length);
    return PullPage(items: page);
  }

  @override
  Future<BatchPushResult> push(List<Op> ops) async => BatchPushResult(
    results: [
      for (final op in ops)
        OpPushResult(opId: op.opId, result: const PushSuccess()),
    ],
  );

  @override
  Future<PushResult> forcePush(Op op) async => const PushSuccess();

  @override
  Future<FetchResult> fetch({required String kind, required String id}) async =>
      const FetchNotFound();

  @override
  Future<bool> health() async => true;
}

/// What an app whose server sends epoch numbers reads them as.
TestItem _itemFromEpochJson(Map<String, dynamic> json) => TestItem(
  id: json['id'] as String,
  name: json['name'] as String,
  updatedAt: DateTime.fromMillisecondsSinceEpoch(
    json['updated_at'] as int,
    isUtc: true,
  ),
);

/// What an app whose server sends epoch seconds as a decimal number
/// (`1777636801.0`, Python's `time.time()`) reads them as.
TestItem _itemFromSecondsJson(Map<String, dynamic> json) => TestItem(
  id: json['id'] as String,
  name: json['name'] as String,
  updatedAt: DateTime.fromMillisecondsSinceEpoch(
    ((json['updated_at'] as num) * 1000).round(),
    isUtc: true,
  ),
);

void main() {
  // ---------------------------------------------------------------------
  // SP — speed and pressure
  // ---------------------------------------------------------------------

  /// SP6: 500 writes about 2 ms apart with push-on-change on, pushes that
  /// take 50 ms each.
  Future<void> burstOfWrites(String id, Duration debounce) async {
    final db = _database();
    final server = _FastServer(pushDelay: const Duration(milliseconds: 50));
    final engine = _engine(
      db,
      server,
      config: SyncConfig(pushOnEnqueue: true, enqueuePushDebounce: debounce),
    );
    final events = _events(engine);
    final writer = db.syncWriter().forTable(_items(db));
    final opIds = [for (var i = 0; i < 500; i++) 'op-$i'];
    final rowIds = {for (var i = 0; i < 500; i++) 'row-$i'};

    final burst = Stopwatch()..start();
    for (var i = 0; i < 500; i++) {
      await writer.insertAndEnqueue(
        TestItem(
          id: 'row-$i',
          name: 'write $i',
          updatedAt: DateTime.utc(2026, 5, 1),
        ),
        opId: opIds[i],
      );
      // About 2 ms apart: the next write is due (i + 1) × 2 ms after the
      // first. Never without a turn of the event loop, where the debounce
      // and the pushes run.
      final ahead = Duration(milliseconds: 2 * (i + 1)) - burst.elapsed;
      await Future<void>.delayed(ahead > Duration.zero ? ahead : Duration.zero);
    }
    burst.stop();

    int started() => events.whereType<SyncRunStarted>().length;
    int completed() => events.whereType<SyncCompleted>().length;
    final drain = Stopwatch()..start();
    final drained = await _until(
      () async => await _outboxSize(db) == 0 && started() == completed(),
      limit: const Duration(seconds: 20),
    );
    drain.stop();
    // A push that comes late — or twice — shows up within this.
    await Future<void>.delayed(debounce + const Duration(milliseconds: 300));

    final sent = [
      for (final ops in server.pushes)
        for (final op in ops) op,
    ];
    final sentOpIds = [for (final op in sent) op.opId];
    final enqueueRuns = events
        .whereType<SyncRunStarted>()
        .where((event) => event.trigger == SyncTrigger.enqueue)
        .length;
    final outbox = await _outboxSize(db);
    final stuck = await engine.getStuckOperations();
    final failures = <SyncEvent>[
      ...events.whereType<SyncErrorEvent>(),
      ...events.whereType<OperationFailedEvent>(),
    ];
    final evidence =
        'debounce ${debounce.inMilliseconds} ms; 500 writes in '
        '${burst.elapsedMilliseconds} ms; '
        '${drained ? 'outbox empty and every run over '
                  '${drain.elapsedMilliseconds} ms after the last write' : 'outbox NOT empty 20 s after the last write'}; '
        '${server.pushes.length} push calls of '
        '${[for (final ops in server.pushes) ops.length]} ops; '
        'runs: $enqueueRuns started by a write, ${started()} in all, '
        '${completed()} completed; ops sent ${sentOpIds.length} '
        '(${sentOpIds.toSet().length} distinct op ids, '
        '${{for (final op in sent) op.id}.length} distinct rows); '
        'outbox $outbox, stuck ${stuck.length}, failures ${failures.length}';
    _report(id, evidence);

    expect(sentOpIds, hasLength(500), reason: evidence);
    expect(sentOpIds.toSet(), opIds.toSet(), reason: evidence);
    expect({for (final op in sent) op.id}, rowIds, reason: evidence);
    expect(outbox, 0, reason: evidence);
    expect(stuck, isEmpty, reason: evidence);
    expect(failures, isEmpty, reason: evidence);
    expect(enqueueRuns, lessThanOrEqualTo(25), reason: evidence);
  }

  test(
    'SP6 a burst of 500 writes within a second, push-on-change on (default '
    'debounce): every op reaches the server exactly once, in a few runs',
    () => burstOfWrites('SP6', const SyncConfig().enqueuePushDebounce),
    timeout: const Timeout(Duration(minutes: 2)),
  );

  test(
    'SP6 a burst of 500 writes, push-on-change on with a debounce of 1 ms '
    '(pushes overlap the burst): every op reaches the server exactly once',
    () => burstOfWrites('SP6/1ms', const Duration(milliseconds: 1)),
    timeout: const Timeout(Duration(minutes: 2)),
  );

  test(
    'SP6 a burst of writes 2 ms apart for 2 s with a max wait of 500 ms '
    '(enqueuePushMaxWait, the default debounce): pushes go out while it '
    'lasts, at most 500 ms apart, and no write waits longer for its push',
    () async {
      const maxWait = Duration(milliseconds: 500);
      // What a timer is late by: the writes and the pushes on the same event
      // loop, a busy machine. The bound is the max wait; this is the slack
      // of its measurement.
      const slack = Duration(milliseconds: 100);
      final db = _database();
      final server = _FastServer();
      final engine = _engine(
        db,
        server,
        config: const SyncConfig(
          pushOnEnqueue: true,
          enqueuePushMaxWait: maxWait,
        ),
      );
      await _fullResyncDone(db);
      final events = _events(engine);
      final writer = db.syncWriter().forTable(_items(db));
      final clock = Stopwatch();
      final writtenAt = <String, Duration>{};
      final pushedAt = <Duration>[];
      var longestWait = Duration.zero;
      server.onPush = (ops) async {
        final now = clock.elapsed;
        pushedAt.add(now);
        for (final op in ops) {
          final wait = now - writtenAt[op.opId]!;
          if (wait > longestWait) longestWait = wait;
        }
      };

      clock.start();
      var writes = 0;
      while (clock.elapsed < const Duration(seconds: 2)) {
        final opId = 'op-$writes';
        writtenAt[opId] = clock.elapsed;
        await writer.insertAndEnqueue(
          TestItem(
            id: 'row-$writes',
            name: 'write $writes',
            updatedAt: DateTime.utc(2026, 5, 1),
          ),
          opId: opId,
        );
        writes++;
        final ahead = Duration(milliseconds: 2 * writes) - clock.elapsed;
        await Future<void>.delayed(
          ahead > Duration.zero ? ahead : Duration.zero,
        );
      }
      final burst = clock.elapsed;

      int started() => events.whereType<SyncRunStarted>().length;
      int completed() => events.whereType<SyncCompleted>().length;
      final drained = await _until(
        () async => await _outboxSize(db) == 0 && started() == completed(),
        limit: const Duration(seconds: 20),
      );

      final sent = [
        for (final ops in server.pushes)
          for (final op in ops) op.opId,
      ];
      final gaps = [
        pushedAt.first,
        for (var i = 1; i < pushedAt.length; i++) pushedAt[i] - pushedAt[i - 1],
      ];
      final duringBurst = pushedAt.where((at) => at <= burst).length;
      final longestGap = gaps.reduce((a, b) => a > b ? a : b);
      final evidence =
          '$writes writes in ${burst.inMilliseconds} ms; '
          '${server.pushes.length} push calls at '
          '${[for (final at in pushedAt) at.inMilliseconds]} ms '
          '($duringBurst while the writes went on), the first '
          '${pushedAt.first.inMilliseconds} ms after the first write, at most '
          '${longestGap.inMilliseconds} ms apart; longest wait of a write for '
          'its push ${longestWait.inMilliseconds} ms; ops sent ${sent.length} '
          '(${sent.toSet().length} distinct); '
          '${drained ? 'outbox empty' : 'outbox NOT empty'}';
      _report('SP6/maxWait', evidence);

      expect(sent.toSet(), writtenAt.keys.toSet(), reason: evidence);
      expect(sent, hasLength(writes), reason: evidence);
      expect(drained, isTrue, reason: evidence);
      expect(longestGap, lessThanOrEqualTo(maxWait + slack), reason: evidence);
      expect(longestWait, lessThanOrEqualTo(maxWait + slack), reason: evidence);
      expect(duringBurst, greaterThanOrEqualTo(3), reason: evidence);
    },
    timeout: const Timeout(Duration(minutes: 2)),
  );

  test('SP8 an automatic sync longer than its interval: never two pulls of '
      'one kind at once, no more pulls than ticks', () async {
    final db = _database();
    final server = _FastServer(pullDelay: const Duration(milliseconds: 350))
      ..write(_itemKind, {'id': 'a', 'name': 'on the server'});
    final engine = _engine(db, server);
    await _fullResyncDone(db);
    final events = _events(engine);

    final running = Stopwatch()..start();
    engine.startAuto(interval: const Duration(milliseconds: 100));
    await Future<void>.delayed(const Duration(milliseconds: 1200));
    engine.stopAuto();
    running.stop();
    int started() => events.whereType<SyncRunStarted>().length;
    int ended() =>
        events.whereType<SyncCompleted>().length +
        events.whereType<SyncErrorEvent>().length;
    final settled = await _until(
      () => server.pullsInFlight == 0 && started() == ended(),
      limit: const Duration(seconds: 5),
    );

    final ticks = running.elapsedMilliseconds ~/ 100;
    final pulls = server.calls.where((call) => call.startsWith('pull')).length;
    final autoRuns = events
        .whereType<SyncRunStarted>()
        .where((event) => event.trigger == SyncTrigger.auto)
        .length;
    final errors = events.whereType<SyncErrorEvent>().toList();
    final evidence =
        'auto sync every 100 ms for ${running.elapsedMilliseconds} ms: '
        '$ticks ticks; ${started()} runs started ($autoRuns auto), '
        '${events.whereType<SyncCompleted>().length} completed; $pulls pull '
        'calls of 350 ms, at most ${server.maxPullsInFlight} of one kind at '
        'once; ${errors.length} error events'
        '${errors.isEmpty ? '' : ' (${_short(errors.first)})'}; '
        'settled after stopAuto: $settled';
    _report('SP8', evidence);

    expect(server.maxPullsInFlight, 1, reason: evidence);
    expect(pulls, lessThanOrEqualTo(ticks), reason: evidence);
    expect(pulls, greaterThanOrEqualTo(2), reason: evidence);
    expect(errors, isEmpty, reason: evidence);
    expect(settled, isTrue, reason: evidence);
  });

  test('SP10 10 000 queued ops of 10 000 rows drain in one sync(), in queue '
      'order, a page per push call', () async {
    final db = _database();
    final server = _FastServer();
    final engine = _engine(db, server);
    await _fullResyncDone(db);
    final queued = await _queueUpserts(db, 10000);

    final watch = Stopwatch()..start();
    final stats = await engine.sync();
    watch.stop();

    final sent = [
      for (final ops in server.pushes)
        for (final op in ops) op.opId,
    ];
    final outbox = await _outboxSize(db);
    final calls = (queued.length / _pageSize).ceil();
    var inOrder = sent.length == queued.length;
    for (var i = 0; inOrder && i < sent.length; i++) {
      inOrder = sent[i] == queued[i];
    }
    final evidence =
        'pageSize $_pageSize; ${server.pushes.length} push calls '
        '(expected $calls) of '
        '${{for (final ops in server.pushes) ops.length}} ops; '
        '${sent.length} ops sent (${sent.toSet().length} distinct), in '
        'queue order: $inOrder; stats pushed ${stats.pushed}, pulled '
        '${stats.pulled}, errors ${stats.errors}; outbox $outbox; '
        'sync took ${watch.elapsedMilliseconds} ms';
    _report('SP10', evidence);

    expect(server.pushes, hasLength(calls), reason: evidence);
    expect(sent, queued, reason: evidence);
    expect(outbox, 0, reason: evidence);
    expect(
      watch.elapsed,
      lessThan(const Duration(seconds: 120)),
      reason: evidence,
    );
  }, timeout: const Timeout(Duration(minutes: 4)));

  test('SP11 600 queued ops of one row at the head of the queue do not hold '
      'back the row queued after them', () async {
    final db = _database();
    final server = _FastServer();
    final engine = _engine(db, server);
    final at = DateTime.utc(2026, 5, 1, 11);
    Map<String, Object?> row(String id, String name) => {
      'id': id,
      'name': name,
      'updated_at': at.toIso8601String(),
    };
    // `coalesce: false` semantics: an operation of its own per edit.
    await db.transaction(() async {
      for (var i = 0; i < 600; i++) {
        await db.enqueue(
          UpsertOp(
            opId: 'x-${'$i'.padLeft(3, '0')}',
            kind: _itemKind,
            id: 'x',
            localTimestamp: at,
            payloadJson: row('x', 'x edit $i'),
          ),
        );
      }
      await db.enqueue(
        UpsertOp(
          opId: 'y-000',
          kind: _itemKind,
          id: 'y',
          localTimestamp: at,
          payloadJson: row('y', 'y edit'),
        ),
      );
    });

    final watch = Stopwatch()..start();
    final stats = await engine.sync(pullKinds: const {});
    watch.stop();

    final yCall = server.pushes.indexWhere(
      (ops) => ops.any((op) => op.id == 'y'),
    );
    final xSent = [
      for (final ops in server.pushes)
        for (final op in ops)
          if (op.id == 'x') op.opId,
    ];
    final xInOrder = [...xSent]..sort();
    final evidence =
        'y went out in push call #${yCall + 1} (index $yCall) of '
        '${server.pushes.length}; the calls before it carried '
        '${{for (final ops in server.pushes.take(math.max(yCall, 0))) ops.length}} '
        'op each; x: ${xSent.length} ops sent, one per call, in queue '
        'order: ${xSent.join() == xInOrder.join()}; stats pushed '
        '${stats.pushed}; outbox ${await _outboxSize(db)}; sync took '
        '${watch.elapsedMilliseconds} ms';
    _report('SP11', evidence);

    expect(yCall, 0, reason: evidence);
    // The ops of one row still go one at a time, in the order queued.
    expect(xSent, hasLength(600), reason: evidence);
    expect(xSent, xInOrder, reason: evidence);
    expect(
      server.pushes.every((ops) => ops.where((op) => op.id == 'x').length <= 1),
      isTrue,
      reason: evidence,
    );
    expect(await _outboxSize(db), 0, reason: evidence);
  }, timeout: const Timeout(Duration(minutes: 3)));

  // ---------------------------------------------------------------------
  // MD — a device away for a long time
  // ---------------------------------------------------------------------

  test('MD3 offline for a week with 10 000 queued ops: one sync sends every '
      'op once, before the full resync resets the cursors', () async {
    final db = _database();
    final clock = _Clock(DateTime.utc(2026, 5, 1, 12));
    final server = _FastServer()
      ..write(_itemKind, {'id': 'seen', 'name': 'on the server before'});
    final engine = _engine(db, server, config: SyncConfig(clock: clock.call));

    await engine.sync(); // The database's first full resync, at T.
    final cursorBefore = (await db.getCursor(_itemKind))!;
    clock.now = clock.now.add(const Duration(days: 7, hours: 1));
    final queued = await _queueUpserts(db, 10000);
    final events = _events(engine);
    final cursorsAtPush = <Cursor?>[];
    final markedAtPush = <bool>[];
    server.onPush = (_) async {
      cursorsAtPush.add(await db.getCursor(_itemKind));
      markedAtPush.add(
        await db.getCursor(CursorKinds.fullResyncInProgress) != null,
      );
    };
    final callsBefore = server.calls.length;
    final pullsBefore = server.pulls.length;
    final pushesBefore = server.pushes.length;

    final watch = Stopwatch()..start();
    final stats = await engine.sync();
    watch.stop();

    final calls = server.calls.skip(callsBefore).toList();
    final firstPull = calls.indexWhere((call) => call.startsWith('pull'));
    final lastPush = calls.lastIndexOf('push');
    final sent = [
      for (final ops in server.pushes.skip(pushesBefore))
        for (final op in ops) op.opId,
    ];
    final resyncs = events.whereType<FullResyncStarted>().toList();
    final failed = events.whereType<OperationFailedEvent>().length;
    final stuck = await engine.getStuckOperations();
    final outbox = await _outboxSize(db);
    final pullsOfThisSync = server.pulls.skip(pullsBefore).toList();
    final firstPullSince = pullsOfThisSync.isEmpty
        ? null
        : pullsOfThisSync.first.since;
    final cursorKeptAtPush = cursorsAtPush.every(
      (cursor) =>
          cursor != null &&
          cursor.ts.isAtSameMomentAs(cursorBefore.ts) &&
          cursor.lastId == cursorBefore.lastId,
    );
    final lastResync = await db.getCursor(CursorKinds.fullResync);
    final evidence =
        'full resyncs started: ${resyncs.length} '
        '(${resyncs.map((event) => event.reason.name).join(', ')}); '
        '${sent.length} ops sent (${sent.toSet().length} distinct) in '
        '${server.pushes.length - pushesBefore} push calls; last push is '
        'call #${lastPush + 1}, first pull call #${firstPull + 1} of '
        '${calls.length}; cursor at every push still '
        '${cursorBefore.ts.toIso8601String()} / ${cursorBefore.lastId}: '
        '$cursorKeptAtPush; resync marked in progress at a push: '
        '${markedAtPush.contains(true)}; first pull from '
        '${firstPullSince?.toIso8601String()}; pulled ${stats.pulled} in '
        '${pullsOfThisSync.length} pages; failed ops $failed, stuck '
        '${stuck.length}; outbox $outbox; last full resync recorded at '
        '${lastResync?.ts.toIso8601String()}; sync took '
        '${watch.elapsedMilliseconds} ms';
    _report('MD3', evidence);

    expect(resyncs, hasLength(1), reason: evidence);
    expect(sent, queued, reason: evidence);
    expect(lastPush, lessThan(firstPull), reason: evidence);
    expect(cursorKeptAtPush, isTrue, reason: evidence);
    expect(markedAtPush, everyElement(isFalse), reason: evidence);
    expect(
      firstPullSince,
      DateTime.fromMillisecondsSinceEpoch(0, isUtc: true),
      reason: evidence,
    );
    expect(failed, 0, reason: evidence);
    expect(stuck, isEmpty, reason: evidence);
    expect(outbox, 0, reason: evidence);
  }, timeout: const Timeout(Duration(minutes: 4)));

  // ---------------------------------------------------------------------
  // CK — clocks and versions
  // ---------------------------------------------------------------------

  test('CK4 the clock a year ahead for one sync, then back: the periodic '
      'full resync is due again a week later', () async {
    final db = _database();
    final start = DateTime.utc(2026, 5, 1, 12);
    final clock = _Clock(start);
    final server = _FastServer();
    final engine = _engine(db, server, config: SyncConfig(clock: clock.call));
    final events = _events(engine);
    final steps = <String>[];

    Future<int> syncAt(String label, Duration offset) async {
      clock.now = start.add(offset);
      final before = events.whereType<FullResyncStarted>().length;
      await engine.sync();
      final resyncs = events
          .whereType<FullResyncStarted>()
          .skip(before)
          .toList();
      final recorded = await db.getCursor(CursorKinds.fullResync);
      steps.add(
        '$label: ${resyncs.length} full resync'
        '${resyncs.isEmpty ? '' : ' (${resyncs.map((e) => e.reason.name).join(', ')})'}'
        ', last one recorded at ${recorded?.ts.toIso8601String()}',
      );
      return resyncs.length;
    }

    await syncAt('T', Duration.zero);
    await syncAt('T+365d', const Duration(days: 365));
    await syncAt('T+1d (clock set back)', const Duration(days: 1));
    final atEightDays = await syncAt('T+8d', const Duration(days: 8));
    final evidence =
        'fullResyncInterval '
        '${const SyncConfig().fullResyncInterval.inDays} days; '
        '${steps.join('; ')}';
    _report('CK4', evidence);

    expect(atEightDays, 1, reason: evidence);
  });

  test('CK4 the clock eight days ahead for one sync, then on time again: no '
      'full resync then, as the demo\'s experiment 17 has it, and the next '
      'one a week after the clock was set back', () async {
    final db = _database();
    final start = DateTime.utc(2026, 5, 1, 12);
    final clock = _Clock(start);
    final engine = _engine(
      db,
      _FastServer(),
      config: SyncConfig(clock: clock.call),
    );
    final events = _events(engine);
    final interval = const SyncConfig().fullResyncInterval;
    final counts = <int>[];
    final ahead = interval + const Duration(days: 1);
    for (final offset in [Duration.zero, ahead, Duration.zero, interval]) {
      clock.now = start.add(offset);
      final before = events.whereType<FullResyncStarted>().length;
      await engine.sync();
      counts.add(events.whereType<FullResyncStarted>().length - before);
    }
    final evidence =
        'full resyncs at T, T+${ahead.inDays}d, T (clock back), '
        'T+${interval.inDays}d: $counts';
    _report('CK4/boundary', evidence);

    // The first sync of the database; the clock eight days ahead: due; back
    // on time, the stamp ahead of the clock counts as done now: not due; a
    // week after that: due.
    expect(counts, [1, 1, 0, 1], reason: evidence);
  });

  test(
    'CK10 a server that keeps nanoseconds: an edit of a pulled row is '
    'not a conflict, and a sync with no change pulls nothing',
    () async {
      final db = _database();
      final server = _NanosecondServer();
      final original = server.write('r', {'name': 'from the server'});
      final originalVersion = original['updated_at'];
      final engine = _engine(db, server);
      final writer = db.syncWriter().forTable(_items(db));

      final first = await engine.sync();
      final idle = await engine.sync();
      final pulledRow = await _local(db, 'r');
      await writer.replaceAndEnqueue(
        TestItem(
          id: 'r',
          name: 'edited here',
          updatedAt: DateTime.now().toUtc(),
        ),
        baseUpdatedAt: pulledRow.updatedAt,
        changedFields: {'name'},
      );
      final edit = await engine.sync();
      final afterEdit = await engine.sync();
      final evidence =
          'server version $originalVersion; first sync pulled ${first.pulled}; '
          'a sync with no change pulled ${idle.pulled}; the local row holds '
          '${pulledRow.updatedAt.toIso8601String()}; bases sent '
          '${server.basesSent}; the edit\'s sync: conflicts ${edit.conflicts} '
          '(resolved ${edit.conflictsResolved}), pushed ${edit.pushed}, pulled '
          '${edit.pulled}; the next sync with no change pulled '
          '${afterEdit.pulled}; server row now ${server.rows['r']!['name']} at '
          '${server.rows['r']!['updated_at']}; rows per pull ${server.pulled}';
      _report('CK10', evidence);

      expect(edit.conflicts, 0, reason: evidence);
      expect(idle.pulled, 0, reason: evidence);
      expect(afterEdit.pulled, 0, reason: evidence);
    },
    skip:
        'Finding CK10 (.claude/reviews/2026-10-02/edge_cases.md): every '
        'edit of a row with a nanosecond version is a conflict (base '
        '…:01.123456Z against …:01.123456796Z), and every sync pulls '
        'the last row again',
  );

  test(
    'CK11 a server with second precision: an edit based on a version '
    'another device changed within the same second is a conflict',
    () async {
      _twoDevices();
      final server = _SecondPrecisionServer(
        DateTime.utc(2026, 5, 1, 12, 0, 0, 100),
      );
      final dbA = _database();
      final dbB = _database();
      final a = _engine(dbA, server);
      final b = _engine(dbB, server);
      final writerA = dbA.syncWriter().forTable(_items(dbA));
      final writerB = dbB.syncWriter().forTable(_items(dbB));

      await writerA.insertAndEnqueue(
        TestItem(id: 'r', name: 'created on A', updatedAt: DateTime.now()),
      );
      await a.sync();
      await b.sync();
      final onB = await _local(dbB, 'r');

      server.wallClock = DateTime.utc(2026, 5, 1, 12, 0, 0, 400);
      final onA = await _local(dbA, 'r');
      await writerA.replaceAndEnqueue(
        TestItem(id: 'r', name: 'edited on A', updatedAt: DateTime.now()),
        baseUpdatedAt: onA.updatedAt,
        changedFields: {'name'},
      );
      final statsA = await a.sync();
      final afterA = Map.of(server.rows['r']!);

      server.wallClock = DateTime.utc(2026, 5, 1, 12, 0, 0, 800);
      await writerB.replaceAndEnqueue(
        TestItem(id: 'r', name: 'edited on B', updatedAt: DateTime.now()),
        baseUpdatedAt: onB.updatedAt,
        changedFields: {'name'},
      );
      final statsB = await b.sync();
      final evidence =
          'B pulled r at ${onB.updatedAt.toIso8601String()}; A\'s edit '
          '(pushed ${statsA.pushed}, conflicts ${statsA.conflicts}) left '
          '${afterA['name']} at ${afterA['updated_at']}; B\'s edit based on '
          '${onB.updatedAt.toIso8601String()}: pushed ${statsB.pushed}, '
          'conflicts ${statsB.conflicts}; the server ends with '
          '"${server.rows['r']!['name']}" at ${server.rows['r']!['updated_at']} '
          '(server conflicts ${server.conflicts})';
      _report('CK11', evidence);

      expect(statsB.conflicts, 1, reason: evidence);
      expect(server.rows['r']!['name'], isNot('edited on B'), reason: evidence);
    },
    skip:
        'Finding CK11 (.claude/reviews/2026-10-02/edge_cases.md): the '
        'edit of B is accepted over the edit A made in the same second '
        '(one version for both): the server ends with B\'s name, 0 '
        'conflicts',
  );

  test(
    'CK11 (pull side) a server with second precision: a second write of '
    'a row within the same second reaches the other device',
    () async {
      _twoDevices();
      final server = _SecondPrecisionServer(
        DateTime.utc(2026, 5, 1, 12, 0, 0, 100),
      );
      final dbA = _database();
      final dbB = _database();
      final a = _engine(dbA, server);
      final b = _engine(dbB, server);
      final writerA = dbA.syncWriter().forTable(_items(dbA));

      await writerA.insertAndEnqueue(
        TestItem(id: 'r', name: 'created on A', updatedAt: DateTime.now()),
      );
      await a.sync();
      await b.sync();

      server.wallClock = DateTime.utc(2026, 5, 1, 12, 0, 0, 400);
      final onA = await _local(dbA, 'r');
      await writerA.replaceAndEnqueue(
        TestItem(id: 'r', name: 'edited on A', updatedAt: DateTime.now()),
        baseUpdatedAt: onA.updatedAt,
        changedFields: {'name'},
      );
      await a.sync();
      final statsB = await b.sync();
      final onB = await _local(dbB, 'r');
      final cursorB = await dbB.getCursor(_itemKind);
      final evidence =
          'the server has "${server.rows['r']!['name']}" at '
          '${server.rows['r']!['updated_at']}; B\'s cursor '
          '${cursorB?.ts.toIso8601String()} / ${cursorB?.lastId}; B\'s sync '
          'pulled ${statsB.pulled}; B shows "${onB.name}"';
      _report('CK11/pull', evidence);

      expect(onB.name, 'edited on A', reason: evidence);
    },
    skip:
        'Finding CK11 (.claude/reviews/2026-10-02/edge_cases.md): the '
        'second write of A in the same second keeps the version the '
        'cursor of B is at: B pulls 0 rows and keeps the created name',
  );

  // ---------------------------------------------------------------------
  // CC — concurrency
  // ---------------------------------------------------------------------

  test('CC8 two runs of different kinds at the same time, one fails: the '
      'other reports no error', () async {
    final db = _database();
    final server = _FastServer()
      ..pullDelays[_cardKind] = const Duration(milliseconds: 50)
      ..pullDelays[_itemKind] = const Duration(milliseconds: 200)
      ..pullFailures[_cardKind] = TransportException.httpError(503)
      ..write(_itemKind, {'id': 'b-1', 'name': 'an item'});
    final engine = _engine(db, server, tables: [_cards(db), _items(db)]);
    await _fullResyncDone(db);
    final events = _events(engine);

    final runA = engine.syncRun(pullKinds: {_cardKind}, pushKinds: const {});
    final failureA = runA.then<Object?>(
      (_) => null,
      onError: (Object error) => error,
    );
    final runB = engine.syncRun(pullKinds: {_itemKind}, pushKinds: const {});
    final resultB = await runB;
    final errorA = await failureA;
    final firstErrorB = resultB.firstError;
    final evidence =
        'A (card) threw: ${_short(errorA)}; B (test_item) pulled '
        '${resultB.pull.pulled}, errors ${resultB.stats.errors}, firstError '
        '${firstErrorB == null ? 'null' : '${firstErrorB.category.name} '
                  '${firstErrorB.statusCode}: ${firstErrorB.message}'}, '
        'hadErrors ${resultB.hadErrors}; error events: '
        '${[for (final e in events.whereType<SyncErrorEvent>()) '${e.kind} run #${e.runId} ${e.errorInfo.statusCode}']}; '
        'runs: ${[for (final e in events.whereType<SyncRunStarted>()) '#${e.runId} ${e.kinds}']}';
    _report('CC8', evidence);

    expect(errorA, isA<TransportException>(), reason: evidence);
    expect(resultB.pull.pulled, 1, reason: evidence);
    expect(firstErrorB, isNull, reason: evidence);
    expect(resultB.hadErrors, isFalse, reason: evidence);
  });

  // ---------------------------------------------------------------------
  // SZ — sizes
  // ---------------------------------------------------------------------

  test('SZ2 100 000 rows of one kind arrive in one sync(), each stored once, '
      'the cursor at the last one', () async {
    const total = 100000;
    final db = _database();
    final server = _FastServer();
    final seeding = Stopwatch()..start();
    for (var i = 0; i < total; i++) {
      server.write(_itemKind, {
        'id': 'r${'$i'.padLeft(6, '0')}',
        'name': 'row $i',
      });
    }
    seeding.stop();
    final engine = _engine(db, server);

    final watch = Stopwatch()..start();
    final stats = await engine.sync();
    watch.stop();

    final stored = await _count(db, 'test_items');
    final cursor = await db.getCursor(_itemKind);
    final (lastVersion, lastId) = server.lastOf(_itemKind);
    final full = (total / _pageSize).ceil();
    final pulls = server.pulls.length;
    final evidence =
        '$total rows, pageSize $_pageSize: $pulls pull calls (ceil = $full, '
        'the last one returned ${server.pulls.last.rows} rows); pulled '
        '${stats.pulled}, stored $stored, errors ${stats.errors}; cursor '
        '${cursor?.ts.toIso8601String()} / ${cursor?.lastId}, the last '
        'row ${lastVersion.toIso8601String()} / $lastId; sync took '
        '${watch.elapsedMilliseconds} ms (server seeded in '
        '${seeding.elapsedMilliseconds} ms)';
    _report('SZ2', evidence);

    expect(stored, total, reason: evidence);
    expect(stats.pulled, total, reason: evidence);
    expect(pulls, inInclusiveRange(full, full + 1), reason: evidence);
    expect(cursor?.lastId, lastId, reason: evidence);
    expect(cursor?.ts, lastVersion, reason: evidence);
    expect(
      watch.elapsed,
      lessThan(const Duration(seconds: 90)),
      reason: evidence,
    );
  }, timeout: const Timeout(Duration(minutes: 4)));

  test('SZ6 a row of 500 fields, 250 changed on each side: the changed '
      'fields and the merge are right, and fast', () {
    final base = <String, Object?>{
      'id': 'wide',
      'updated_at': '2026-05-01T12:00:00.000Z',
      for (var i = 0; i < 500; i++) 'f$i': 'base $i',
    };
    final local = {...base, for (var i = 0; i < 250; i++) 'f$i': 'local $i'};
    final server = {
      ...base,
      'updated_at': '2026-05-01T12:00:01.000Z',
      for (var i = 250; i < 500; i++) 'f$i': 'server $i',
    };
    final mine = {for (var i = 0; i < 250; i++) 'f$i'};

    final diffWatch = Stopwatch()..start();
    final changed = ChangedFieldsDiff.diffMaps(base, local);
    diffWatch.stop();
    final mergeWatch = Stopwatch()..start();
    final merged = ConflictUtils.preservingMerge(
      local,
      server,
      changedFields: changed,
    );
    mergeWatch.stop();
    final repeated = Stopwatch()..start();
    for (var i = 0; i < 100; i++) {
      ConflictUtils.preservingMerge(
        local,
        server,
        changedFields: ChangedFieldsDiff.diffMaps(base, local),
      );
    }
    repeated.stop();

    final expected = {...server, for (final field in mine) field: local[field]};
    final wrong = [
      for (final MapEntry(:key, :value) in expected.entries)
        if (merged.data[key] != value) key,
    ];
    final evidence =
        'changed fields ${changed.length} (the 250 local ones: '
        '${changed.length == mine.length && changed.containsAll(mine)}); '
        'merge: ${merged.data.length} fields, ${wrong.length} wrong'
        '${wrong.isEmpty ? '' : ' (${wrong.take(5).join(', ')}…)'}, '
        'localFields ${merged.localFields.length}, serverFields '
        '${merged.serverFields.length}; first diff '
        '${diffWatch.elapsedMicroseconds} µs, first merge '
        '${mergeWatch.elapsedMicroseconds} µs, diff + merge averaged over '
        '100 runs ${repeated.elapsedMicroseconds ~/ 100} µs';
    _report('SZ6', evidence);

    expect(changed, mine, reason: evidence);
    expect(merged.data, expected, reason: evidence);
    expect(merged.localFields, mine, reason: evidence);
    expect(
      diffWatch.elapsed + mergeWatch.elapsed,
      lessThan(const Duration(milliseconds: 200)),
      reason: evidence,
    );
  });

  // ---------------------------------------------------------------------
  // FA — failures
  // ---------------------------------------------------------------------

  /// FA11: kind `card` is pulled first and the server answers it `404`;
  /// kind `test_item` has rows.
  Future<void> kindTheServerDoesNotHave(
    String id, {
    required bool firstSync,
  }) async {
    final db = _database();
    final server = _FastServer()
      ..pullFailures[_cardKind] = TransportException.httpError(404)
      ..write(_itemKind, {'id': 'b-1', 'name': 'first'})
      ..write(_itemKind, {'id': 'b-2', 'name': 'second'});
    final engine = _engine(db, server, tables: [_cards(db), _items(db)]);
    if (!firstSync) await _fullResyncDone(db);
    final events = _events(engine);

    final (firstStats, firstError) = await _syncCatching(engine);
    final itemsAfterFirst = await _count(db, 'test_items');
    final cursorAfterFirst = await db.getCursor(_itemKind);
    final markedAfterFirst =
        await db.getCursor(CursorKinds.fullResyncInProgress) != null;
    final errorEvents = [
      for (final e in events.whereType<SyncErrorEvent>())
        '${e.phase.name} ${e.kind} ${e.errorInfo.statusCode}',
    ];
    server.write(_itemKind, {'id': 'b-3', 'name': 'third'});
    final pullsBefore = server.pulls.length;
    final (secondStats, secondError) = await _syncCatching(engine);
    final itemsAfterSecond = await _count(db, 'test_items');
    final secondItemPulls = [
      for (final pull in server.pulls.skip(pullsBefore))
        if (pull.kind == _itemKind) pull.afterId,
    ];
    final evidence =
        '${firstSync ? 'the database\'s first sync (a full resync)' : 'an incremental sync'}: '
        'pull calls ${server.calls}; first sync '
        '${firstError == null ? 'returned (pulled ${firstStats?.pulled})' : 'threw ${firstError.runtimeType}: ${_short(firstError)}'}; '
        'error events $errorEvents; items stored $itemsAfterFirst of 2, '
        'test_item cursor ${cursorAfterFirst?.lastId}; full resync marked '
        'in progress after it: $markedAfterFirst; second sync '
        '${secondError == null ? 'returned (pulled ${secondStats?.pulled})' : 'threw ${_short(secondError)}'}, '
        'its pulls of test_item after $secondItemPulls; items stored '
        '$itemsAfterSecond of 3';
    _report(id, evidence);

    expect(itemsAfterFirst, 2, reason: evidence);
    expect(cursorAfterFirst?.lastId, 'b-2', reason: evidence);
    expect(
      firstError != null || errorEvents.any((e) => e.contains(_cardKind)),
      isTrue,
      reason: evidence,
    );
    expect(itemsAfterSecond, 3, reason: evidence);
    if (firstSync) {
      // The failure is reported once, with its kind, and the sync throws it
      // once every kind had its turn.
      expect(firstError, isA<TransportException>(), reason: evidence);
      expect(errorEvents, ['pull card 404'], reason: evidence);
      // The kind that failed resumes with the next sync; the one that
      // arrived is not pulled from zero again.
      expect(markedAfterFirst, isTrue, reason: evidence);
      expect(secondItemPulls.first, 'b-2', reason: evidence);

      // The day the server has the kind, the resync is done.
      server.pullFailures.remove(_cardKind);
      server.write(_cardKind, {'id': 'k-1', 'title': 'a card', 'body': ''});
      final (_, thirdError) = await _syncCatching(engine);
      final cards = await _count(db, 'cards');
      final marked = await db.getCursor(CursorKinds.fullResyncInProgress);
      final done = await db.getCursor(CursorKinds.fullResync);
      final then =
          'the server has card: the sync '
          '${thirdError == null ? 'returned' : 'threw ${_short(thirdError)}'}, '
          'cards stored $cards, marked in progress ${marked != null}, last '
          'full resync ${done?.ts.toIso8601String()}';
      _report('$id/then', then);
      expect(thirdError, isNull, reason: then);
      expect(cards, 1, reason: then);
      expect(marked, isNull, reason: then);
      expect(done, isNotNull, reason: then);
    }
  }

  test(
    'FA11 a kind the server does not have (404 on its pull): the other kind '
    'still syncs, the failure is reported, the next sync syncs it again',
    () => kindTheServerDoesNotHave('FA11', firstSync: false),
  );

  test(
    'FA11 a kind the server does not have (404), on the database\'s first '
    'sync (a full resync): the other kind still syncs, then and later',
    () => kindTheServerDoesNotHave('FA11/first', firstSync: true),
  );

  test('FA11 a kind the server does not have (404), a week later: the '
      'scheduled full resync still syncs the other kind, and so do the syncs '
      'after it', () async {
    final db = _database();
    final start = DateTime.utc(2026, 5, 1, 12);
    final clock = _Clock(start);
    final server = _FastServer()
      ..pullFailures[_cardKind] = TransportException.httpError(404)
      ..write(_itemKind, {'id': 'b-1', 'name': 'at T'});
    final engine = _engine(
      db,
      server,
      tables: [_cards(db), _items(db)],
      config: SyncConfig(clock: clock.call),
    );
    await _fullResyncDone(db, start);
    final events = _events(engine);
    final steps = <String>[];

    /// A sync at [offset] after T, with a new item on the server; the
    /// items stored after it.
    Future<int> syncAt(String label, Duration offset, String item) async {
      clock.now = start.add(offset);
      if (item != 'b-1') server.write(_itemKind, {'id': item, 'name': label});
      final calls = server.calls.length;
      final resyncs = events.whereType<FullResyncStarted>().length;
      final (_, error) = await _syncCatching(engine);
      final stored = await _count(db, 'test_items');
      steps.add(
        '$label: ${events.whereType<FullResyncStarted>().length - resyncs} '
        'full resync, calls ${server.calls.skip(calls).toList()}, '
        '${error == null ? 'returned' : 'threw ${_short(error)}'}, items '
        'stored $stored',
      );
      return stored;
    }

    final atStart = await syncAt('T', Duration.zero, 'b-1');
    final aWeekLater = await syncAt('T+7d', const Duration(days: 7), 'b-2');
    final later = await syncAt(
      'T+7d+1h',
      const Duration(days: 7, hours: 1),
      'b-3',
    );
    final evidence = steps.join('; ');
    _report('FA11/week', evidence);

    expect(atStart, 1, reason: evidence);
    expect(aWeekLater, 2, reason: evidence);
    expect(later, 3, reason: evidence);
  });

  // ---------------------------------------------------------------------
  // LS — local storage
  // ---------------------------------------------------------------------

  test('LS3 out of disk space: a pull page that does not fit is not stored '
      'half, the cursor stays, and the next sync stores it all', () async {
    final db = _database();
    final server = _FastServer()
      ..write(_itemKind, {'id': 'a-00', 'name': 'small'});
    final engine = _engine(db, server);
    await engine.sync(); // The full resync: one small row, the cursors.
    final rowsBefore = await _count(db, 'test_items');
    final cursorBefore = await db.getCursor(_itemKind);
    final pageSize = await _pragma(db, 'page_size');
    final pages = await _pragma(db, 'page_count');
    final maxPages = await _pragma(db, 'max_page_count = ${pages + 2}');
    for (var i = 1; i <= 50; i++) {
      server.write(_itemKind, {
        'id': 'a-${'$i'.padLeft(2, '0')}',
        'name': 'x' * 4000,
      });
    }
    final events = _events(engine);

    final (full, fullError) = await _syncCatching(engine);
    final rowsOnFullDisk = await _count(db, 'test_items');
    final storedIds = [
      for (final row
          in await db
              .customSelect('SELECT id FROM test_items ORDER BY id')
              .get())
        row.read<String>('id'),
    ];
    final cursorOnFullDisk = await db.getCursor(_itemKind);
    final errorEvents = events.whereType<SyncErrorEvent>().toList();
    await _pragma(db, 'max_page_count = 1073741823');
    final (after, afterError) = await _syncCatching(engine);
    final rowsAfter = await _count(db, 'test_items');
    final evidence =
        'page_size $pageSize, $pages pages used, max_page_count set to '
        '$maxPages; 50 rows of 4 KB pulled: the sync '
        '${fullError == null ? 'returned (pulled ${full?.pulled}, errors ${full?.errors})' : 'threw ${_chain(fullError)}'}; '
        '${errorEvents.length} error events '
        '${[for (final e in errorEvents) '${e.phase.name} ${e.kind}: ${e.error.runtimeType}']}; '
        'rows $rowsBefore -> $rowsOnFullDisk $storedIds; cursor '
        '${cursorBefore?.lastId} -> ${cursorOnFullDisk?.lastId}; with room '
        'again the next sync '
        '${afterError == null ? 'pulled ${after?.pulled}' : 'threw ${_short(afterError)}'} '
        'and the table holds $rowsAfter of 51 rows';
    _report('LS3', evidence);

    expect(fullError, isA<SyncException>(), reason: evidence);
    // What failed, by name — not the COMMIT or the ROLLBACK that found no
    // transaction left to end.
    expect('$fullError', contains('SQLITE_FULL'), reason: evidence);
    expect(rowsOnFullDisk, rowsBefore, reason: evidence);
    expect(cursorOnFullDisk?.lastId, cursorBefore?.lastId, reason: evidence);
    expect(rowsAfter, 51, reason: evidence);
  });

  test('LS3 the other side: a pulled row that breaks a constraint is still '
      'skipped on its own and the rest of its page stored — on a native '
      'database, and behind a drift isolate, whose error is the exception or, '
      'serialized as the web does it, only its text', () async {
    Future<TestDatabase> remote({required bool serialize}) async =>
        TestDatabase(
          await DriftIsolate.inCurrent(
            () => DatabaseConnection(NativeDatabase.memory()),
            serialize: serialize,
          ).connect(singleClientMode: true),
        );
    final shapes = <(String, Future<TestDatabase> Function())>[
      ('native', () async => TestDatabase()),
      ('isolate', () => remote(serialize: false)),
      ('isolate, serialized', () => remote(serialize: true)),
    ];
    for (final (label, open) in shapes) {
      final db = await open();
      final server = _FastServer();
      for (final (id, name) in [
        ('c-1', 'one'),
        ('c-2', 'same'),
        ('c-3', 'same'),
        ('c-4', 'four'),
      ]) {
        server.write(_itemKind, {'id': id, 'name': name});
      }
      final engine = SyncEngine<TestDatabase>(
        db: db,
        transport: server,
        tables: [_items(db)],
      );
      final errors = <SyncErrorEvent>[];
      final subscription = engine.events.listen((event) {
        if (event is SyncErrorEvent) errors.add(event);
      });
      try {
        await db.customStatement(
          'CREATE UNIQUE INDEX test_items_name ON test_items (name)',
        );
        final (stats, error) = await _syncCatching(engine);
        final stored = [
          for (final row
              in await db
                  .customSelect('SELECT id FROM test_items ORDER BY id')
                  .get())
            row.read<String>('id'),
        ];
        final cursor = await db.getCursor(_itemKind);
        final evidence =
            '$label: the sync '
            '${error == null ? 'returned (pulled ${stats?.pulled}, errors ${stats?.errors})' : 'threw ${_short(error)}'}; '
            'stored $stored; cursor ${cursor?.lastId}; error events '
            '${[for (final e in errors) '${e.error.runtimeType}: ${_short(e.error, 120)}']}';
        _report('LS3/constraint', evidence);

        expect(error, isNull, reason: evidence);
        expect(stored, ['c-1', 'c-2', 'c-4'], reason: evidence);
        expect(cursor?.lastId, 'c-4', reason: evidence);
        expect(stats?.errors, 1, reason: evidence);
        expect(errors.single.error, isA<DatabaseException>(), reason: evidence);
      } finally {
        await subscription.cancel();
        engine.dispose();
        await db.close();
      }
    }
  });

  test('LS3 out of disk space: a local write throws and leaves neither the '
      'row nor an operation', () async {
    final db = _database();
    final writer = db.syncWriter().forTable(_items(db));
    await writer.insertAndEnqueue(
      TestItem(id: 'small', name: 'fits', updatedAt: DateTime.utc(2026, 5, 1)),
    );
    final rowsBefore = await _count(db, 'test_items');
    final outboxBefore = await _outboxSize(db);
    final pages = await _pragma(db, 'page_count');
    await _pragma(db, 'max_page_count = $pages');

    Object? error;
    try {
      await writer.insertAndEnqueue(
        TestItem(
          id: 'big',
          name: 'x' * 64000,
          updatedAt: DateTime.utc(2026, 5, 1),
        ),
      );
    } on Object catch (e) {
      error = e;
    }
    final rows = await _count(db, 'test_items');
    final outbox = await _outboxSize(db);
    final evidence =
        'max_page_count $pages; the write '
        '${error == null ? 'returned' : 'threw ${_chain(error)}'}; '
        'rows $rowsBefore -> $rows; outbox $outboxBefore -> $outbox';
    _report('LS3/write', evidence);

    expect(error, isNotNull, reason: evidence);
    expect(rows, rowsBefore, reason: evidence);
    expect(outbox, outboxBefore, reason: evidence);
    // The library's own exception, naming what failed — not drift's
    // CouldNotRollBackException with SQLITE_FULL two causes down (F-19).
    expect(error, isA<DatabaseException>(), reason: evidence);
    expect('$error', contains('SQLITE_FULL'), reason: evidence);
    expect(
      '${(error! as DatabaseException).cause}',
      startsWith('SqliteException(13)'),
      reason: evidence,
    );
  });

  // ---------------------------------------------------------------------
  // PR — protocol
  // ---------------------------------------------------------------------

  test('PR3 versions as epoch numbers: a second sync with no change pulls '
      'nothing, or the pull says it cannot read the version', () async {
    final db = _database();
    final server = _EpochServer()
      ..write('e1', 'one')
      ..write('e2', 'two')
      ..write('e3', 'three');
    final engine = _engine(
      db,
      server,
      tables: [_items(db, fromJson: _itemFromEpochJson)],
    );
    final events = _events(engine);

    final first = await engine.sync();
    final stored = await _count(db, 'test_items');
    final cursor = await db.getCursor(_itemKind);
    final second = await engine.sync();
    final errors = events.whereType<SyncErrorEvent>().toList();
    final evidence =
        'updated_at ${server.rows['e3']!['updated_at']} (an int); first sync '
        'pulled ${first.pulled}, stored $stored, cursor '
        '${cursor == null ? 'none' : '${cursor.ts.toIso8601String()} / ${cursor.lastId}'}; '
        'second sync with no change pulled ${second.pulled}; error events '
        '${errors.length}${errors.isEmpty ? '' : ' (${_short(errors.first)})'}; '
        'rows per pull ${server.pulled}';
    _report('PR3', evidence);

    expect(second.pulled == 0 || errors.isNotEmpty, isTrue, reason: evidence);
  });

  test('PR3 versions as epoch numbers, more rows than a page: every row '
      'arrives', () async {
    final db = _database();
    final server = _EpochServer();
    for (var i = 1; i <= 5; i++) {
      server.write('e$i', 'row $i');
    }
    final engine = _engine(
      db,
      server,
      tables: [_items(db, fromJson: _itemFromEpochJson)],
      config: const SyncConfig(pageSize: 2),
    );
    final events = _events(engine);

    final first = await engine.sync();
    final second = await engine.sync();
    final stored = await _count(db, 'test_items');
    final evidence =
        '5 rows, pageSize 2: first sync pulled ${first.pulled}, second '
        '${second.pulled}; rows per pull ${server.pulled}; stored $stored '
        'of 5; error events ${events.whereType<SyncErrorEvent>().length}';
    _report('PR3/pages', evidence);

    expect(stored, 5, reason: evidence);
  });

  // This test pinned the pull failing on an epoch number with
  // `skipInvalidPulledRows: false` ("Invalid date format 1777636801000").
  // An integer is read as milliseconds since the epoch now: the strict pull
  // stores the rows like any other. A version the engine still cannot read
  // fails it, naming the value: the test after it.
  test('PR3 versions as epoch numbers, skipInvalidPulledRows off: read as '
      'milliseconds since the epoch — every row is stored and the cursor is '
      'on the last one', () async {
    final db = _database();
    final server = _EpochServer()
      ..write('e1', 'one')
      ..write('e2', 'two');
    final engine = _engine(
      db,
      server,
      tables: [_items(db, fromJson: _itemFromEpochJson)],
      config: const SyncConfig(skipInvalidPulledRows: false),
    );

    final (stats, error) = await _syncCatching(engine);
    final stored = await _count(db, 'test_items');
    final cursor = await db.getCursor(_itemKind);
    final version = server.rows['e2']!['updated_at']! as int;
    final evidence =
        'the sync ${error == null ? 'returned (pulled ${stats?.pulled})' : 'threw ${error.runtimeType}: ${_short(error)}'}; '
        'stored $stored; cursor ${cursor?.ts.toIso8601String()} / '
        '${cursor?.lastId} (e2 sent updated_at $version)';
    _report('PR3/strict', evidence);

    expect(error, isNull, reason: evidence);
    expect(stored, 2, reason: evidence);
    expect(cursor?.lastId, 'e2', reason: evidence);
    expect(
      cursor?.ts,
      DateTime.fromMillisecondsSinceEpoch(version, isUtc: true),
      reason: evidence,
    );
  });

  test('PR3 a version the engine cannot read (epoch seconds as a decimal '
      'number), skipInvalidPulledRows off: the pull fails and says which '
      'value it could not read', () async {
    final db = _database();
    final server = _EpochServer(sends: (milliseconds) => milliseconds / 1000)
      ..write('s1', 'one');
    final engine = _engine(
      db,
      server,
      tables: [_items(db, fromJson: _itemFromSecondsJson)],
      config: const SyncConfig(skipInvalidPulledRows: false),
    );

    final (stats, error) = await _syncCatching(engine);
    final stored = await _count(db, 'test_items');
    final cause = error is SyncException ? error.cause : null;
    final version = '${server.rows['s1']!['updated_at']}';
    final evidence =
        'the sync ${error == null ? 'returned (pulled ${stats?.pulled})' : 'threw ${error.runtimeType}: ${_short(error)}'}; '
        'cause: ${cause.runtimeType}: ${_short(cause)} '
        '(${'$cause'.replaceAll('\n', ' ')}); stored $stored';
    _report('PR3/strict/unreadable', evidence);

    expect(error, isA<SyncException>(), reason: evidence);
    expect('$error\n$cause', contains(version), reason: evidence);
    expect(stored, 0, reason: evidence);
  });

  test('PR3 a version the engine cannot read (epoch seconds as a decimal '
      'number): the rows are stored, and the pull says the cursor cannot '
      'move — a ParseException on the run, with its kind and the value', () async {
    final db = _database();
    final server = _EpochServer(sends: (milliseconds) => milliseconds / 1000)
      ..write('s1', 'one')
      ..write('s2', 'two');
    final engine = _engine(
      db,
      server,
      tables: [_items(db, fromJson: _itemFromSecondsJson)],
    );
    final events = _events(engine);

    final run = await engine.syncRun();
    final stored = await _count(db, 'test_items');
    final cursor = await db.getCursor(_itemKind);
    final errors = events.whereType<SyncErrorEvent>().toList();
    final version = '${server.rows['s1']!['updated_at']}';
    final evidence =
        'updated_at $version (a decimal number); the sync pulled '
        '${run.stats.pulled}, errors ${run.stats.errors}, stored $stored, '
        'cursor ${cursor?.lastId ?? 'none'}; firstError '
        '${run.firstError?.category.name}; error events '
        '${[for (final e in errors) '${e.kind} run #${e.runId}: ${_short(e.error, 300)}']}';
    _report('PR3/unreadable', evidence);

    expect(stored, 2, reason: evidence);
    expect(cursor, isNull, reason: evidence);
    expect(errors, hasLength(1), reason: evidence);
    expect(errors.single.error, isA<ParseException>(), reason: evidence);
    expect(errors.single.kind, _itemKind, reason: evidence);
    expect(errors.single.runId, isNotNull, reason: evidence);
    expect('${errors.single.error}', contains(version), reason: evidence);
    expect(run.firstError?.category, SyncErrorCategory.parse, reason: evidence);
  });
}
