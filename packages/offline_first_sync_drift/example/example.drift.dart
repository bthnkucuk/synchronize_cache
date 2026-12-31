// dart format width=80
// ignore_for_file: type=lint
import 'package:drift/drift.dart' as i0;
import 'package:offline_first_sync_drift/src/tables/cursors.drift.dart' as i1;
import 'package:offline_first_sync_drift/src/tables/outbox_meta.drift.dart'
    as i2;
import 'package:offline_first_sync_drift/src/tables/outbox.drift.dart' as i3;

import 'example.drift.dart' as i4;
import 'example.dart' as i5;

typedef $$DailyFeelingsTableCreateCompanionBuilder =
    i4.DailyFeelingsCompanion Function({
      required DateTime updatedAt,
      i0.Value<DateTime?> deletedAt,
      i0.Value<DateTime?> deletedAtLocal,
      required String id,
      required DateTime date,
      i0.Value<int?> mood,
      i0.Value<int?> energy,
      i0.Value<String?> notes,
      i0.Value<int> rowid,
    });
typedef $$DailyFeelingsTableUpdateCompanionBuilder =
    i4.DailyFeelingsCompanion Function({
      i0.Value<DateTime> updatedAt,
      i0.Value<DateTime?> deletedAt,
      i0.Value<DateTime?> deletedAtLocal,
      i0.Value<String> id,
      i0.Value<DateTime> date,
      i0.Value<int?> mood,
      i0.Value<int?> energy,
      i0.Value<String?> notes,
      i0.Value<int> rowid,
    });

class $$DailyFeelingsTableFilterComposer
    extends i0.Composer<i0.GeneratedDatabase, i4.$DailyFeelingsTable> {
  $$DailyFeelingsTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  i0.ColumnFilters<DateTime> get updatedAt => $composableBuilder(
    column: $table.updatedAt,
    builder: (column) => i0.ColumnFilters(column),
  );

  i0.ColumnFilters<DateTime> get deletedAt => $composableBuilder(
    column: $table.deletedAt,
    builder: (column) => i0.ColumnFilters(column),
  );

  i0.ColumnFilters<DateTime> get deletedAtLocal => $composableBuilder(
    column: $table.deletedAtLocal,
    builder: (column) => i0.ColumnFilters(column),
  );

  i0.ColumnFilters<String> get id => $composableBuilder(
    column: $table.id,
    builder: (column) => i0.ColumnFilters(column),
  );

  i0.ColumnFilters<DateTime> get date => $composableBuilder(
    column: $table.date,
    builder: (column) => i0.ColumnFilters(column),
  );

  i0.ColumnFilters<int> get mood => $composableBuilder(
    column: $table.mood,
    builder: (column) => i0.ColumnFilters(column),
  );

  i0.ColumnFilters<int> get energy => $composableBuilder(
    column: $table.energy,
    builder: (column) => i0.ColumnFilters(column),
  );

  i0.ColumnFilters<String> get notes => $composableBuilder(
    column: $table.notes,
    builder: (column) => i0.ColumnFilters(column),
  );
}

class $$DailyFeelingsTableOrderingComposer
    extends i0.Composer<i0.GeneratedDatabase, i4.$DailyFeelingsTable> {
  $$DailyFeelingsTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  i0.ColumnOrderings<DateTime> get updatedAt => $composableBuilder(
    column: $table.updatedAt,
    builder: (column) => i0.ColumnOrderings(column),
  );

  i0.ColumnOrderings<DateTime> get deletedAt => $composableBuilder(
    column: $table.deletedAt,
    builder: (column) => i0.ColumnOrderings(column),
  );

  i0.ColumnOrderings<DateTime> get deletedAtLocal => $composableBuilder(
    column: $table.deletedAtLocal,
    builder: (column) => i0.ColumnOrderings(column),
  );

  i0.ColumnOrderings<String> get id => $composableBuilder(
    column: $table.id,
    builder: (column) => i0.ColumnOrderings(column),
  );

  i0.ColumnOrderings<DateTime> get date => $composableBuilder(
    column: $table.date,
    builder: (column) => i0.ColumnOrderings(column),
  );

  i0.ColumnOrderings<int> get mood => $composableBuilder(
    column: $table.mood,
    builder: (column) => i0.ColumnOrderings(column),
  );

  i0.ColumnOrderings<int> get energy => $composableBuilder(
    column: $table.energy,
    builder: (column) => i0.ColumnOrderings(column),
  );

  i0.ColumnOrderings<String> get notes => $composableBuilder(
    column: $table.notes,
    builder: (column) => i0.ColumnOrderings(column),
  );
}

class $$DailyFeelingsTableAnnotationComposer
    extends i0.Composer<i0.GeneratedDatabase, i4.$DailyFeelingsTable> {
  $$DailyFeelingsTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  i0.GeneratedColumn<DateTime> get updatedAt =>
      $composableBuilder(column: $table.updatedAt, builder: (column) => column);

  i0.GeneratedColumn<DateTime> get deletedAt =>
      $composableBuilder(column: $table.deletedAt, builder: (column) => column);

  i0.GeneratedColumn<DateTime> get deletedAtLocal => $composableBuilder(
    column: $table.deletedAtLocal,
    builder: (column) => column,
  );

  i0.GeneratedColumn<String> get id =>
      $composableBuilder(column: $table.id, builder: (column) => column);

  i0.GeneratedColumn<DateTime> get date =>
      $composableBuilder(column: $table.date, builder: (column) => column);

  i0.GeneratedColumn<int> get mood =>
      $composableBuilder(column: $table.mood, builder: (column) => column);

  i0.GeneratedColumn<int> get energy =>
      $composableBuilder(column: $table.energy, builder: (column) => column);

  i0.GeneratedColumn<String> get notes =>
      $composableBuilder(column: $table.notes, builder: (column) => column);
}

class $$DailyFeelingsTableTableManager
    extends
        i0.RootTableManager<
          i0.GeneratedDatabase,
          i4.$DailyFeelingsTable,
          i5.DailyFeeling,
          i4.$$DailyFeelingsTableFilterComposer,
          i4.$$DailyFeelingsTableOrderingComposer,
          i4.$$DailyFeelingsTableAnnotationComposer,
          $$DailyFeelingsTableCreateCompanionBuilder,
          $$DailyFeelingsTableUpdateCompanionBuilder,
          (
            i5.DailyFeeling,
            i0.BaseReferences<
              i0.GeneratedDatabase,
              i4.$DailyFeelingsTable,
              i5.DailyFeeling
            >,
          ),
          i5.DailyFeeling,
          i0.PrefetchHooks Function()
        > {
  $$DailyFeelingsTableTableManager(
    i0.GeneratedDatabase db,
    i4.$DailyFeelingsTable table,
  ) : super(
        i0.TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              i4.$$DailyFeelingsTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              i4.$$DailyFeelingsTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              i4.$$DailyFeelingsTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                i0.Value<DateTime> updatedAt = const i0.Value.absent(),
                i0.Value<DateTime?> deletedAt = const i0.Value.absent(),
                i0.Value<DateTime?> deletedAtLocal = const i0.Value.absent(),
                i0.Value<String> id = const i0.Value.absent(),
                i0.Value<DateTime> date = const i0.Value.absent(),
                i0.Value<int?> mood = const i0.Value.absent(),
                i0.Value<int?> energy = const i0.Value.absent(),
                i0.Value<String?> notes = const i0.Value.absent(),
                i0.Value<int> rowid = const i0.Value.absent(),
              }) => i4.DailyFeelingsCompanion(
                updatedAt: updatedAt,
                deletedAt: deletedAt,
                deletedAtLocal: deletedAtLocal,
                id: id,
                date: date,
                mood: mood,
                energy: energy,
                notes: notes,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required DateTime updatedAt,
                i0.Value<DateTime?> deletedAt = const i0.Value.absent(),
                i0.Value<DateTime?> deletedAtLocal = const i0.Value.absent(),
                required String id,
                required DateTime date,
                i0.Value<int?> mood = const i0.Value.absent(),
                i0.Value<int?> energy = const i0.Value.absent(),
                i0.Value<String?> notes = const i0.Value.absent(),
                i0.Value<int> rowid = const i0.Value.absent(),
              }) => i4.DailyFeelingsCompanion.insert(
                updatedAt: updatedAt,
                deletedAt: deletedAt,
                deletedAtLocal: deletedAtLocal,
                id: id,
                date: date,
                mood: mood,
                energy: energy,
                notes: notes,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable<i4.$DailyFeelingsTable, i5.DailyFeeling>(table),
                  i0.BaseReferences<
                    i0.GeneratedDatabase,
                    i4.$DailyFeelingsTable,
                    i5.DailyFeeling
                  >(db, table, e),
                ),
              )
              .toList(),
          prefetchHooksCallback: null,
        ),
      );
}

typedef $$DailyFeelingsTableProcessedTableManager =
    i0.ProcessedTableManager<
      i0.GeneratedDatabase,
      i4.$DailyFeelingsTable,
      i5.DailyFeeling,
      i4.$$DailyFeelingsTableFilterComposer,
      i4.$$DailyFeelingsTableOrderingComposer,
      i4.$$DailyFeelingsTableAnnotationComposer,
      $$DailyFeelingsTableCreateCompanionBuilder,
      $$DailyFeelingsTableUpdateCompanionBuilder,
      (
        i5.DailyFeeling,
        i0.BaseReferences<
          i0.GeneratedDatabase,
          i4.$DailyFeelingsTable,
          i5.DailyFeeling
        >,
      ),
      i5.DailyFeeling,
      i0.PrefetchHooks Function()
    >;

abstract class $AppDatabase extends i0.GeneratedDatabase {
  $AppDatabase(i0.QueryExecutor e) : super(e);
  $AppDatabaseManager get managers => $AppDatabaseManager(this);
  late final i1.$SyncCursorsTable syncCursors = i1.$SyncCursorsTable(this);
  late final i2.$SyncOutboxMetaTable syncOutboxMeta = i2.$SyncOutboxMetaTable(
    this,
  );
  late final i3.$SyncOutboxTable syncOutbox = i3.$SyncOutboxTable(this);
  late final i4.$DailyFeelingsTable dailyFeelings = i4.$DailyFeelingsTable(
    this,
  );
  @override
  Iterable<i0.TableInfo<i0.Table, Object?>> get allTables =>
      allSchemaEntities.whereType<i0.TableInfo<i0.Table, Object?>>();
  @override
  List<i0.DatabaseSchemaEntity> get allSchemaEntities => [
    syncCursors,
    syncOutboxMeta,
    syncOutbox,
    i3.idxSyncOutboxKindTs,
    i3.idxSyncOutboxTs,
    i3.idxSyncOutboxKindEntity,
    i3.idxSyncOutboxTryKind,
    dailyFeelings,
  ];
  @override
  i0.DriftDatabaseOptions get options =>
      const i0.DriftDatabaseOptions(storeDateTimeAsText: true);
}

class $AppDatabaseManager {
  final $AppDatabase _db;
  $AppDatabaseManager(this._db);
  i1.$$SyncCursorsTableTableManager get syncCursors =>
      i1.$$SyncCursorsTableTableManager(_db, _db.syncCursors);
  i2.$$SyncOutboxMetaTableTableManager get syncOutboxMeta =>
      i2.$$SyncOutboxMetaTableTableManager(_db, _db.syncOutboxMeta);
  i3.$$SyncOutboxTableTableManager get syncOutbox =>
      i3.$$SyncOutboxTableTableManager(_db, _db.syncOutbox);
  i4.$$DailyFeelingsTableTableManager get dailyFeelings =>
      i4.$$DailyFeelingsTableTableManager(_db, _db.dailyFeelings);
}

class $DailyFeelingsTable extends i5.DailyFeelings
    with i0.TableInfo<$DailyFeelingsTable, i5.DailyFeeling> {
  @override
  final i0.GeneratedDatabase attachedDatabase;
  final String? _alias;
  $DailyFeelingsTable(this.attachedDatabase, [this._alias]);
  static const i0.VerificationMeta _updatedAtMeta = const i0.VerificationMeta(
    'updatedAt',
  );
  @override
  late final i0.GeneratedColumn<DateTime> updatedAt =
      i0.GeneratedColumn<DateTime>(
        'updated_at',
        aliasedName,
        false,
        type: i0.DriftSqlType.dateTime,
        requiredDuringInsert: true,
      );
  static const i0.VerificationMeta _deletedAtMeta = const i0.VerificationMeta(
    'deletedAt',
  );
  @override
  late final i0.GeneratedColumn<DateTime> deletedAt =
      i0.GeneratedColumn<DateTime>(
        'deleted_at',
        aliasedName,
        true,
        type: i0.DriftSqlType.dateTime,
        requiredDuringInsert: false,
      );
  static const i0.VerificationMeta _deletedAtLocalMeta =
      const i0.VerificationMeta('deletedAtLocal');
  @override
  late final i0.GeneratedColumn<DateTime> deletedAtLocal =
      i0.GeneratedColumn<DateTime>(
        'deleted_at_local',
        aliasedName,
        true,
        type: i0.DriftSqlType.dateTime,
        requiredDuringInsert: false,
      );
  static const i0.VerificationMeta _idMeta = const i0.VerificationMeta('id');
  @override
  late final i0.GeneratedColumn<String> id = i0.GeneratedColumn<String>(
    'id',
    aliasedName,
    false,
    type: i0.DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const i0.VerificationMeta _dateMeta = const i0.VerificationMeta(
    'date',
  );
  @override
  late final i0.GeneratedColumn<DateTime> date = i0.GeneratedColumn<DateTime>(
    'date',
    aliasedName,
    false,
    type: i0.DriftSqlType.dateTime,
    requiredDuringInsert: true,
  );
  static const i0.VerificationMeta _moodMeta = const i0.VerificationMeta(
    'mood',
  );
  @override
  late final i0.GeneratedColumn<int> mood = i0.GeneratedColumn<int>(
    'mood',
    aliasedName,
    true,
    type: i0.DriftSqlType.int,
    requiredDuringInsert: false,
  );
  static const i0.VerificationMeta _energyMeta = const i0.VerificationMeta(
    'energy',
  );
  @override
  late final i0.GeneratedColumn<int> energy = i0.GeneratedColumn<int>(
    'energy',
    aliasedName,
    true,
    type: i0.DriftSqlType.int,
    requiredDuringInsert: false,
  );
  static const i0.VerificationMeta _notesMeta = const i0.VerificationMeta(
    'notes',
  );
  @override
  late final i0.GeneratedColumn<String> notes = i0.GeneratedColumn<String>(
    'notes',
    aliasedName,
    true,
    type: i0.DriftSqlType.string,
    requiredDuringInsert: false,
  );
  @override
  List<i0.GeneratedColumn> get $columns => [
    updatedAt,
    deletedAt,
    deletedAtLocal,
    id,
    date,
    mood,
    energy,
    notes,
  ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'daily_feelings';
  @override
  i0.VerificationContext validateIntegrity(
    i0.Insertable<i5.DailyFeeling> instance, {
    bool isInserting = false,
  }) {
    final context = i0.VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('updated_at')) {
      context.handle(
        _updatedAtMeta,
        updatedAt.isAcceptableOrUnknown(data['updated_at']!, _updatedAtMeta),
      );
    } else if (isInserting) {
      context.missing(_updatedAtMeta);
    }
    if (data.containsKey('deleted_at')) {
      context.handle(
        _deletedAtMeta,
        deletedAt.isAcceptableOrUnknown(data['deleted_at']!, _deletedAtMeta),
      );
    }
    if (data.containsKey('deleted_at_local')) {
      context.handle(
        _deletedAtLocalMeta,
        deletedAtLocal.isAcceptableOrUnknown(
          data['deleted_at_local']!,
          _deletedAtLocalMeta,
        ),
      );
    }
    if (data.containsKey('id')) {
      context.handle(_idMeta, id.isAcceptableOrUnknown(data['id']!, _idMeta));
    } else if (isInserting) {
      context.missing(_idMeta);
    }
    if (data.containsKey('date')) {
      context.handle(
        _dateMeta,
        date.isAcceptableOrUnknown(data['date']!, _dateMeta),
      );
    } else if (isInserting) {
      context.missing(_dateMeta);
    }
    if (data.containsKey('mood')) {
      context.handle(
        _moodMeta,
        mood.isAcceptableOrUnknown(data['mood']!, _moodMeta),
      );
    }
    if (data.containsKey('energy')) {
      context.handle(
        _energyMeta,
        energy.isAcceptableOrUnknown(data['energy']!, _energyMeta),
      );
    }
    if (data.containsKey('notes')) {
      context.handle(
        _notesMeta,
        notes.isAcceptableOrUnknown(data['notes']!, _notesMeta),
      );
    }
    return context;
  }

  @override
  Set<i0.GeneratedColumn> get $primaryKey => {id};
  @override
  i5.DailyFeeling map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return i5.DailyFeeling(
      id: attachedDatabase.typeMapping.read(
        i0.DriftSqlType.string,
        data['${effectivePrefix}id'],
      )!,
      updatedAt: attachedDatabase.typeMapping.read(
        i0.DriftSqlType.dateTime,
        data['${effectivePrefix}updated_at'],
      )!,
      deletedAt: attachedDatabase.typeMapping.read(
        i0.DriftSqlType.dateTime,
        data['${effectivePrefix}deleted_at'],
      ),
      deletedAtLocal: attachedDatabase.typeMapping.read(
        i0.DriftSqlType.dateTime,
        data['${effectivePrefix}deleted_at_local'],
      ),
      date: attachedDatabase.typeMapping.read(
        i0.DriftSqlType.dateTime,
        data['${effectivePrefix}date'],
      )!,
      mood: attachedDatabase.typeMapping.read(
        i0.DriftSqlType.int,
        data['${effectivePrefix}mood'],
      ),
      energy: attachedDatabase.typeMapping.read(
        i0.DriftSqlType.int,
        data['${effectivePrefix}energy'],
      ),
      notes: attachedDatabase.typeMapping.read(
        i0.DriftSqlType.string,
        data['${effectivePrefix}notes'],
      ),
    );
  }

  @override
  $DailyFeelingsTable createAlias(String alias) {
    return $DailyFeelingsTable(attachedDatabase, alias);
  }
}

class DailyFeelingsCompanion extends i0.UpdateCompanion<i5.DailyFeeling> {
  final i0.Value<DateTime> updatedAt;
  final i0.Value<DateTime?> deletedAt;
  final i0.Value<DateTime?> deletedAtLocal;
  final i0.Value<String> id;
  final i0.Value<DateTime> date;
  final i0.Value<int?> mood;
  final i0.Value<int?> energy;
  final i0.Value<String?> notes;
  final i0.Value<int> rowid;
  const DailyFeelingsCompanion({
    this.updatedAt = const i0.Value.absent(),
    this.deletedAt = const i0.Value.absent(),
    this.deletedAtLocal = const i0.Value.absent(),
    this.id = const i0.Value.absent(),
    this.date = const i0.Value.absent(),
    this.mood = const i0.Value.absent(),
    this.energy = const i0.Value.absent(),
    this.notes = const i0.Value.absent(),
    this.rowid = const i0.Value.absent(),
  });
  DailyFeelingsCompanion.insert({
    required DateTime updatedAt,
    this.deletedAt = const i0.Value.absent(),
    this.deletedAtLocal = const i0.Value.absent(),
    required String id,
    required DateTime date,
    this.mood = const i0.Value.absent(),
    this.energy = const i0.Value.absent(),
    this.notes = const i0.Value.absent(),
    this.rowid = const i0.Value.absent(),
  }) : updatedAt = i0.Value(updatedAt),
       id = i0.Value(id),
       date = i0.Value(date);
  static i0.Insertable<i5.DailyFeeling> custom({
    i0.Expression<DateTime>? updatedAt,
    i0.Expression<DateTime>? deletedAt,
    i0.Expression<DateTime>? deletedAtLocal,
    i0.Expression<String>? id,
    i0.Expression<DateTime>? date,
    i0.Expression<int>? mood,
    i0.Expression<int>? energy,
    i0.Expression<String>? notes,
    i0.Expression<int>? rowid,
  }) {
    return i0.RawValuesInsertable({
      if (updatedAt != null) 'updated_at': updatedAt,
      if (deletedAt != null) 'deleted_at': deletedAt,
      if (deletedAtLocal != null) 'deleted_at_local': deletedAtLocal,
      if (id != null) 'id': id,
      if (date != null) 'date': date,
      if (mood != null) 'mood': mood,
      if (energy != null) 'energy': energy,
      if (notes != null) 'notes': notes,
      if (rowid != null) 'rowid': rowid,
    });
  }

  i4.DailyFeelingsCompanion copyWith({
    i0.Value<DateTime>? updatedAt,
    i0.Value<DateTime?>? deletedAt,
    i0.Value<DateTime?>? deletedAtLocal,
    i0.Value<String>? id,
    i0.Value<DateTime>? date,
    i0.Value<int?>? mood,
    i0.Value<int?>? energy,
    i0.Value<String?>? notes,
    i0.Value<int>? rowid,
  }) {
    return i4.DailyFeelingsCompanion(
      updatedAt: updatedAt ?? this.updatedAt,
      deletedAt: deletedAt ?? this.deletedAt,
      deletedAtLocal: deletedAtLocal ?? this.deletedAtLocal,
      id: id ?? this.id,
      date: date ?? this.date,
      mood: mood ?? this.mood,
      energy: energy ?? this.energy,
      notes: notes ?? this.notes,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, i0.Expression> toColumns(bool nullToAbsent) {
    final map = <String, i0.Expression>{};
    if (updatedAt.present) {
      map['updated_at'] = i0.Variable<DateTime>(updatedAt.value);
    }
    if (deletedAt.present) {
      map['deleted_at'] = i0.Variable<DateTime>(deletedAt.value);
    }
    if (deletedAtLocal.present) {
      map['deleted_at_local'] = i0.Variable<DateTime>(deletedAtLocal.value);
    }
    if (id.present) {
      map['id'] = i0.Variable<String>(id.value);
    }
    if (date.present) {
      map['date'] = i0.Variable<DateTime>(date.value);
    }
    if (mood.present) {
      map['mood'] = i0.Variable<int>(mood.value);
    }
    if (energy.present) {
      map['energy'] = i0.Variable<int>(energy.value);
    }
    if (notes.present) {
      map['notes'] = i0.Variable<String>(notes.value);
    }
    if (rowid.present) {
      map['rowid'] = i0.Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('DailyFeelingsCompanion(')
          ..write('updatedAt: $updatedAt, ')
          ..write('deletedAt: $deletedAt, ')
          ..write('deletedAtLocal: $deletedAtLocal, ')
          ..write('id: $id, ')
          ..write('date: $date, ')
          ..write('mood: $mood, ')
          ..write('energy: $energy, ')
          ..write('notes: $notes, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class _$DailyFeelingInsertable implements i0.Insertable<i5.DailyFeeling> {
  i5.DailyFeeling _object;
  _$DailyFeelingInsertable(this._object);
  @override
  Map<String, i0.Expression> toColumns(bool nullToAbsent) {
    return i4.DailyFeelingsCompanion(
      updatedAt: i0.Value(_object.updatedAt),
      deletedAt: i0.Value(_object.deletedAt),
      deletedAtLocal: i0.Value(_object.deletedAtLocal),
      id: i0.Value(_object.id),
      date: i0.Value(_object.date),
      mood: i0.Value(_object.mood),
      energy: i0.Value(_object.energy),
      notes: i0.Value(_object.notes),
    ).toColumns(false);
  }
}

extension DailyFeelingToInsertable on i5.DailyFeeling {
  _$DailyFeelingInsertable toInsertable() {
    return _$DailyFeelingInsertable(this);
  }
}
