import 'dart:async';
import 'dart:convert';

import 'package:docs_example/core/logging/log_store_observer.dart';
import 'package:docs_example/database/device_database.dart';
import 'package:docs_example/database/device_search.dart';
import 'package:drift/drift.dart';
import 'package:flutter/foundation.dart';
import 'package:search_engine/search_engine.dart';
import 'package:talker/talker.dart';
import 'package:uuid/uuid.dart';

/// What the log is asked for: the levels and the types — every one when
/// empty — and the earliest moment.
@immutable
final class LogFilter {
  const new({this.levels = const {}, this.types = const {}, this.from});

  final Set<String> levels;
  final Set<String> types;

  /// No line before this; no limit when null.
  final DateTime? from;
}

/// The app's log, kept: every line talker writes, in the `logs` table of
/// the device's database ([Logs]), which the device's search engine indexes
/// as the kind [kind] — so `/logs` searches it with the same engine the
/// docs are searched with, and filters it by the engine's scopes.
///
/// Lines come in through [add] — talker's observer, `LogStoreObserver` —
/// and wait in a queue. A timer writes the queue every [flushEvery], off
/// the frame the line was logged in: one transaction holds the new lines
/// and the pruning of all but the last [keep], so the table never holds
/// more. A burst — [burst] lines or more in one write — is written with the
/// engine's indexing paused (`withoutIndexing`), so one pass indexes it
/// afterwards instead of a pass running against the write.
///
/// Nothing here writes to the log: a store that logged its own writes
/// would write for ever. A write that fails is printed to the console.
final class LogStore implements LogSink {
  new({
    required this._db,
    required this.search,
    this.keep = defaultKeep,
    this.flushEvery = const Duration(milliseconds: 250),
    this.burst = 50,
    DateTime Function()? clock,
  }) : _now = clock ?? DateTime.now {
    sessionStart = _now();
  }

  /// The kind the lines are indexed as.
  static const kind = 'logs';

  /// How many lines the table keeps.
  static const defaultKeep = 5000;

  /// How much of a message is its head: the description of its document,
  /// and what a row shows.
  static const headLength = 160;

  final DeviceDatabase _db;

  /// The device's search engine, which indexes the lines.
  final DeviceSearch search;

  final int keep;
  final Duration flushEvery;
  final int burst;
  final DateTime Function() _now;

  /// When this run of the app began: what "this session" means.
  late final DateTime sessionStart;

  static const _uuid = Uuid();
  final _queue = <LogsCompanion>[];
  Timer? _timer;
  Future<void> _writing = Future<void>.value();
  bool _closed = false;

  /// How the lines are registered with the device's search engine: the
  /// level and the type as the title, the head of the message as the
  /// description, and the message with its error and stack trace as the
  /// content — the text a search reaches beyond the head. The scope is the
  /// table's `level/type` column.
  static SearchSource searchTable(DeviceDatabase db) => SearchableTable.of(
    db.logs,
    title: (entry) => '${entry.level} ${entry.type}',
    description: (entry) => headOf(entry.message),
    content: (entry) async => contentOf(entry),
  );

  /// The first line of [message], at most [headLength] characters.
  static String headOf(String message) {
    final line = message.trimLeft().split('\n').first.trimRight();
    return line.length <= headLength
        ? line
        : '${line.substring(0, headLength - 1)}…';
  }

  /// All of an entry's text: its message, its error, its stack trace.
  static String contentOf(LogEntry entry) =>
      [entry.message, ?entry.error, ?entry.stackTrace].join('\n');

  /// The row of [line].
  static LogsCompanion rowOf(TalkerData line, {required String id}) {
    final level = (line.logLevel ?? LogLevel.debug).name;
    final type = line.key ?? line.title ?? 'log';
    final error = line.error ?? line.exception;
    final stackTrace = line.stackTrace;
    final message = line.message ?? '';
    return LogsCompanion.insert(
      id: id,
      time: line.time,
      level: level,
      type: type,
      message: message.isEmpty ? '${error ?? ''}' : message,
      error: Value(error == null ? null : '$error'),
      stackTrace: Value(
        stackTrace == null || stackTrace == StackTrace.empty
            ? null
            : '$stackTrace',
      ),
      scope: '$level/$type',
    );
  }

  /// Queues [line]; the next write takes it.
  @override
  void add(TalkerData line) {
    if (_closed) return;
    _queue.add(rowOf(line, id: _uuid.v7()));
    _timer ??= Timer(flushEvery, () {
      _timer = null;
      unawaited(flush());
    });
  }

  /// Writes what is queued now, after any write before it.
  Future<void> flush() {
    _timer?.cancel();
    _timer = null;
    return _writing = _writing.then((_) => _write());
  }

  Future<void> _write() async {
    if (_queue.isEmpty) return;
    final lines = List.of(_queue);
    _queue.clear();
    Future<void> write() => _db.transaction(() async {
      await _db.batch((batch) => batch.insertAll(_db.logs, lines));
      await _db.customUpdate(
        'DELETE FROM logs WHERE id NOT IN '
        '(SELECT id FROM logs ORDER BY time DESC, id DESC LIMIT ?)',
        variables: [Variable.withInt(keep)],
        updates: {_db.logs},
        updateKind: UpdateKind.delete,
      );
    });
    try {
      if (lines.length >= burst) {
        await search.engine.withoutIndexing(write);
      } else {
        await write();
      }
    } on Object catch (error) {
      debugPrint('The log could not keep ${lines.length} lines: $error');
    }
  }

  /// The newest [limit] lines [filter] accepts, newest first — again
  /// whenever the log changes.
  Stream<List<LogEntry>> watchLatest(LogFilter filter, {required int limit}) =>
      _latest(filter, limit: limit).watch();

  /// The newest lines [filter] accepts, newest first: all of them, or the
  /// newest [limit].
  Future<List<LogEntry>> latest(LogFilter filter, {int? limit}) =>
      _latest(filter, limit: limit).get();

  SimpleSelectStatement<$LogsTable, LogEntry> _latest(
    LogFilter filter, {
    int? limit,
  }) {
    final query = _db.select(_db.logs)
      ..where((logs) => _where(logs, filter))
      ..orderBy([
        (logs) => OrderingTerm.desc(logs.time),
        (logs) => OrderingTerm.desc(logs.id),
      ]);
    if (limit != null) query.limit(limit);
    return query;
  }

  /// How many lines [filter] accepts.
  Future<int> count(LogFilter filter) async {
    final count = _db.logs.id.count();
    final query = _db.selectOnly(_db.logs)
      ..addColumns([count])
      ..where(_where(_db.logs, filter));
    return (await query.getSingle()).read(count) ?? 0;
  }

  /// How many lines there are of each scope — `level/type` — again whenever
  /// the log changes.
  Stream<Map<String, int>> watchScopeCounts() {
    final count = _db.logs.id.count();
    final query = _db.selectOnly(_db.logs)
      ..addColumns([_db.logs.scope, count])
      ..groupBy([_db.logs.scope]);
    return query.watch().map(
      (rows) => {
        for (final row in rows) row.read(_db.logs.scope)!: row.read(count)!,
      },
    );
  }

  /// The line [id], or `null` when the log no longer has it.
  Future<LogEntry?> entry(String id) => (_db.select(
    _db.logs,
  )..where((logs) => logs.id.equals(id))).getSingleOrNull();

  /// Forgets every line — those still queued too. Returns how many went.
  Future<int> clear() async {
    _timer?.cancel();
    _timer = null;
    _queue.clear();
    await _writing;
    return _db.delete(_db.logs).go();
  }

  /// Writes what is queued and takes nothing more.
  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    await flush();
  }

  static Expression<bool> _where($LogsTable logs, LogFilter filter) {
    Expression<bool> where = const Constant(true);
    if (filter.levels.isNotEmpty) where &= logs.level.isIn(filter.levels);
    if (filter.types.isNotEmpty) where &= logs.type.isIn(filter.types);
    if (filter.from case final from?) {
      where &= logs.time.isBiggerOrEqualValue(from);
    }
    return where;
  }
}

/// The level and the type of a scope, `level/type`.
(String level, String type) scopeParts(String scope) {
  final slash = scope.indexOf('/');
  return slash < 0
      ? (scope, '')
      : (scope.substring(0, slash), scope.substring(slash + 1));
}

/// [entries] as text a person reads: one block per line — the time, the
/// level, the type and the message, then the error and the stack trace.
String logsAsText(Iterable<LogEntry> entries) {
  final out = StringBuffer();
  for (final entry in entries) {
    out
      ..write(entry.time.toIso8601String())
      ..write('  ')
      ..write(entry.level.toUpperCase().padRight(8))
      ..write(entry.type.padRight(10))
      ..writeln(entry.message);
    if (entry.error case final error?) out.writeln('  $error');
    if (entry.stackTrace case final stack?) {
      for (final line in stack.trimRight().split('\n')) {
        out.writeln('    $line');
      }
    }
  }
  return out.toString();
}

/// [entries] as JSON: a list of objects with the columns of the log.
String logsAsJson(Iterable<LogEntry> entries) =>
    const JsonEncoder.withIndent('  ').convert([
      for (final entry in entries)
        {
          'id': entry.id,
          'time': entry.time.toIso8601String(),
          'level': entry.level,
          'type': entry.type,
          'message': entry.message,
          'error': ?entry.error,
          'stackTrace': ?entry.stackTrace,
        },
    ]);
