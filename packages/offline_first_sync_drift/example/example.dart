// A tour of offline_first_sync_drift that runs as it is, with no server to
// set up: `dart run example/example.dart`.
//
// 1. A drift table with the sync columns, in a database with the sync tables.
// 2. The table registered for sync.
// 3. Writes that reach the table and the outbox in one transaction.
// 4. A server kept in memory, playing the contract a real backend keeps.
// 5. Every sync event, and what each run did.
//
// `example.drift.dart` is drift's output for this file (modular generation,
// see this package's build.yaml). An app needs the same two build options:
// modular generation, and `store_date_time_values_as_text: true` — drift's
// default stores dates as unix seconds, which cuts the milliseconds off the
// server's versions, and then every edit comes back as a conflict.

// ignore_for_file: avoid_print

import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:offline_first_sync_drift/offline_first_sync_drift.dart';

import 'example.drift.dart';

// 1. Model, table, database -------------------------------------------------

/// How someone felt on a day: the row class of [DailyFeelings], and the JSON
/// the server sends and receives (in snake_case).
class DailyFeeling {
  DailyFeeling({
    required this.id,
    required this.updatedAt,
    this.deletedAt,
    this.deletedAtLocal,
    required this.date,
    this.mood,
    this.energy,
    this.notes,
  });

  factory DailyFeeling.fromJson(Map<String, dynamic> json) => DailyFeeling(
    id: json['id'] as String,
    updatedAt: DateTime.parse(json['updated_at'] as String),
    deletedAt: switch (json['deleted_at']) {
      final String at => DateTime.parse(at),
      _ => null,
    },
    date: DateTime.parse(json['date'] as String),
    mood: json['mood'] as int?,
    energy: json['energy'] as int?,
    notes: json['notes'] as String?,
  );

  final String id;
  final DateTime updatedAt;
  final DateTime? deletedAt;

  /// Deleted on this device, not yet on the server. Never sent.
  final DateTime? deletedAtLocal;
  final DateTime date;
  final int? mood;
  final int? energy;
  final String? notes;

  Map<String, dynamic> toJson() => {
    'id': id,
    'updated_at': updatedAt.toUtc().toIso8601String(),
    'deleted_at': deletedAt?.toUtc().toIso8601String(),
    'date': date.toUtc().toIso8601String(),
    'mood': mood,
    'energy': energy,
    'notes': notes,
  };
}

/// [SyncColumns] adds `updated_at`, `deleted_at` and `deleted_at_local`, the
/// columns the engine needs on every synced table.
@UseRowClass(DailyFeeling, generateInsertable: true)
class DailyFeelings extends Table with SyncColumns {
  TextColumn get id => text()();
  DateTimeColumn get date => dateTime()();
  IntColumn get mood => integer().nullable()();
  IntColumn get energy => integer().nullable()();
  TextColumn get notes => text().nullable()();

  @override
  Set<Column> get primaryKey => {id};
}

/// The `include` brings the outbox, its metadata and the pull cursors;
/// [SyncDatabaseMixin] works on them.
@DriftDatabase(
  include: {'package:offline_first_sync_drift/src/sync_tables.drift'},
  tables: [DailyFeelings],
)
class AppDatabase extends $AppDatabase with SyncDatabaseMixin {
  AppDatabase(super.e);

  @override
  int get schemaVersion => 1;
}

Future<void> main() async {
  final server = InMemoryServer();
  final db = AppDatabase(NativeDatabase.memory());

  // 2. Register the table: its kind on the server, its JSON both ways, and
  // where a row keeps its id and its version.
  final feelings = db.dailyFeelings.syncTable(
    kind: 'daily_feeling',
    fromJson: DailyFeeling.fromJson,
    toJson: (feeling) => feeling.toJson(),
    toInsertable: (feeling) => feeling.toInsertable(),
    getId: (feeling) => feeling.id,
    getUpdatedAt: (feeling) => feeling.updatedAt,
  );

  // The default conflict strategy is `autoPreserve`: the fields this device
  // changed win, every other field comes from the server.
  final engine = SyncEngine(db: db, transport: server, tables: [feelings]);
  final events = engine.events.listen((event) => print('  ${describe(event)}'));
  final writer = db.syncWriter().forTable(feelings);
  Future<DailyFeeling> stored(String id) => (db.select(
    db.dailyFeelings,
  )..where((row) => row.id.equals(id))).getSingle();

  // 3. A write goes to the table and to the outbox together. It works
  // offline: nothing leaves the device before a sync.
  print('Write a feeling, then sync:');
  await writer.insertAndEnqueue(
    DailyFeeling(
      id: 'feeling-1',
      updatedAt: DateTime.now().toUtc(),
      date: DateTime.utc(2026, 9, 28),
      mood: 3,
      energy: 5,
      notes: 'Old',
    ),
  );
  report(await engine.syncRun());

  // Another device raises the energy on the server, while this one changes
  // the mood and the notes of the version it has. `replaceAndEnqueueDiff`
  // works out which fields changed (mood, notes) by comparing the JSON.
  print('\nEdit it here while another device edits it too, then sync:');
  server.editedElsewhere('daily_feeling', 'feeling-1', {'energy': 7});
  final before = await stored('feeling-1');
  await writer.replaceAndEnqueueDiff(
    before: before,
    after: DailyFeeling(
      id: before.id,
      updatedAt: DateTime.now().toUtc(),
      date: before.date,
      mood: 5,
      energy: before.energy,
      notes: 'My notes',
    ),
    baseUpdatedAt: before.updatedAt,
  );
  report(await engine.syncRun());
  final merged = server.row('daily_feeling', 'feeling-1')!;
  print(
    '  on the server: mood ${merged['mood']}, energy ${merged['energy']}, '
    'notes "${merged['notes']}"',
  );

  // A delete marks the row here and queues the delete, in one transaction.
  // The server keeps a tombstone, which the other devices pull.
  print('\nDelete it, then sync:');
  final current = await stored('feeling-1');
  await writer.writeAndEnqueueDelete(
    localWrite: () async {
      await (db.update(
        db.dailyFeelings,
      )..where((row) => row.id.equals(current.id))).write(
        DailyFeelingsCompanion(deletedAtLocal: Value(DateTime.now().toUtc())),
      );
    },
    id: current.id,
    baseUpdatedAt: current.updatedAt,
  );
  report(await engine.syncRun());
  final tombstone = server.row('daily_feeling', 'feeling-1')!;
  print('  on the server: deleted at ${tombstone['deleted_at']}');

  await events.cancel();
  engine.dispose();
  await db.close();
}

/// What a run did.
void report(SyncRunResult run) => print(
  '  => pushed ${run.push.pushed}, pulled ${run.pull.pulled}, '
  'conflicts ${run.push.conflicts} (${run.push.conflictsResolved} resolved), '
  'stuck ${run.stuckOpsCount}',
);

// 5. Events -------------------------------------------------------------------

/// One line for each event the engine reports.
///
/// No `default`: [SyncEvent] is sealed, so an event type added in a later
/// version of the package is a compile error here, not a silent gap.
String describe(SyncEvent event) => switch (event) {
  FullResyncStarted(:final reason) => 'full resync started (${reason.name})',
  SyncRunStarted(:final runId, :final trigger) =>
    'run #$runId started (${trigger.name})',
  SyncStarted(:final phase) => '${phase.name} started',
  SyncProgress(:final phase, :final done, :final total) =>
    '${phase.name} progress $done/$total',
  SyncCompleted(:final took) => 'completed in ${took.inMilliseconds} ms',
  SyncErrorEvent(:final phase, :final error) => '${phase.name} failed: $error',
  CacheUpdateEvent(:final kind, :final upserts, :final deletes) =>
    'stored $kind: $upserts upserted, $deletes deleted',
  ConflictDetectedEvent(:final conflict, :final strategy) =>
    'conflict on ${conflict.kind}/${conflict.entityId}, '
        'strategy ${strategy.name}',
  DataMergedEvent(:final localFields, :final serverFields) =>
    'merged: $localFields from here, $serverFields from the server',
  ConflictResolvedEvent(:final conflict) =>
    'conflict on ${conflict.entityId} resolved',
  ConflictUnresolvedEvent(:final conflict, :final reason) =>
    'conflict on ${conflict.entityId} not resolved: $reason',
  OperationPushedEvent(:final operationType, :final kind, :final entityId) =>
    'pushed $operationType $kind/$entityId',
  OperationFailedEvent(:final kind, :final entityId, :final error) =>
    'push of $kind/$entityId failed: $error',
  PullPageProcessedEvent(:final kind, :final pageSize, :final totalDone) =>
    'pulled a page of $pageSize $kind ($totalDone so far)',
  PushBatchProcessedEvent(
    :final batchSize,
    :final successCount,
    :final conflictCount,
    :final errorCount,
  ) =>
    'pushed a batch of $batchSize: $successCount ok, '
        '$conflictCount conflicts, $errorCount errors',
};

// 4. A server in memory -----------------------------------------------------

/// A [TransportAdapter] that is its own server, in memory, keeping the
/// contract of a real backend (`docs/backend-transport.md`):
///
/// - every write gets a new version, its `updated_at`;
/// - an update or a delete names the version it was made on, and one made on
///   an older version is refused with the current row (what a REST server
///   answers with `409`);
/// - a delete leaves a tombstone, `deleted_at`, that pulls deliver;
/// - a pull returns the rows after the cursor, in `(updated_at, id)` order.
///
/// An app talks to its backend with `RestTransport` from
/// `offline_first_sync_drift_rest`, or implements this interface over its
/// own API.
final class InMemoryServer implements TransportAdapter {
  final _rows = <String, Map<String, Object?>>{};
  var _clock = DateTime.utc(2026, 9, 28, 9);

  /// The row the server holds for [kind]/[id].
  Map<String, Object?>? row(String kind, String id) => _rows['$kind/$id'];

  /// Another device changes a row, which gets a new version.
  void editedElsewhere(String kind, String id, Map<String, Object?> changes) {
    final key = '$kind/$id';
    _rows[key] = {..._rows[key]!, ...changes, 'updated_at': _nextVersion()};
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
    final after = [
      for (final MapEntry(:key, :value) in _rows.entries)
        if (key.startsWith('$kind/') &&
            (includeDeleted || value['deleted_at'] == null) &&
            _isAfter(value, updatedSince, afterId ?? ''))
          value,
    ]..sort(_byVersionThenId);
    return PullPage(
      items: [
        for (final row in after.take(pageSize)) {...row},
      ],
    );
  }

  @override
  Future<BatchPushResult> push(List<Op> ops) async => BatchPushResult(
    results: [
      for (final op in ops)
        OpPushResult(opId: op.opId, result: _write(op, force: false)),
    ],
  );

  @override
  Future<PushResult> forcePush(Op op) async => _write(op, force: true);

  @override
  Future<FetchResult> fetch({required String kind, required String id}) async =>
      switch (_rows['$kind/$id']) {
        final row? => FetchSuccess(data: {...row}),
        null => const FetchNotFound(),
      };

  @override
  Future<bool> health() async => true;

  PushResult _write(Op op, {required bool force}) {
    final key = '${op.kind}/${op.id}';
    final current = _rows[key];
    final base = switch (op) {
      UpsertOp(:final baseUpdatedAt) => baseUpdatedAt,
      DeleteOp(:final baseUpdatedAt) => baseUpdatedAt,
    };
    if (!force &&
        current != null &&
        base != null &&
        !_versionOf(current).isAtSameMomentAs(base)) {
      return PushConflict(
        serverData: {...current},
        serverTimestamp: _versionOf(current),
      );
    }
    switch (op) {
      case UpsertOp(:final payloadJson):
        final stored = {...payloadJson, 'updated_at': _nextVersion()};
        _rows[key] = stored;
        return PushSuccess(serverData: {...stored});
      case DeleteOp():
        if (current == null) return const PushNotFound();
        final version = _nextVersion();
        _rows[key] = {...current, 'updated_at': version, 'deleted_at': version};
        return const PushSuccess();
    }
  }

  /// The next version: the server's clock, one second on.
  String _nextVersion() =>
      (_clock = _clock.add(const Duration(seconds: 1))).toIso8601String();

  static DateTime _versionOf(Map<String, Object?> row) =>
      DateTime.parse(row['updated_at']! as String);

  static bool _isAfter(Map<String, Object?> row, DateTime since, String id) {
    final version = _versionOf(row);
    return version.isAfter(since) ||
        version.isAtSameMomentAs(since) &&
            (row['id']! as String).compareTo(id) > 0;
  }

  static int _byVersionThenId(Map<String, Object?> a, Map<String, Object?> b) {
    final byVersion = _versionOf(a).compareTo(_versionOf(b));
    return byVersion != 0
        ? byVersion
        : (a['id']! as String).compareTo(b['id']! as String);
  }
}
