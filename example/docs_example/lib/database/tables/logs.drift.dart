// dart format width=80
// ignore_for_file: type=lint
import 'package:drift/drift.dart' as i0;
import 'package:docs_example/database/tables/logs.drift.dart' as i1;
import 'package:docs_example/database/tables/logs.dart' as i2;

typedef $$LogsTableCreateCompanionBuilder = i1.LogsCompanion Function({
  required String id,
  required DateTime time,
  required String level,
  required String type,
  required String message,
  i0.Value<String?> error,
  i0.Value<String?> stackTrace,
  required String scope,
  i0.Value<int> rowid,
});
typedef $$LogsTableUpdateCompanionBuilder = i1.LogsCompanion Function({
  i0.Value<String> id,
  i0.Value<DateTime> time,
  i0.Value<String> level,
  i0.Value<String> type,
  i0.Value<String> message,
  i0.Value<String?> error,
  i0.Value<String?> stackTrace,
  i0.Value<String> scope,
  i0.Value<int> rowid,
});

class $$LogsTableFilterComposer
    extends i0.Composer<i0.GeneratedDatabase, i1.$LogsTable> {
  $$LogsTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  i0.ColumnFilters<String> get id => $composableBuilder(
    column: $table.id,
    builder: (column) => i0.ColumnFilters(column),
  );

  i0.ColumnFilters<DateTime> get time => $composableBuilder(
    column: $table.time,
    builder: (column) => i0.ColumnFilters(column),
  );

  i0.ColumnFilters<String> get level => $composableBuilder(
    column: $table.level,
    builder: (column) => i0.ColumnFilters(column),
  );

  i0.ColumnFilters<String> get type => $composableBuilder(
    column: $table.type,
    builder: (column) => i0.ColumnFilters(column),
  );

  i0.ColumnFilters<String> get message => $composableBuilder(
    column: $table.message,
    builder: (column) => i0.ColumnFilters(column),
  );

  i0.ColumnFilters<String> get error => $composableBuilder(
    column: $table.error,
    builder: (column) => i0.ColumnFilters(column),
  );

  i0.ColumnFilters<String> get stackTrace => $composableBuilder(
    column: $table.stackTrace,
    builder: (column) => i0.ColumnFilters(column),
  );

  i0.ColumnFilters<String> get scope => $composableBuilder(
    column: $table.scope,
    builder: (column) => i0.ColumnFilters(column),
  );
}

class $$LogsTableOrderingComposer
    extends i0.Composer<i0.GeneratedDatabase, i1.$LogsTable> {
  $$LogsTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  i0.ColumnOrderings<String> get id => $composableBuilder(
    column: $table.id,
    builder: (column) => i0.ColumnOrderings(column),
  );

  i0.ColumnOrderings<DateTime> get time => $composableBuilder(
    column: $table.time,
    builder: (column) => i0.ColumnOrderings(column),
  );

  i0.ColumnOrderings<String> get level => $composableBuilder(
    column: $table.level,
    builder: (column) => i0.ColumnOrderings(column),
  );

  i0.ColumnOrderings<String> get type => $composableBuilder(
    column: $table.type,
    builder: (column) => i0.ColumnOrderings(column),
  );

  i0.ColumnOrderings<String> get message => $composableBuilder(
    column: $table.message,
    builder: (column) => i0.ColumnOrderings(column),
  );

  i0.ColumnOrderings<String> get error => $composableBuilder(
    column: $table.error,
    builder: (column) => i0.ColumnOrderings(column),
  );

  i0.ColumnOrderings<String> get stackTrace => $composableBuilder(
    column: $table.stackTrace,
    builder: (column) => i0.ColumnOrderings(column),
  );

  i0.ColumnOrderings<String> get scope => $composableBuilder(
    column: $table.scope,
    builder: (column) => i0.ColumnOrderings(column),
  );
}

class $$LogsTableAnnotationComposer
    extends i0.Composer<i0.GeneratedDatabase, i1.$LogsTable> {
  $$LogsTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  i0.GeneratedColumn<String> get id =>
      $composableBuilder(column: $table.id, builder: (column) => column);

  i0.GeneratedColumn<DateTime> get time =>
      $composableBuilder(column: $table.time, builder: (column) => column);

  i0.GeneratedColumn<String> get level =>
      $composableBuilder(column: $table.level, builder: (column) => column);

  i0.GeneratedColumn<String> get type =>
      $composableBuilder(column: $table.type, builder: (column) => column);

  i0.GeneratedColumn<String> get message =>
      $composableBuilder(column: $table.message, builder: (column) => column);

  i0.GeneratedColumn<String> get error =>
      $composableBuilder(column: $table.error, builder: (column) => column);

  i0.GeneratedColumn<String> get stackTrace => $composableBuilder(
    column: $table.stackTrace,
    builder: (column) => column,
  );

  i0.GeneratedColumn<String> get scope =>
      $composableBuilder(column: $table.scope, builder: (column) => column);
}

class $$LogsTableTableManager
    extends
        i0.RootTableManager<
          i0.GeneratedDatabase,
          i1.$LogsTable,
          i1.LogEntry,
          i1.$$LogsTableFilterComposer,
          i1.$$LogsTableOrderingComposer,
          i1.$$LogsTableAnnotationComposer,
          $$LogsTableCreateCompanionBuilder,
          $$LogsTableUpdateCompanionBuilder,
          (
            i1.LogEntry,
            i0.BaseReferences<i0.GeneratedDatabase, i1.$LogsTable, i1.LogEntry>,
          ),
          i1.LogEntry,
          i0.PrefetchHooks Function()
        > {
  $$LogsTableTableManager(i0.GeneratedDatabase db, i1.$LogsTable table)
    : super(
        i0.TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              i1.$$LogsTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              i1.$$LogsTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              i1.$$LogsTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                i0.Value<String> id = const i0.Value.absent(),
                i0.Value<DateTime> time = const i0.Value.absent(),
                i0.Value<String> level = const i0.Value.absent(),
                i0.Value<String> type = const i0.Value.absent(),
                i0.Value<String> message = const i0.Value.absent(),
                i0.Value<String?> error = const i0.Value.absent(),
                i0.Value<String?> stackTrace = const i0.Value.absent(),
                i0.Value<String> scope = const i0.Value.absent(),
                i0.Value<int> rowid = const i0.Value.absent(),
              }) => i1.LogsCompanion(
                id: id,
                time: time,
                level: level,
                type: type,
                message: message,
                error: error,
                stackTrace: stackTrace,
                scope: scope,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String id,
                required DateTime time,
                required String level,
                required String type,
                required String message,
                i0.Value<String?> error = const i0.Value.absent(),
                i0.Value<String?> stackTrace = const i0.Value.absent(),
                required String scope,
                i0.Value<int> rowid = const i0.Value.absent(),
              }) => i1.LogsCompanion.insert(
                id: id,
                time: time,
                level: level,
                type: type,
                message: message,
                error: error,
                stackTrace: stackTrace,
                scope: scope,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable<i1.$LogsTable, i1.LogEntry>(table),
                  i0.BaseReferences<
                    i0.GeneratedDatabase,
                    i1.$LogsTable,
                    i1.LogEntry
                  >(db, table, e),
                ),
              )
              .toList(),
          prefetchHooksCallback: null,
        ),
      );
}

typedef $$LogsTableProcessedTableManager =
    i0.ProcessedTableManager<
      i0.GeneratedDatabase,
      i1.$LogsTable,
      i1.LogEntry,
      i1.$$LogsTableFilterComposer,
      i1.$$LogsTableOrderingComposer,
      i1.$$LogsTableAnnotationComposer,
      $$LogsTableCreateCompanionBuilder,
      $$LogsTableUpdateCompanionBuilder,
      (
        i1.LogEntry,
        i0.BaseReferences<i0.GeneratedDatabase, i1.$LogsTable, i1.LogEntry>,
      ),
      i1.LogEntry,
      i0.PrefetchHooks Function()
    >;
i0.Index get idxLogsTime => i0.Index(
  'idx_logs_time',
  'CREATE INDEX IF NOT EXISTS idx_logs_time ON logs (time)',
);

class $LogsTable extends i2.Logs with i0.TableInfo<$LogsTable, i1.LogEntry> {
  @override
  final i0.GeneratedDatabase attachedDatabase;
  final String? _alias;
  $LogsTable(this.attachedDatabase, [this._alias]);
  static const i0.VerificationMeta _idMeta = const i0.VerificationMeta('id');
  @override
  late final i0.GeneratedColumn<String> id = i0.GeneratedColumn<String>(
    'id',
    aliasedName,
    false,
    type: i0.DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const i0.VerificationMeta _timeMeta = const i0.VerificationMeta(
    'time',
  );
  @override
  late final i0.GeneratedColumn<DateTime> time = i0.GeneratedColumn<DateTime>(
    'time',
    aliasedName,
    false,
    type: i0.DriftSqlType.dateTime,
    requiredDuringInsert: true,
  );
  static const i0.VerificationMeta _levelMeta = const i0.VerificationMeta(
    'level',
  );
  @override
  late final i0.GeneratedColumn<String> level = i0.GeneratedColumn<String>(
    'level',
    aliasedName,
    false,
    type: i0.DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const i0.VerificationMeta _typeMeta = const i0.VerificationMeta(
    'type',
  );
  @override
  late final i0.GeneratedColumn<String> type = i0.GeneratedColumn<String>(
    'type',
    aliasedName,
    false,
    type: i0.DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const i0.VerificationMeta _messageMeta = const i0.VerificationMeta(
    'message',
  );
  @override
  late final i0.GeneratedColumn<String> message = i0.GeneratedColumn<String>(
    'message',
    aliasedName,
    false,
    type: i0.DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const i0.VerificationMeta _errorMeta = const i0.VerificationMeta(
    'error',
  );
  @override
  late final i0.GeneratedColumn<String> error = i0.GeneratedColumn<String>(
    'error',
    aliasedName,
    true,
    type: i0.DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const i0.VerificationMeta _stackTraceMeta = const i0.VerificationMeta(
    'stackTrace',
  );
  @override
  late final i0.GeneratedColumn<String> stackTrace = i0.GeneratedColumn<String>(
    'stack_trace',
    aliasedName,
    true,
    type: i0.DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const i0.VerificationMeta _scopeMeta = const i0.VerificationMeta(
    'scope',
  );
  @override
  late final i0.GeneratedColumn<String> scope = i0.GeneratedColumn<String>(
    'scope',
    aliasedName,
    false,
    type: i0.DriftSqlType.string,
    requiredDuringInsert: true,
  );
  @override
  List<i0.GeneratedColumn> get $columns => [
    id,
    time,
    level,
    type,
    message,
    error,
    stackTrace,
    scope,
  ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'logs';
  @override
  i0.VerificationContext validateIntegrity(
    i0.Insertable<i1.LogEntry> instance, {
    bool isInserting = false,
  }) {
    final context = i0.VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('id')) {
      context.handle(_idMeta, id.isAcceptableOrUnknown(data['id']!, _idMeta));
    } else if (isInserting) {
      context.missing(_idMeta);
    }
    if (data.containsKey('time')) {
      context.handle(
        _timeMeta,
        time.isAcceptableOrUnknown(data['time']!, _timeMeta),
      );
    } else if (isInserting) {
      context.missing(_timeMeta);
    }
    if (data.containsKey('level')) {
      context.handle(
        _levelMeta,
        level.isAcceptableOrUnknown(data['level']!, _levelMeta),
      );
    } else if (isInserting) {
      context.missing(_levelMeta);
    }
    if (data.containsKey('type')) {
      context.handle(
        _typeMeta,
        type.isAcceptableOrUnknown(data['type']!, _typeMeta),
      );
    } else if (isInserting) {
      context.missing(_typeMeta);
    }
    if (data.containsKey('message')) {
      context.handle(
        _messageMeta,
        message.isAcceptableOrUnknown(data['message']!, _messageMeta),
      );
    } else if (isInserting) {
      context.missing(_messageMeta);
    }
    if (data.containsKey('error')) {
      context.handle(
        _errorMeta,
        error.isAcceptableOrUnknown(data['error']!, _errorMeta),
      );
    }
    if (data.containsKey('stack_trace')) {
      context.handle(
        _stackTraceMeta,
        stackTrace.isAcceptableOrUnknown(data['stack_trace']!, _stackTraceMeta),
      );
    }
    if (data.containsKey('scope')) {
      context.handle(
        _scopeMeta,
        scope.isAcceptableOrUnknown(data['scope']!, _scopeMeta),
      );
    } else if (isInserting) {
      context.missing(_scopeMeta);
    }
    return context;
  }

  @override
  Set<i0.GeneratedColumn> get $primaryKey => {id};
  @override
  i1.LogEntry map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return i1.LogEntry(
      id: attachedDatabase.typeMapping.read(
        i0.DriftSqlType.string,
        data['${effectivePrefix}id'],
      )!,
      time: attachedDatabase.typeMapping.read(
        i0.DriftSqlType.dateTime,
        data['${effectivePrefix}time'],
      )!,
      level: attachedDatabase.typeMapping.read(
        i0.DriftSqlType.string,
        data['${effectivePrefix}level'],
      )!,
      type: attachedDatabase.typeMapping.read(
        i0.DriftSqlType.string,
        data['${effectivePrefix}type'],
      )!,
      message: attachedDatabase.typeMapping.read(
        i0.DriftSqlType.string,
        data['${effectivePrefix}message'],
      )!,
      error: attachedDatabase.typeMapping.read(
        i0.DriftSqlType.string,
        data['${effectivePrefix}error'],
      ),
      stackTrace: attachedDatabase.typeMapping.read(
        i0.DriftSqlType.string,
        data['${effectivePrefix}stack_trace'],
      ),
      scope: attachedDatabase.typeMapping.read(
        i0.DriftSqlType.string,
        data['${effectivePrefix}scope'],
      )!,
    );
  }

  @override
  $LogsTable createAlias(String alias) {
    return $LogsTable(attachedDatabase, alias);
  }
}

class LogEntry extends i0.DataClass implements i0.Insertable<i1.LogEntry> {
  /// A UUID v7: unique, and in the order the lines were written. The id of
  /// the entry's document in the search index, and its URL: `/logs/<id>`.
  final String id;

  /// When talker wrote the line.
  final DateTime time;

  /// The line's `LogLevel`, by name: critical, error, warning, info, debug,
  /// verbose.
  final String level;

  /// What the line is about — talker's key: the app's own topics (route,
  /// docs, search, session, sync, state) and talker's for the lines it
  /// makes itself (error, exception, info…). The source of the line, for
  /// this app: every topic is one.
  final String type;

  /// What happened.
  final String message;

  /// The error or exception that came with it.
  final String? error;

  /// Where it came from.
  final String? stackTrace;

  /// `<level>/<type>` — `error/sync`: the line's one scope in the search
  /// index. A document has a single scope, and the screen filters by two
  /// things at once: the chips it picks are the product of the levels and
  /// the types picked (`SearchQuery.scopes`, any of them), which is exactly
  /// "one of these levels and one of these types".
  final String scope;
  const LogEntry({
    required this.id,
    required this.time,
    required this.level,
    required this.type,
    required this.message,
    this.error,
    this.stackTrace,
    required this.scope,
  });
  @override
  Map<String, i0.Expression> toColumns(bool nullToAbsent) {
    final map = <String, i0.Expression>{};
    map['id'] = i0.Variable<String>(id);
    map['time'] = i0.Variable<DateTime>(time);
    map['level'] = i0.Variable<String>(level);
    map['type'] = i0.Variable<String>(type);
    map['message'] = i0.Variable<String>(message);
    if (!nullToAbsent || error != null) {
      map['error'] = i0.Variable<String>(error);
    }
    if (!nullToAbsent || stackTrace != null) {
      map['stack_trace'] = i0.Variable<String>(stackTrace);
    }
    map['scope'] = i0.Variable<String>(scope);
    return map;
  }

  i1.LogsCompanion toCompanion(bool nullToAbsent) {
    return i1.LogsCompanion(
      id: i0.Value(id),
      time: i0.Value(time),
      level: i0.Value(level),
      type: i0.Value(type),
      message: i0.Value(message),
      error: error == null && nullToAbsent
          ? const i0.Value.absent()
          : i0.Value(error),
      stackTrace: stackTrace == null && nullToAbsent
          ? const i0.Value.absent()
          : i0.Value(stackTrace),
      scope: i0.Value(scope),
    );
  }

  factory LogEntry.fromJson(
    Map<String, dynamic> json, {
    i0.ValueSerializer? serializer,
  }) {
    serializer ??= i0.driftRuntimeOptions.defaultSerializer;
    return LogEntry(
      id: serializer.fromJson<String>(json['id']),
      time: serializer.fromJson<DateTime>(json['time']),
      level: serializer.fromJson<String>(json['level']),
      type: serializer.fromJson<String>(json['type']),
      message: serializer.fromJson<String>(json['message']),
      error: serializer.fromJson<String?>(json['error']),
      stackTrace: serializer.fromJson<String?>(json['stackTrace']),
      scope: serializer.fromJson<String>(json['scope']),
    );
  }
  @override
  Map<String, dynamic> toJson({i0.ValueSerializer? serializer}) {
    serializer ??= i0.driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'id': serializer.toJson<String>(id),
      'time': serializer.toJson<DateTime>(time),
      'level': serializer.toJson<String>(level),
      'type': serializer.toJson<String>(type),
      'message': serializer.toJson<String>(message),
      'error': serializer.toJson<String?>(error),
      'stackTrace': serializer.toJson<String?>(stackTrace),
      'scope': serializer.toJson<String>(scope),
    };
  }

  i1.LogEntry copyWith({
    String? id,
    DateTime? time,
    String? level,
    String? type,
    String? message,
    i0.Value<String?> error = const i0.Value.absent(),
    i0.Value<String?> stackTrace = const i0.Value.absent(),
    String? scope,
  }) => i1.LogEntry(
    id: id ?? this.id,
    time: time ?? this.time,
    level: level ?? this.level,
    type: type ?? this.type,
    message: message ?? this.message,
    error: error.present ? error.value : this.error,
    stackTrace: stackTrace.present ? stackTrace.value : this.stackTrace,
    scope: scope ?? this.scope,
  );
  LogEntry copyWithCompanion(i1.LogsCompanion data) {
    return LogEntry(
      id: data.id.present ? data.id.value : this.id,
      time: data.time.present ? data.time.value : this.time,
      level: data.level.present ? data.level.value : this.level,
      type: data.type.present ? data.type.value : this.type,
      message: data.message.present ? data.message.value : this.message,
      error: data.error.present ? data.error.value : this.error,
      stackTrace: data.stackTrace.present
          ? data.stackTrace.value
          : this.stackTrace,
      scope: data.scope.present ? data.scope.value : this.scope,
    );
  }

  @override
  String toString() {
    return (StringBuffer('LogEntry(')
          ..write('id: $id, ')
          ..write('time: $time, ')
          ..write('level: $level, ')
          ..write('type: $type, ')
          ..write('message: $message, ')
          ..write('error: $error, ')
          ..write('stackTrace: $stackTrace, ')
          ..write('scope: $scope')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode =>
      Object.hash(id, time, level, type, message, error, stackTrace, scope);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is i1.LogEntry &&
          other.id == this.id &&
          other.time == this.time &&
          other.level == this.level &&
          other.type == this.type &&
          other.message == this.message &&
          other.error == this.error &&
          other.stackTrace == this.stackTrace &&
          other.scope == this.scope);
}

class LogsCompanion extends i0.UpdateCompanion<i1.LogEntry> {
  final i0.Value<String> id;
  final i0.Value<DateTime> time;
  final i0.Value<String> level;
  final i0.Value<String> type;
  final i0.Value<String> message;
  final i0.Value<String?> error;
  final i0.Value<String?> stackTrace;
  final i0.Value<String> scope;
  final i0.Value<int> rowid;
  const LogsCompanion({
    this.id = const i0.Value.absent(),
    this.time = const i0.Value.absent(),
    this.level = const i0.Value.absent(),
    this.type = const i0.Value.absent(),
    this.message = const i0.Value.absent(),
    this.error = const i0.Value.absent(),
    this.stackTrace = const i0.Value.absent(),
    this.scope = const i0.Value.absent(),
    this.rowid = const i0.Value.absent(),
  });
  LogsCompanion.insert({
    required String id,
    required DateTime time,
    required String level,
    required String type,
    required String message,
    this.error = const i0.Value.absent(),
    this.stackTrace = const i0.Value.absent(),
    required String scope,
    this.rowid = const i0.Value.absent(),
  }) : id = i0.Value(id),
       time = i0.Value(time),
       level = i0.Value(level),
       type = i0.Value(type),
       message = i0.Value(message),
       scope = i0.Value(scope);
  static i0.Insertable<i1.LogEntry> custom({
    i0.Expression<String>? id,
    i0.Expression<DateTime>? time,
    i0.Expression<String>? level,
    i0.Expression<String>? type,
    i0.Expression<String>? message,
    i0.Expression<String>? error,
    i0.Expression<String>? stackTrace,
    i0.Expression<String>? scope,
    i0.Expression<int>? rowid,
  }) {
    return i0.RawValuesInsertable({
      if (id != null) 'id': id,
      if (time != null) 'time': time,
      if (level != null) 'level': level,
      if (type != null) 'type': type,
      if (message != null) 'message': message,
      if (error != null) 'error': error,
      if (stackTrace != null) 'stack_trace': stackTrace,
      if (scope != null) 'scope': scope,
      if (rowid != null) 'rowid': rowid,
    });
  }

  i1.LogsCompanion copyWith({
    i0.Value<String>? id,
    i0.Value<DateTime>? time,
    i0.Value<String>? level,
    i0.Value<String>? type,
    i0.Value<String>? message,
    i0.Value<String?>? error,
    i0.Value<String?>? stackTrace,
    i0.Value<String>? scope,
    i0.Value<int>? rowid,
  }) {
    return i1.LogsCompanion(
      id: id ?? this.id,
      time: time ?? this.time,
      level: level ?? this.level,
      type: type ?? this.type,
      message: message ?? this.message,
      error: error ?? this.error,
      stackTrace: stackTrace ?? this.stackTrace,
      scope: scope ?? this.scope,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, i0.Expression> toColumns(bool nullToAbsent) {
    final map = <String, i0.Expression>{};
    if (id.present) {
      map['id'] = i0.Variable<String>(id.value);
    }
    if (time.present) {
      map['time'] = i0.Variable<DateTime>(time.value);
    }
    if (level.present) {
      map['level'] = i0.Variable<String>(level.value);
    }
    if (type.present) {
      map['type'] = i0.Variable<String>(type.value);
    }
    if (message.present) {
      map['message'] = i0.Variable<String>(message.value);
    }
    if (error.present) {
      map['error'] = i0.Variable<String>(error.value);
    }
    if (stackTrace.present) {
      map['stack_trace'] = i0.Variable<String>(stackTrace.value);
    }
    if (scope.present) {
      map['scope'] = i0.Variable<String>(scope.value);
    }
    if (rowid.present) {
      map['rowid'] = i0.Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('LogsCompanion(')
          ..write('id: $id, ')
          ..write('time: $time, ')
          ..write('level: $level, ')
          ..write('type: $type, ')
          ..write('message: $message, ')
          ..write('error: $error, ')
          ..write('stackTrace: $stackTrace, ')
          ..write('scope: $scope, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}
