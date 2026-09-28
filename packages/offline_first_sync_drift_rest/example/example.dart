// offline_first_sync_drift_rest in one file that runs as it is:
// `dart run example/example.dart`.
//
// `createRestSyncEngine` builds the `RestTransport` and the `SyncEngine` in
// one call. The backend here is a `MockClient` from `package:http/testing.dart`
// that keeps the REST contract of this package's README — pages of changes,
// `PUT` with `_baseUpdatedAt`, `409` with the current row, the retry with
// `X-Force-Update`, tombstones — and prints every request it answers. An app
// passes its backend's URL and leaves `client` out.
//
// `example.drift.dart` is drift's output for the tables below, checked in so
// that the example runs without a build step. The tables are those of
// offline_first_sync_drift's example, and so is the file: that package's
// build regenerates it (modular generation, with
// `store_date_time_values_as_text: true`); this one builds no examples.

// ignore_for_file: avoid_print

import 'dart:convert';

import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:offline_first_sync_drift/offline_first_sync_drift.dart';
import 'package:offline_first_sync_drift_rest/offline_first_sync_drift_rest.dart';

import 'example.drift.dart';

// Model, table and database: the same as offline_first_sync_drift's example.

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
  final backend = ExampleBackend();
  final client = MockClient(backend.answer);
  final db = AppDatabase(NativeDatabase.memory());

  final feelings = db.dailyFeelings.syncTable(
    kind: 'daily_feeling',
    fromJson: DailyFeeling.fromJson,
    toJson: (feeling) => feeling.toJson(),
    toInsertable: (feeling) => feeling.toInsertable(),
    getId: (feeling) => feeling.id,
    getUpdatedAt: (feeling) => feeling.updatedAt,
  );

  // One call for the transport and the engine. Every request carries the
  // token; a failed one is retried with backoff (`maxRetries`).
  final engine = createRestSyncEngine(
    db: db,
    base: Uri.parse('https://api.example.com'),
    token: () async => 'Bearer example-token',
    tables: [feelings],
    client: client,
  );
  final writer = db.syncWriter().forTable(feelings);
  Future<DailyFeeling> stored(String id) => (db.select(
    db.dailyFeelings,
  )..where((row) => row.id.equals(id))).getSingle();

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

  // The PUT names the version it was made on (`_baseUpdatedAt`); the server
  // has a newer one and answers 409 with it. The engine merges (autoPreserve:
  // this device's fields over the server's row) and sends the merge with
  // `X-Force-Update`.
  print('\nEdit it here while another device edits it too, then sync:');
  backend.editedElsewhere('daily_feeling', 'feeling-1', {'energy': 7});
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
  final merged = backend.row('daily_feeling', 'feeling-1')!;
  print(
    '  on the server: mood ${merged['mood']}, energy ${merged['energy']}, '
    'notes "${merged['notes']}"',
  );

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

  engine.dispose();
  client.close();
  await db.close();
}

/// What a run did.
void report(SyncRunResult run) => print(
  '  => pushed ${run.push.pushed}, pulled ${run.pull.pulled}, '
  'conflicts ${run.push.conflicts} (${run.push.conflictsResolved} resolved), '
  'stuck ${run.stuckOpsCount}',
);

/// A backend in memory, answering the requests of `RestTransport` the way
/// the README's "REST API Contract" says a server does:
///
/// - `GET /{kind}?updatedSince=&afterId=&limit=` — the rows after the cursor,
///   in `(updated_at, id)` order, tombstones included;
/// - `PUT /{kind}/{id}` — stores the row under a new version (`updated_at`);
///   with a `_baseUpdatedAt` that is not the current version it stores
///   nothing and answers `409` with the current row, unless the request says
///   `X-Force-Update: true`;
/// - `DELETE /{kind}/{id}` — the same check (`X-Force-Delete`), then a
///   tombstone: the row stays, with `deleted_at` set;
/// - `GET /{kind}/{id}` and `GET /health`.
final class ExampleBackend {
  final _rows = <String, Map<String, Object?>>{};
  var _clock = DateTime.utc(2026, 9, 28, 9);

  /// The row the server holds for [kind]/[id].
  Map<String, Object?>? row(String kind, String id) => _rows['$kind/$id'];

  /// Another device changes a row, which gets a new version.
  void editedElsewhere(String kind, String id, Map<String, Object?> changes) {
    final key = '$kind/$id';
    _rows[key] = {..._rows[key]!, ...changes, 'updated_at': _nextVersion()};
  }

  /// Answers [request], and prints it with the status.
  Future<http.Response> answer(http.Request request) async {
    final response = _route(request);
    final forced = request.headers.keys.where(
      (name) => name.toLowerCase().startsWith('x-force-'),
    );
    print(
      '  ${request.method} ${Uri.decodeComponent('${request.url.path}'
      '${request.url.hasQuery ? '?${request.url.query}' : ''}')}'
      '${forced.isEmpty ? '' : ' (${forced.join(', ')})'}'
      ' -> ${response.statusCode}',
    );
    return response;
  }

  http.Response _route(http.Request request) {
    final segments = request.url.pathSegments;
    return switch ((request.method, segments)) {
      ('GET', ['health']) => _json(200, {'status': 'ok'}),
      ('GET', [final kind]) => _pull(kind, request.url.queryParameters),
      ('GET', [final kind, final id]) => switch (_rows['$kind/$id']) {
        final row? => _json(200, row),
        null => _json(404, {'error': 'not found'}),
      },
      ('PUT', [final kind, final id]) => _put(kind, id, request),
      ('DELETE', [final kind, final id]) => _delete(kind, id, request),
      _ => _json(404, {'error': 'no such route'}),
    };
  }

  http.Response _pull(String kind, Map<String, String> query) {
    final since = DateTime.parse(query['updatedSince']!);
    final afterId = query['afterId'] ?? '';
    final limit = int.parse(query['limit']!);
    final rows = [
      for (final MapEntry(:key, :value) in _rows.entries)
        if (key.startsWith('$kind/') && _isAfter(value, since, afterId)) value,
    ]..sort(_byVersionThenId);
    return _json(200, {'items': rows.take(limit).toList()});
  }

  http.Response _put(String kind, String id, http.Request request) {
    final body = jsonDecode(request.body) as Map<String, Object?>;
    final base = body.remove('_baseUpdatedAt') as String?;
    final current = _rows['$kind/$id'];
    if (_isStale(current, base, request.headers['X-Force-Update'])) {
      return _conflict(current!);
    }
    final stored = {...body, 'updated_at': _nextVersion()};
    _rows['$kind/$id'] = stored;
    return _json(200, stored);
  }

  http.Response _delete(String kind, String id, http.Request request) {
    final current = _rows['$kind/$id'];
    if (current == null) return _json(404, {'error': 'not found'});
    final base = request.url.queryParameters['_baseUpdatedAt'];
    if (_isStale(current, base, request.headers['X-Force-Delete'])) {
      return _conflict(current);
    }
    final version = _nextVersion();
    _rows['$kind/$id'] = {
      ...current,
      'updated_at': version,
      'deleted_at': version,
    };
    return http.Response('', 204);
  }

  /// Whether a write made on version [base] must be refused: the row has
  /// moved on since, and the request does not force it.
  static bool _isStale(
    Map<String, Object?>? current,
    String? base,
    String? force,
  ) =>
      force != 'true' &&
      current != null &&
      base != null &&
      !_versionOf(current).isAtSameMomentAs(DateTime.parse(base));

  static http.Response _conflict(Map<String, Object?> current) => _json(409, {
    'error': 'conflict',
    'current': current,
    'serverTimestamp': current['updated_at'],
  });

  static http.Response _json(int status, Object body) => http.Response(
    jsonEncode(body),
    status,
    headers: {'content-type': 'application/json; charset=utf-8'},
  );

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
