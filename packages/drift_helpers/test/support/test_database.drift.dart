// dart format width=80
// ignore_for_file: type=lint
import 'package:drift/drift.dart' as i0;

import 'test_database.drift.dart' as i1;
import 'test_database.dart' as i2;

import 'package:drift/src/runtime/query_builder/query_builder.dart' as i3;
import 'package:drift_helpers/src/converters/json_converter.dart' as i4;
import 'package:drift_helpers/src/converters/json_list_converter.dart' as i5;
import 'package:drift_helpers/src/converters/list_int_converter.dart' as i6;
import 'package:drift_helpers/src/converters/list_string_converter.dart' as i7;

typedef $$DocumentsTableCreateCompanionBuilder =
    i1.DocumentsCompanion Function({
      required String id,
      i0.Value<Map<String, Object?>> meta,
      i0.Value<List<Map<String, Object?>>> blocks,
      i0.Value<List<int>> counts,
      i0.Value<List<String>> tags,
      i0.Value<Map<String, Object?>?> metaOrNull,
      i0.Value<List<Map<String, Object?>>?> blocksOrNull,
      i0.Value<List<int>?> countsOrNull,
      i0.Value<List<String>?> tagsOrNull,
      i0.Value<int> rowid,
    });
typedef $$DocumentsTableUpdateCompanionBuilder =
    i1.DocumentsCompanion Function({
      i0.Value<String> id,
      i0.Value<Map<String, Object?>> meta,
      i0.Value<List<Map<String, Object?>>> blocks,
      i0.Value<List<int>> counts,
      i0.Value<List<String>> tags,
      i0.Value<Map<String, Object?>?> metaOrNull,
      i0.Value<List<Map<String, Object?>>?> blocksOrNull,
      i0.Value<List<int>?> countsOrNull,
      i0.Value<List<String>?> tagsOrNull,
      i0.Value<int> rowid,
    });

class $$DocumentsTableFilterComposer
    extends i0.Composer<i0.GeneratedDatabase, i1.$DocumentsTable> {
  $$DocumentsTableFilterComposer({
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

  i0.ColumnWithTypeConverterFilters<
    Map<String, Object?>,
    Map<String, Object>,
    String
  >
  get meta => $composableBuilder(
    column: $table.meta,
    builder: (column) => i0.ColumnWithTypeConverterFilters(column),
  );

  i0.ColumnWithTypeConverterFilters<
    List<Map<String, Object?>>,
    List<Map<String, Object>>,
    String
  >
  get blocks => $composableBuilder(
    column: $table.blocks,
    builder: (column) => i0.ColumnWithTypeConverterFilters(column),
  );

  i0.ColumnWithTypeConverterFilters<List<int>, List<int>, String> get counts =>
      $composableBuilder(
        column: $table.counts,
        builder: (column) => i0.ColumnWithTypeConverterFilters(column),
      );

  i0.ColumnWithTypeConverterFilters<List<String>, List<String>, String>
  get tags => $composableBuilder(
    column: $table.tags,
    builder: (column) => i0.ColumnWithTypeConverterFilters(column),
  );

  i0.ColumnWithTypeConverterFilters<
    Map<String, Object?>?,
    Map<String, Object>?,
    String
  >
  get metaOrNull => $composableBuilder(
    column: $table.metaOrNull,
    builder: (column) => i0.ColumnWithTypeConverterFilters(column),
  );

  i0.ColumnWithTypeConverterFilters<
    List<Map<String, Object?>>?,
    List<Map<String, Object>>?,
    String
  >
  get blocksOrNull => $composableBuilder(
    column: $table.blocksOrNull,
    builder: (column) => i0.ColumnWithTypeConverterFilters(column),
  );

  i0.ColumnWithTypeConverterFilters<List<int>?, List<int>, String>
  get countsOrNull => $composableBuilder(
    column: $table.countsOrNull,
    builder: (column) => i0.ColumnWithTypeConverterFilters(column),
  );

  i0.ColumnWithTypeConverterFilters<List<String>?, List<String>, String>
  get tagsOrNull => $composableBuilder(
    column: $table.tagsOrNull,
    builder: (column) => i0.ColumnWithTypeConverterFilters(column),
  );
}

class $$DocumentsTableOrderingComposer
    extends i0.Composer<i0.GeneratedDatabase, i1.$DocumentsTable> {
  $$DocumentsTableOrderingComposer({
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

  i0.ColumnOrderings<String> get meta => $composableBuilder(
    column: $table.meta,
    builder: (column) => i0.ColumnOrderings(column),
  );

  i0.ColumnOrderings<String> get blocks => $composableBuilder(
    column: $table.blocks,
    builder: (column) => i0.ColumnOrderings(column),
  );

  i0.ColumnOrderings<String> get counts => $composableBuilder(
    column: $table.counts,
    builder: (column) => i0.ColumnOrderings(column),
  );

  i0.ColumnOrderings<String> get tags => $composableBuilder(
    column: $table.tags,
    builder: (column) => i0.ColumnOrderings(column),
  );

  i0.ColumnOrderings<String> get metaOrNull => $composableBuilder(
    column: $table.metaOrNull,
    builder: (column) => i0.ColumnOrderings(column),
  );

  i0.ColumnOrderings<String> get blocksOrNull => $composableBuilder(
    column: $table.blocksOrNull,
    builder: (column) => i0.ColumnOrderings(column),
  );

  i0.ColumnOrderings<String> get countsOrNull => $composableBuilder(
    column: $table.countsOrNull,
    builder: (column) => i0.ColumnOrderings(column),
  );

  i0.ColumnOrderings<String> get tagsOrNull => $composableBuilder(
    column: $table.tagsOrNull,
    builder: (column) => i0.ColumnOrderings(column),
  );
}

class $$DocumentsTableAnnotationComposer
    extends i0.Composer<i0.GeneratedDatabase, i1.$DocumentsTable> {
  $$DocumentsTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  i0.GeneratedColumn<String> get id =>
      $composableBuilder(column: $table.id, builder: (column) => column);

  i0.GeneratedColumnWithTypeConverter<Map<String, Object?>, String> get meta =>
      $composableBuilder(column: $table.meta, builder: (column) => column);

  i0.GeneratedColumnWithTypeConverter<List<Map<String, Object?>>, String>
  get blocks =>
      $composableBuilder(column: $table.blocks, builder: (column) => column);

  i0.GeneratedColumnWithTypeConverter<List<int>, String> get counts =>
      $composableBuilder(column: $table.counts, builder: (column) => column);

  i0.GeneratedColumnWithTypeConverter<List<String>, String> get tags =>
      $composableBuilder(column: $table.tags, builder: (column) => column);

  i0.GeneratedColumnWithTypeConverter<Map<String, Object?>?, String>
  get metaOrNull => $composableBuilder(
    column: $table.metaOrNull,
    builder: (column) => column,
  );

  i0.GeneratedColumnWithTypeConverter<List<Map<String, Object?>>?, String>
  get blocksOrNull => $composableBuilder(
    column: $table.blocksOrNull,
    builder: (column) => column,
  );

  i0.GeneratedColumnWithTypeConverter<List<int>?, String> get countsOrNull =>
      $composableBuilder(
        column: $table.countsOrNull,
        builder: (column) => column,
      );

  i0.GeneratedColumnWithTypeConverter<List<String>?, String> get tagsOrNull =>
      $composableBuilder(
        column: $table.tagsOrNull,
        builder: (column) => column,
      );
}

class $$DocumentsTableTableManager
    extends
        i0.RootTableManager<
          i0.GeneratedDatabase,
          i1.$DocumentsTable,
          i1.Document,
          i1.$$DocumentsTableFilterComposer,
          i1.$$DocumentsTableOrderingComposer,
          i1.$$DocumentsTableAnnotationComposer,
          $$DocumentsTableCreateCompanionBuilder,
          $$DocumentsTableUpdateCompanionBuilder,
          (
            i1.Document,
            i0.BaseReferences<
              i0.GeneratedDatabase,
              i1.$DocumentsTable,
              i1.Document
            >,
          ),
          i1.Document,
          i0.PrefetchHooks Function()
        > {
  $$DocumentsTableTableManager(
    i0.GeneratedDatabase db,
    i1.$DocumentsTable table,
  ) : super(
        i0.TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              i1.$$DocumentsTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              i1.$$DocumentsTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              i1.$$DocumentsTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                i0.Value<String> id = const i0.Value.absent(),
                i0.Value<Map<String, Object?>> meta = const i0.Value.absent(),
                i0.Value<List<Map<String, Object?>>> blocks =
                    const i0.Value.absent(),
                i0.Value<List<int>> counts = const i0.Value.absent(),
                i0.Value<List<String>> tags = const i0.Value.absent(),
                i0.Value<Map<String, Object?>?> metaOrNull =
                    const i0.Value.absent(),
                i0.Value<List<Map<String, Object?>>?> blocksOrNull =
                    const i0.Value.absent(),
                i0.Value<List<int>?> countsOrNull = const i0.Value.absent(),
                i0.Value<List<String>?> tagsOrNull = const i0.Value.absent(),
                i0.Value<int> rowid = const i0.Value.absent(),
              }) => i1.DocumentsCompanion(
                id: id,
                meta: meta,
                blocks: blocks,
                counts: counts,
                tags: tags,
                metaOrNull: metaOrNull,
                blocksOrNull: blocksOrNull,
                countsOrNull: countsOrNull,
                tagsOrNull: tagsOrNull,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String id,
                i0.Value<Map<String, Object?>> meta = const i0.Value.absent(),
                i0.Value<List<Map<String, Object?>>> blocks =
                    const i0.Value.absent(),
                i0.Value<List<int>> counts = const i0.Value.absent(),
                i0.Value<List<String>> tags = const i0.Value.absent(),
                i0.Value<Map<String, Object?>?> metaOrNull =
                    const i0.Value.absent(),
                i0.Value<List<Map<String, Object?>>?> blocksOrNull =
                    const i0.Value.absent(),
                i0.Value<List<int>?> countsOrNull = const i0.Value.absent(),
                i0.Value<List<String>?> tagsOrNull = const i0.Value.absent(),
                i0.Value<int> rowid = const i0.Value.absent(),
              }) => i1.DocumentsCompanion.insert(
                id: id,
                meta: meta,
                blocks: blocks,
                counts: counts,
                tags: tags,
                metaOrNull: metaOrNull,
                blocksOrNull: blocksOrNull,
                countsOrNull: countsOrNull,
                tagsOrNull: tagsOrNull,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable<i1.$DocumentsTable, i1.Document>(table),
                  i0.BaseReferences<
                    i0.GeneratedDatabase,
                    i1.$DocumentsTable,
                    i1.Document
                  >(db, table, e),
                ),
              )
              .toList(),
          prefetchHooksCallback: null,
        ),
      );
}

typedef $$DocumentsTableProcessedTableManager =
    i0.ProcessedTableManager<
      i0.GeneratedDatabase,
      i1.$DocumentsTable,
      i1.Document,
      i1.$$DocumentsTableFilterComposer,
      i1.$$DocumentsTableOrderingComposer,
      i1.$$DocumentsTableAnnotationComposer,
      $$DocumentsTableCreateCompanionBuilder,
      $$DocumentsTableUpdateCompanionBuilder,
      (
        i1.Document,
        i0.BaseReferences<
          i0.GeneratedDatabase,
          i1.$DocumentsTable,
          i1.Document
        >,
      ),
      i1.Document,
      i0.PrefetchHooks Function()
    >;
typedef $$RecipesTableCreateCompanionBuilder = i1.RecipesCompanion Function({
  required String id,
  required Map<String, Object?> settings,
  i0.Value<List<Map<String, Object?>>?> blocks,
  required List<int> counts,
  i0.Value<List<String>?> tags,
  i0.Value<i2.Preferences?> preferences,
  i0.Value<int> rowid,
});
typedef $$RecipesTableUpdateCompanionBuilder = i1.RecipesCompanion Function({
  i0.Value<String> id,
  i0.Value<Map<String, Object?>> settings,
  i0.Value<List<Map<String, Object?>>?> blocks,
  i0.Value<List<int>> counts,
  i0.Value<List<String>?> tags,
  i0.Value<i2.Preferences?> preferences,
  i0.Value<int> rowid,
});

class $$RecipesTableFilterComposer
    extends i0.Composer<i0.GeneratedDatabase, i1.$RecipesTable> {
  $$RecipesTableFilterComposer({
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

  i0.ColumnWithTypeConverterFilters<
    Map<String, Object?>,
    Map<String, Object>,
    String
  >
  get settings => $composableBuilder(
    column: $table.settings,
    builder: (column) => i0.ColumnWithTypeConverterFilters(column),
  );

  i0.ColumnWithTypeConverterFilters<
    List<Map<String, Object?>>?,
    List<Map<String, Object>>?,
    String
  >
  get blocks => $composableBuilder(
    column: $table.blocks,
    builder: (column) => i0.ColumnWithTypeConverterFilters(column),
  );

  i0.ColumnWithTypeConverterFilters<List<int>, List<int>, String> get counts =>
      $composableBuilder(
        column: $table.counts,
        builder: (column) => i0.ColumnWithTypeConverterFilters(column),
      );

  i0.ColumnWithTypeConverterFilters<List<String>?, List<String>, String>
  get tags => $composableBuilder(
    column: $table.tags,
    builder: (column) => i0.ColumnWithTypeConverterFilters(column),
  );

  i0.ColumnWithTypeConverterFilters<i2.Preferences?, i2.Preferences, String>
  get preferences => $composableBuilder(
    column: $table.preferences,
    builder: (column) => i0.ColumnWithTypeConverterFilters(column),
  );
}

class $$RecipesTableOrderingComposer
    extends i0.Composer<i0.GeneratedDatabase, i1.$RecipesTable> {
  $$RecipesTableOrderingComposer({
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

  i0.ColumnOrderings<String> get settings => $composableBuilder(
    column: $table.settings,
    builder: (column) => i0.ColumnOrderings(column),
  );

  i0.ColumnOrderings<String> get blocks => $composableBuilder(
    column: $table.blocks,
    builder: (column) => i0.ColumnOrderings(column),
  );

  i0.ColumnOrderings<String> get counts => $composableBuilder(
    column: $table.counts,
    builder: (column) => i0.ColumnOrderings(column),
  );

  i0.ColumnOrderings<String> get tags => $composableBuilder(
    column: $table.tags,
    builder: (column) => i0.ColumnOrderings(column),
  );

  i0.ColumnOrderings<String> get preferences => $composableBuilder(
    column: $table.preferences,
    builder: (column) => i0.ColumnOrderings(column),
  );
}

class $$RecipesTableAnnotationComposer
    extends i0.Composer<i0.GeneratedDatabase, i1.$RecipesTable> {
  $$RecipesTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  i0.GeneratedColumn<String> get id =>
      $composableBuilder(column: $table.id, builder: (column) => column);

  i0.GeneratedColumnWithTypeConverter<Map<String, Object?>, String>
  get settings =>
      $composableBuilder(column: $table.settings, builder: (column) => column);

  i0.GeneratedColumnWithTypeConverter<List<Map<String, Object?>>?, String>
  get blocks =>
      $composableBuilder(column: $table.blocks, builder: (column) => column);

  i0.GeneratedColumnWithTypeConverter<List<int>, String> get counts =>
      $composableBuilder(column: $table.counts, builder: (column) => column);

  i0.GeneratedColumnWithTypeConverter<List<String>?, String> get tags =>
      $composableBuilder(column: $table.tags, builder: (column) => column);

  i0.GeneratedColumnWithTypeConverter<i2.Preferences?, String>
  get preferences => $composableBuilder(
    column: $table.preferences,
    builder: (column) => column,
  );
}

class $$RecipesTableTableManager
    extends
        i0.RootTableManager<
          i0.GeneratedDatabase,
          i1.$RecipesTable,
          i1.Recipe,
          i1.$$RecipesTableFilterComposer,
          i1.$$RecipesTableOrderingComposer,
          i1.$$RecipesTableAnnotationComposer,
          $$RecipesTableCreateCompanionBuilder,
          $$RecipesTableUpdateCompanionBuilder,
          (
            i1.Recipe,
            i0.BaseReferences<
              i0.GeneratedDatabase,
              i1.$RecipesTable,
              i1.Recipe
            >,
          ),
          i1.Recipe,
          i0.PrefetchHooks Function()
        > {
  $$RecipesTableTableManager(i0.GeneratedDatabase db, i1.$RecipesTable table)
    : super(
        i0.TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              i1.$$RecipesTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              i1.$$RecipesTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              i1.$$RecipesTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                i0.Value<String> id = const i0.Value.absent(),
                i0.Value<Map<String, Object?>> settings =
                    const i0.Value.absent(),
                i0.Value<List<Map<String, Object?>>?> blocks =
                    const i0.Value.absent(),
                i0.Value<List<int>> counts = const i0.Value.absent(),
                i0.Value<List<String>?> tags = const i0.Value.absent(),
                i0.Value<i2.Preferences?> preferences = const i0.Value.absent(),
                i0.Value<int> rowid = const i0.Value.absent(),
              }) => i1.RecipesCompanion(
                id: id,
                settings: settings,
                blocks: blocks,
                counts: counts,
                tags: tags,
                preferences: preferences,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String id,
                required Map<String, Object?> settings,
                i0.Value<List<Map<String, Object?>>?> blocks =
                    const i0.Value.absent(),
                required List<int> counts,
                i0.Value<List<String>?> tags = const i0.Value.absent(),
                i0.Value<i2.Preferences?> preferences = const i0.Value.absent(),
                i0.Value<int> rowid = const i0.Value.absent(),
              }) => i1.RecipesCompanion.insert(
                id: id,
                settings: settings,
                blocks: blocks,
                counts: counts,
                tags: tags,
                preferences: preferences,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable<i1.$RecipesTable, i1.Recipe>(table),
                  i0.BaseReferences<
                    i0.GeneratedDatabase,
                    i1.$RecipesTable,
                    i1.Recipe
                  >(db, table, e),
                ),
              )
              .toList(),
          prefetchHooksCallback: null,
        ),
      );
}

typedef $$RecipesTableProcessedTableManager =
    i0.ProcessedTableManager<
      i0.GeneratedDatabase,
      i1.$RecipesTable,
      i1.Recipe,
      i1.$$RecipesTableFilterComposer,
      i1.$$RecipesTableOrderingComposer,
      i1.$$RecipesTableAnnotationComposer,
      $$RecipesTableCreateCompanionBuilder,
      $$RecipesTableUpdateCompanionBuilder,
      (
        i1.Recipe,
        i0.BaseReferences<i0.GeneratedDatabase, i1.$RecipesTable, i1.Recipe>,
      ),
      i1.Recipe,
      i0.PrefetchHooks Function()
    >;

abstract class $TestDatabase extends i0.GeneratedDatabase {
  $TestDatabase(i0.QueryExecutor e) : super(e);
  $TestDatabaseManager get managers => $TestDatabaseManager(this);
  late final i1.$DocumentsTable documents = i1.$DocumentsTable(this);
  late final i1.$RecipesTable recipes = i1.$RecipesTable(this);
  @override
  Iterable<i0.TableInfo<i0.Table, Object?>> get allTables =>
      allSchemaEntities.whereType<i0.TableInfo<i0.Table, Object?>>();
  @override
  List<i0.DatabaseSchemaEntity> get allSchemaEntities => [documents, recipes];
  @override
  i0.DriftDatabaseOptions get options =>
      const i0.DriftDatabaseOptions(storeDateTimeAsText: true);
}

class $TestDatabaseManager {
  final $TestDatabase _db;
  $TestDatabaseManager(this._db);
  i1.$$DocumentsTableTableManager get documents =>
      i1.$$DocumentsTableTableManager(_db, _db.documents);
  i1.$$RecipesTableTableManager get recipes =>
      i1.$$RecipesTableTableManager(_db, _db.recipes);
}

class $DocumentsTable extends i2.Documents
    with i0.TableInfo<$DocumentsTable, i1.Document> {
  @override
  final i0.GeneratedDatabase attachedDatabase;
  final String? _alias;
  $DocumentsTable(this.attachedDatabase, [this._alias]);
  static const i0.VerificationMeta _idMeta = const i0.VerificationMeta('id');
  @override
  late final i0.GeneratedColumn<String> id = i0.GeneratedColumn<String>(
    'id',
    aliasedName,
    false,
    type: i0.DriftSqlType.string,
    requiredDuringInsert: true,
  );
  @override
  late final i0.GeneratedColumnWithTypeConverter<Map<String, Object?>, String>
  meta = i0.GeneratedColumn<String>(
    'meta',
    aliasedName,
    false,
    type: i0.DriftSqlType.string,
    requiredDuringInsert: false,
    defaultValue: const i3.Constant('{}'),
  ).withConverter<Map<String, Object?>>(i1.$DocumentsTable.$convertermeta);
  @override
  late final i0.GeneratedColumnWithTypeConverter<
    List<Map<String, Object?>>,
    String
  >
  blocks =
      i0.GeneratedColumn<String>(
        'blocks',
        aliasedName,
        false,
        type: i0.DriftSqlType.string,
        requiredDuringInsert: false,
        defaultValue: const i3.Constant('[]'),
      ).withConverter<List<Map<String, Object?>>>(
        i1.$DocumentsTable.$converterblocks,
      );
  @override
  late final i0.GeneratedColumnWithTypeConverter<List<int>, String> counts =
      i0.GeneratedColumn<String>(
        'counts',
        aliasedName,
        false,
        type: i0.DriftSqlType.string,
        requiredDuringInsert: false,
        defaultValue: const i3.Constant('[]'),
      ).withConverter<List<int>>(i1.$DocumentsTable.$convertercounts);
  @override
  late final i0.GeneratedColumnWithTypeConverter<List<String>, String> tags =
      i0.GeneratedColumn<String>(
        'tags',
        aliasedName,
        false,
        type: i0.DriftSqlType.string,
        requiredDuringInsert: false,
        defaultValue: const i3.Constant('[]'),
      ).withConverter<List<String>>(i1.$DocumentsTable.$convertertags);
  @override
  late final i0.GeneratedColumnWithTypeConverter<Map<String, Object?>?, String>
  metaOrNull =
      i0.GeneratedColumn<String>(
        'meta_or_null',
        aliasedName,
        true,
        type: i0.DriftSqlType.string,
        requiredDuringInsert: false,
      ).withConverter<Map<String, Object?>?>(
        i1.$DocumentsTable.$convertermetaOrNulln,
      );
  @override
  late final i0.GeneratedColumnWithTypeConverter<
    List<Map<String, Object?>>?,
    String
  >
  blocksOrNull =
      i0.GeneratedColumn<String>(
        'blocks_or_null',
        aliasedName,
        true,
        type: i0.DriftSqlType.string,
        requiredDuringInsert: false,
      ).withConverter<List<Map<String, Object?>>?>(
        i1.$DocumentsTable.$converterblocksOrNulln,
      );
  @override
  late final i0.GeneratedColumnWithTypeConverter<List<int>?, String>
  countsOrNull = i0.GeneratedColumn<String>(
    'counts_or_null',
    aliasedName,
    true,
    type: i0.DriftSqlType.string,
    requiredDuringInsert: false,
  ).withConverter<List<int>?>(i1.$DocumentsTable.$convertercountsOrNulln);
  @override
  late final i0.GeneratedColumnWithTypeConverter<List<String>?, String>
  tagsOrNull = i0.GeneratedColumn<String>(
    'tags_or_null',
    aliasedName,
    true,
    type: i0.DriftSqlType.string,
    requiredDuringInsert: false,
    defaultValue: const i3.Constant('[]'),
  ).withConverter<List<String>?>(i1.$DocumentsTable.$convertertagsOrNulln);
  @override
  List<i0.GeneratedColumn> get $columns => [
    id,
    meta,
    blocks,
    counts,
    tags,
    metaOrNull,
    blocksOrNull,
    countsOrNull,
    tagsOrNull,
  ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'documents';
  @override
  i0.VerificationContext validateIntegrity(
    i0.Insertable<i1.Document> instance, {
    bool isInserting = false,
  }) {
    final context = i0.VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('id')) {
      context.handle(_idMeta, id.isAcceptableOrUnknown(data['id']!, _idMeta));
    } else if (isInserting) {
      context.missing(_idMeta);
    }
    return context;
  }

  @override
  Set<i0.GeneratedColumn> get $primaryKey => {id};
  @override
  i1.Document map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return i1.Document(
      id: attachedDatabase.typeMapping.read(
        i0.DriftSqlType.string,
        data['${effectivePrefix}id'],
      )!,
      meta: i1.$DocumentsTable.$convertermeta.fromSql(
        attachedDatabase.typeMapping.read(
          i0.DriftSqlType.string,
          data['${effectivePrefix}meta'],
        )!,
      ),
      blocks: i1.$DocumentsTable.$converterblocks.fromSql(
        attachedDatabase.typeMapping.read(
          i0.DriftSqlType.string,
          data['${effectivePrefix}blocks'],
        )!,
      ),
      counts: i1.$DocumentsTable.$convertercounts.fromSql(
        attachedDatabase.typeMapping.read(
          i0.DriftSqlType.string,
          data['${effectivePrefix}counts'],
        )!,
      ),
      tags: i1.$DocumentsTable.$convertertags.fromSql(
        attachedDatabase.typeMapping.read(
          i0.DriftSqlType.string,
          data['${effectivePrefix}tags'],
        )!,
      ),
      metaOrNull: i1.$DocumentsTable.$convertermetaOrNulln.fromSql(
        attachedDatabase.typeMapping.read(
          i0.DriftSqlType.string,
          data['${effectivePrefix}meta_or_null'],
        ),
      ),
      blocksOrNull: i1.$DocumentsTable.$converterblocksOrNulln.fromSql(
        attachedDatabase.typeMapping.read(
          i0.DriftSqlType.string,
          data['${effectivePrefix}blocks_or_null'],
        ),
      ),
      countsOrNull: i1.$DocumentsTable.$convertercountsOrNulln.fromSql(
        attachedDatabase.typeMapping.read(
          i0.DriftSqlType.string,
          data['${effectivePrefix}counts_or_null'],
        ),
      ),
      tagsOrNull: i1.$DocumentsTable.$convertertagsOrNulln.fromSql(
        attachedDatabase.typeMapping.read(
          i0.DriftSqlType.string,
          data['${effectivePrefix}tags_or_null'],
        ),
      ),
    );
  }

  @override
  $DocumentsTable createAlias(String alias) {
    return $DocumentsTable(attachedDatabase, alias);
  }

  static i0.JsonTypeConverter2<Map<String, Object?>, String, Object?>
  $convertermeta = const i4.JsonConverter();
  static i0.JsonTypeConverter2<List<Map<String, Object?>>, String, Object?>
  $converterblocks = const i5.JsonListConverter();
  static i0.JsonTypeConverter2<List<int>, String, Object?> $convertercounts =
      const i6.IntListConverter();
  static i0.JsonTypeConverter2<List<String>, String, Object?> $convertertags =
      const i7.StringListConverter();
  static i0.JsonTypeConverter2<Map<String, Object?>, String, Object?>
  $convertermetaOrNull = const i4.JsonConverter();
  static i0.JsonTypeConverter2<Map<String, Object?>?, String?, Object?>
  $convertermetaOrNulln = i0.JsonTypeConverter2.asNullable(
    $convertermetaOrNull,
  );
  static i0.JsonTypeConverter2<List<Map<String, Object?>>, String, Object?>
  $converterblocksOrNull = const i5.JsonListConverter();
  static i0.JsonTypeConverter2<List<Map<String, Object?>>?, String?, Object?>
  $converterblocksOrNulln = i0.JsonTypeConverter2.asNullable(
    $converterblocksOrNull,
  );
  static i0.JsonTypeConverter2<List<int>, String, Object?>
  $convertercountsOrNull = const i6.IntListConverter();
  static i0.JsonTypeConverter2<List<int>?, String?, Object?>
  $convertercountsOrNulln = i0.JsonTypeConverter2.asNullable(
    $convertercountsOrNull,
  );
  static i0.JsonTypeConverter2<List<String>, String, Object?>
  $convertertagsOrNull = const i7.StringListConverter();
  static i0.JsonTypeConverter2<List<String>?, String?, Object?>
  $convertertagsOrNulln = i0.JsonTypeConverter2.asNullable(
    $convertertagsOrNull,
  );
}

class Document extends i0.DataClass implements i0.Insertable<i1.Document> {
  final String id;
  final Map<String, Object?> meta;
  final List<Map<String, Object?>> blocks;
  final List<int> counts;
  final List<String> tags;
  final Map<String, Object?>? metaOrNull;
  final List<Map<String, Object?>>? blocksOrNull;
  final List<int>? countsOrNull;
  final List<String>? tagsOrNull;
  const Document({
    required this.id,
    required this.meta,
    required this.blocks,
    required this.counts,
    required this.tags,
    this.metaOrNull,
    this.blocksOrNull,
    this.countsOrNull,
    this.tagsOrNull,
  });
  @override
  Map<String, i0.Expression> toColumns(bool nullToAbsent) {
    final map = <String, i0.Expression>{};
    map['id'] = i0.Variable<String>(id);
    {
      map['meta'] = i0.Variable<String>(
        i1.$DocumentsTable.$convertermeta.toSql(meta),
      );
    }
    {
      map['blocks'] = i0.Variable<String>(
        i1.$DocumentsTable.$converterblocks.toSql(blocks),
      );
    }
    {
      map['counts'] = i0.Variable<String>(
        i1.$DocumentsTable.$convertercounts.toSql(counts),
      );
    }
    {
      map['tags'] = i0.Variable<String>(
        i1.$DocumentsTable.$convertertags.toSql(tags),
      );
    }
    if (!nullToAbsent || metaOrNull != null) {
      map['meta_or_null'] = i0.Variable<String>(
        i1.$DocumentsTable.$convertermetaOrNulln.toSql(metaOrNull),
      );
    }
    if (!nullToAbsent || blocksOrNull != null) {
      map['blocks_or_null'] = i0.Variable<String>(
        i1.$DocumentsTable.$converterblocksOrNulln.toSql(blocksOrNull),
      );
    }
    if (!nullToAbsent || countsOrNull != null) {
      map['counts_or_null'] = i0.Variable<String>(
        i1.$DocumentsTable.$convertercountsOrNulln.toSql(countsOrNull),
      );
    }
    if (!nullToAbsent || tagsOrNull != null) {
      map['tags_or_null'] = i0.Variable<String>(
        i1.$DocumentsTable.$convertertagsOrNulln.toSql(tagsOrNull),
      );
    }
    return map;
  }

  i1.DocumentsCompanion toCompanion(bool nullToAbsent) {
    return i1.DocumentsCompanion(
      id: i0.Value(id),
      meta: i0.Value(meta),
      blocks: i0.Value(blocks),
      counts: i0.Value(counts),
      tags: i0.Value(tags),
      metaOrNull: metaOrNull == null && nullToAbsent
          ? const i0.Value.absent()
          : i0.Value(metaOrNull),
      blocksOrNull: blocksOrNull == null && nullToAbsent
          ? const i0.Value.absent()
          : i0.Value(blocksOrNull),
      countsOrNull: countsOrNull == null && nullToAbsent
          ? const i0.Value.absent()
          : i0.Value(countsOrNull),
      tagsOrNull: tagsOrNull == null && nullToAbsent
          ? const i0.Value.absent()
          : i0.Value(tagsOrNull),
    );
  }

  factory Document.fromJson(
    Map<String, dynamic> json, {
    i0.ValueSerializer? serializer,
  }) {
    serializer ??= i0.driftRuntimeOptions.defaultSerializer;
    return Document(
      id: serializer.fromJson<String>(json['id']),
      meta: i1.$DocumentsTable.$convertermeta.fromJson(
        serializer.fromJson<Object?>(json['meta']),
      ),
      blocks: i1.$DocumentsTable.$converterblocks.fromJson(
        serializer.fromJson<Object?>(json['blocks']),
      ),
      counts: i1.$DocumentsTable.$convertercounts.fromJson(
        serializer.fromJson<Object?>(json['counts']),
      ),
      tags: i1.$DocumentsTable.$convertertags.fromJson(
        serializer.fromJson<Object?>(json['tags']),
      ),
      metaOrNull: i1.$DocumentsTable.$convertermetaOrNulln.fromJson(
        serializer.fromJson<Object?>(json['metaOrNull']),
      ),
      blocksOrNull: i1.$DocumentsTable.$converterblocksOrNulln.fromJson(
        serializer.fromJson<Object?>(json['blocksOrNull']),
      ),
      countsOrNull: i1.$DocumentsTable.$convertercountsOrNulln.fromJson(
        serializer.fromJson<Object?>(json['countsOrNull']),
      ),
      tagsOrNull: i1.$DocumentsTable.$convertertagsOrNulln.fromJson(
        serializer.fromJson<Object?>(json['tagsOrNull']),
      ),
    );
  }
  @override
  Map<String, dynamic> toJson({i0.ValueSerializer? serializer}) {
    serializer ??= i0.driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'id': serializer.toJson<String>(id),
      'meta': serializer.toJson<Object?>(
        i1.$DocumentsTable.$convertermeta.toJson(meta),
      ),
      'blocks': serializer.toJson<Object?>(
        i1.$DocumentsTable.$converterblocks.toJson(blocks),
      ),
      'counts': serializer.toJson<Object?>(
        i1.$DocumentsTable.$convertercounts.toJson(counts),
      ),
      'tags': serializer.toJson<Object?>(
        i1.$DocumentsTable.$convertertags.toJson(tags),
      ),
      'metaOrNull': serializer.toJson<Object?>(
        i1.$DocumentsTable.$convertermetaOrNulln.toJson(metaOrNull),
      ),
      'blocksOrNull': serializer.toJson<Object?>(
        i1.$DocumentsTable.$converterblocksOrNulln.toJson(blocksOrNull),
      ),
      'countsOrNull': serializer.toJson<Object?>(
        i1.$DocumentsTable.$convertercountsOrNulln.toJson(countsOrNull),
      ),
      'tagsOrNull': serializer.toJson<Object?>(
        i1.$DocumentsTable.$convertertagsOrNulln.toJson(tagsOrNull),
      ),
    };
  }

  i1.Document copyWith({
    String? id,
    Map<String, Object?>? meta,
    List<Map<String, Object?>>? blocks,
    List<int>? counts,
    List<String>? tags,
    i0.Value<Map<String, Object?>?> metaOrNull = const i0.Value.absent(),
    i0.Value<List<Map<String, Object?>>?> blocksOrNull =
        const i0.Value.absent(),
    i0.Value<List<int>?> countsOrNull = const i0.Value.absent(),
    i0.Value<List<String>?> tagsOrNull = const i0.Value.absent(),
  }) => i1.Document(
    id: id ?? this.id,
    meta: meta ?? this.meta,
    blocks: blocks ?? this.blocks,
    counts: counts ?? this.counts,
    tags: tags ?? this.tags,
    metaOrNull: metaOrNull.present ? metaOrNull.value : this.metaOrNull,
    blocksOrNull: blocksOrNull.present ? blocksOrNull.value : this.blocksOrNull,
    countsOrNull: countsOrNull.present ? countsOrNull.value : this.countsOrNull,
    tagsOrNull: tagsOrNull.present ? tagsOrNull.value : this.tagsOrNull,
  );
  Document copyWithCompanion(i1.DocumentsCompanion data) {
    return Document(
      id: data.id.present ? data.id.value : this.id,
      meta: data.meta.present ? data.meta.value : this.meta,
      blocks: data.blocks.present ? data.blocks.value : this.blocks,
      counts: data.counts.present ? data.counts.value : this.counts,
      tags: data.tags.present ? data.tags.value : this.tags,
      metaOrNull: data.metaOrNull.present
          ? data.metaOrNull.value
          : this.metaOrNull,
      blocksOrNull: data.blocksOrNull.present
          ? data.blocksOrNull.value
          : this.blocksOrNull,
      countsOrNull: data.countsOrNull.present
          ? data.countsOrNull.value
          : this.countsOrNull,
      tagsOrNull: data.tagsOrNull.present
          ? data.tagsOrNull.value
          : this.tagsOrNull,
    );
  }

  @override
  String toString() {
    return (StringBuffer('Document(')
          ..write('id: $id, ')
          ..write('meta: $meta, ')
          ..write('blocks: $blocks, ')
          ..write('counts: $counts, ')
          ..write('tags: $tags, ')
          ..write('metaOrNull: $metaOrNull, ')
          ..write('blocksOrNull: $blocksOrNull, ')
          ..write('countsOrNull: $countsOrNull, ')
          ..write('tagsOrNull: $tagsOrNull')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(
    id,
    meta,
    blocks,
    counts,
    tags,
    metaOrNull,
    blocksOrNull,
    countsOrNull,
    tagsOrNull,
  );
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is i1.Document &&
          other.id == this.id &&
          other.meta == this.meta &&
          other.blocks == this.blocks &&
          other.counts == this.counts &&
          other.tags == this.tags &&
          other.metaOrNull == this.metaOrNull &&
          other.blocksOrNull == this.blocksOrNull &&
          other.countsOrNull == this.countsOrNull &&
          other.tagsOrNull == this.tagsOrNull);
}

class DocumentsCompanion extends i0.UpdateCompanion<i1.Document> {
  final i0.Value<String> id;
  final i0.Value<Map<String, Object?>> meta;
  final i0.Value<List<Map<String, Object?>>> blocks;
  final i0.Value<List<int>> counts;
  final i0.Value<List<String>> tags;
  final i0.Value<Map<String, Object?>?> metaOrNull;
  final i0.Value<List<Map<String, Object?>>?> blocksOrNull;
  final i0.Value<List<int>?> countsOrNull;
  final i0.Value<List<String>?> tagsOrNull;
  final i0.Value<int> rowid;
  const DocumentsCompanion({
    this.id = const i0.Value.absent(),
    this.meta = const i0.Value.absent(),
    this.blocks = const i0.Value.absent(),
    this.counts = const i0.Value.absent(),
    this.tags = const i0.Value.absent(),
    this.metaOrNull = const i0.Value.absent(),
    this.blocksOrNull = const i0.Value.absent(),
    this.countsOrNull = const i0.Value.absent(),
    this.tagsOrNull = const i0.Value.absent(),
    this.rowid = const i0.Value.absent(),
  });
  DocumentsCompanion.insert({
    required String id,
    this.meta = const i0.Value.absent(),
    this.blocks = const i0.Value.absent(),
    this.counts = const i0.Value.absent(),
    this.tags = const i0.Value.absent(),
    this.metaOrNull = const i0.Value.absent(),
    this.blocksOrNull = const i0.Value.absent(),
    this.countsOrNull = const i0.Value.absent(),
    this.tagsOrNull = const i0.Value.absent(),
    this.rowid = const i0.Value.absent(),
  }) : id = i0.Value(id);
  static i0.Insertable<i1.Document> custom({
    i0.Expression<String>? id,
    i0.Expression<String>? meta,
    i0.Expression<String>? blocks,
    i0.Expression<String>? counts,
    i0.Expression<String>? tags,
    i0.Expression<String>? metaOrNull,
    i0.Expression<String>? blocksOrNull,
    i0.Expression<String>? countsOrNull,
    i0.Expression<String>? tagsOrNull,
    i0.Expression<int>? rowid,
  }) {
    return i0.RawValuesInsertable({
      if (id != null) 'id': id,
      if (meta != null) 'meta': meta,
      if (blocks != null) 'blocks': blocks,
      if (counts != null) 'counts': counts,
      if (tags != null) 'tags': tags,
      if (metaOrNull != null) 'meta_or_null': metaOrNull,
      if (blocksOrNull != null) 'blocks_or_null': blocksOrNull,
      if (countsOrNull != null) 'counts_or_null': countsOrNull,
      if (tagsOrNull != null) 'tags_or_null': tagsOrNull,
      if (rowid != null) 'rowid': rowid,
    });
  }

  i1.DocumentsCompanion copyWith({
    i0.Value<String>? id,
    i0.Value<Map<String, Object?>>? meta,
    i0.Value<List<Map<String, Object?>>>? blocks,
    i0.Value<List<int>>? counts,
    i0.Value<List<String>>? tags,
    i0.Value<Map<String, Object?>?>? metaOrNull,
    i0.Value<List<Map<String, Object?>>?>? blocksOrNull,
    i0.Value<List<int>?>? countsOrNull,
    i0.Value<List<String>?>? tagsOrNull,
    i0.Value<int>? rowid,
  }) {
    return i1.DocumentsCompanion(
      id: id ?? this.id,
      meta: meta ?? this.meta,
      blocks: blocks ?? this.blocks,
      counts: counts ?? this.counts,
      tags: tags ?? this.tags,
      metaOrNull: metaOrNull ?? this.metaOrNull,
      blocksOrNull: blocksOrNull ?? this.blocksOrNull,
      countsOrNull: countsOrNull ?? this.countsOrNull,
      tagsOrNull: tagsOrNull ?? this.tagsOrNull,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, i0.Expression> toColumns(bool nullToAbsent) {
    final map = <String, i0.Expression>{};
    if (id.present) {
      map['id'] = i0.Variable<String>(id.value);
    }
    if (meta.present) {
      map['meta'] = i0.Variable<String>(
        i1.$DocumentsTable.$convertermeta.toSql(meta.value),
      );
    }
    if (blocks.present) {
      map['blocks'] = i0.Variable<String>(
        i1.$DocumentsTable.$converterblocks.toSql(blocks.value),
      );
    }
    if (counts.present) {
      map['counts'] = i0.Variable<String>(
        i1.$DocumentsTable.$convertercounts.toSql(counts.value),
      );
    }
    if (tags.present) {
      map['tags'] = i0.Variable<String>(
        i1.$DocumentsTable.$convertertags.toSql(tags.value),
      );
    }
    if (metaOrNull.present) {
      map['meta_or_null'] = i0.Variable<String>(
        i1.$DocumentsTable.$convertermetaOrNulln.toSql(metaOrNull.value),
      );
    }
    if (blocksOrNull.present) {
      map['blocks_or_null'] = i0.Variable<String>(
        i1.$DocumentsTable.$converterblocksOrNulln.toSql(blocksOrNull.value),
      );
    }
    if (countsOrNull.present) {
      map['counts_or_null'] = i0.Variable<String>(
        i1.$DocumentsTable.$convertercountsOrNulln.toSql(countsOrNull.value),
      );
    }
    if (tagsOrNull.present) {
      map['tags_or_null'] = i0.Variable<String>(
        i1.$DocumentsTable.$convertertagsOrNulln.toSql(tagsOrNull.value),
      );
    }
    if (rowid.present) {
      map['rowid'] = i0.Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('DocumentsCompanion(')
          ..write('id: $id, ')
          ..write('meta: $meta, ')
          ..write('blocks: $blocks, ')
          ..write('counts: $counts, ')
          ..write('tags: $tags, ')
          ..write('metaOrNull: $metaOrNull, ')
          ..write('blocksOrNull: $blocksOrNull, ')
          ..write('countsOrNull: $countsOrNull, ')
          ..write('tagsOrNull: $tagsOrNull, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $RecipesTable extends i2.Recipes
    with i0.TableInfo<$RecipesTable, i1.Recipe> {
  @override
  final i0.GeneratedDatabase attachedDatabase;
  final String? _alias;
  $RecipesTable(this.attachedDatabase, [this._alias]);
  static const i0.VerificationMeta _idMeta = const i0.VerificationMeta('id');
  @override
  late final i0.GeneratedColumn<String> id = i0.GeneratedColumn<String>(
    'id',
    aliasedName,
    false,
    type: i0.DriftSqlType.string,
    requiredDuringInsert: true,
  );
  @override
  late final i0.GeneratedColumnWithTypeConverter<Map<String, Object?>, String>
  settings = i0.GeneratedColumn<String>(
    'settings',
    aliasedName,
    false,
    type: i0.DriftSqlType.string,
    requiredDuringInsert: true,
  ).withConverter<Map<String, Object?>>(i1.$RecipesTable.$convertersettings);
  @override
  late final i0.GeneratedColumnWithTypeConverter<
    List<Map<String, Object?>>?,
    String
  >
  blocks =
      i0.GeneratedColumn<String>(
        'blocks',
        aliasedName,
        true,
        type: i0.DriftSqlType.string,
        requiredDuringInsert: false,
      ).withConverter<List<Map<String, Object?>>?>(
        i1.$RecipesTable.$converterblocksn,
      );
  @override
  late final i0.GeneratedColumnWithTypeConverter<List<int>, String> counts =
      i0.GeneratedColumn<String>(
        'counts',
        aliasedName,
        false,
        type: i0.DriftSqlType.string,
        requiredDuringInsert: true,
      ).withConverter<List<int>>(i1.$RecipesTable.$convertercounts);
  @override
  late final i0.GeneratedColumnWithTypeConverter<List<String>?, String> tags =
      i0.GeneratedColumn<String>(
        'tags',
        aliasedName,
        true,
        type: i0.DriftSqlType.string,
        requiredDuringInsert: false,
      ).withConverter<List<String>?>(i1.$RecipesTable.$convertertagsn);
  @override
  late final i0.GeneratedColumnWithTypeConverter<i2.Preferences?, String>
  preferences = i0.GeneratedColumn<String>(
    'preferences',
    aliasedName,
    true,
    type: i0.DriftSqlType.string,
    requiredDuringInsert: false,
  ).withConverter<i2.Preferences?>(i1.$RecipesTable.$converterpreferencesn);
  @override
  List<i0.GeneratedColumn> get $columns => [
    id,
    settings,
    blocks,
    counts,
    tags,
    preferences,
  ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'recipes';
  @override
  i0.VerificationContext validateIntegrity(
    i0.Insertable<i1.Recipe> instance, {
    bool isInserting = false,
  }) {
    final context = i0.VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('id')) {
      context.handle(_idMeta, id.isAcceptableOrUnknown(data['id']!, _idMeta));
    } else if (isInserting) {
      context.missing(_idMeta);
    }
    return context;
  }

  @override
  Set<i0.GeneratedColumn> get $primaryKey => {id};
  @override
  i1.Recipe map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return i1.Recipe(
      id: attachedDatabase.typeMapping.read(
        i0.DriftSqlType.string,
        data['${effectivePrefix}id'],
      )!,
      settings: i1.$RecipesTable.$convertersettings.fromSql(
        attachedDatabase.typeMapping.read(
          i0.DriftSqlType.string,
          data['${effectivePrefix}settings'],
        )!,
      ),
      blocks: i1.$RecipesTable.$converterblocksn.fromSql(
        attachedDatabase.typeMapping.read(
          i0.DriftSqlType.string,
          data['${effectivePrefix}blocks'],
        ),
      ),
      counts: i1.$RecipesTable.$convertercounts.fromSql(
        attachedDatabase.typeMapping.read(
          i0.DriftSqlType.string,
          data['${effectivePrefix}counts'],
        )!,
      ),
      tags: i1.$RecipesTable.$convertertagsn.fromSql(
        attachedDatabase.typeMapping.read(
          i0.DriftSqlType.string,
          data['${effectivePrefix}tags'],
        ),
      ),
      preferences: i1.$RecipesTable.$converterpreferencesn.fromSql(
        attachedDatabase.typeMapping.read(
          i0.DriftSqlType.string,
          data['${effectivePrefix}preferences'],
        ),
      ),
    );
  }

  @override
  $RecipesTable createAlias(String alias) {
    return $RecipesTable(attachedDatabase, alias);
  }

  static i0.JsonTypeConverter2<Map<String, Object?>, String, Object?>
  $convertersettings = i2.jsonObject;
  static i0.JsonTypeConverter2<List<Map<String, Object?>>, String, Object?>
  $converterblocks = i2.jsonObjects;
  static i0.JsonTypeConverter2<List<Map<String, Object?>>?, String?, Object?>
  $converterblocksn = i0.JsonTypeConverter2.asNullable($converterblocks);
  static i0.JsonTypeConverter2<List<int>, String, Object?> $convertercounts =
      i2.intList;
  static i0.JsonTypeConverter2<List<String>, String, Object?> $convertertags =
      i2.stringList;
  static i0.JsonTypeConverter2<List<String>?, String?, Object?>
  $convertertagsn = i0.JsonTypeConverter2.asNullable($convertertags);
  static i0.JsonTypeConverter2<i2.Preferences, String, Object?>
  $converterpreferences = i2.Preferences.converter;
  static i0.JsonTypeConverter2<i2.Preferences?, String?, Object?>
  $converterpreferencesn = i0.JsonTypeConverter2.asNullable(
    $converterpreferences,
  );
}

class Recipe extends i0.DataClass implements i0.Insertable<i1.Recipe> {
  final String id;
  final Map<String, Object?> settings;
  final List<Map<String, Object?>>? blocks;
  final List<int> counts;
  final List<String>? tags;
  final i2.Preferences? preferences;
  const Recipe({
    required this.id,
    required this.settings,
    this.blocks,
    required this.counts,
    this.tags,
    this.preferences,
  });
  @override
  Map<String, i0.Expression> toColumns(bool nullToAbsent) {
    final map = <String, i0.Expression>{};
    map['id'] = i0.Variable<String>(id);
    {
      map['settings'] = i0.Variable<String>(
        i1.$RecipesTable.$convertersettings.toSql(settings),
      );
    }
    if (!nullToAbsent || blocks != null) {
      map['blocks'] = i0.Variable<String>(
        i1.$RecipesTable.$converterblocksn.toSql(blocks),
      );
    }
    {
      map['counts'] = i0.Variable<String>(
        i1.$RecipesTable.$convertercounts.toSql(counts),
      );
    }
    if (!nullToAbsent || tags != null) {
      map['tags'] = i0.Variable<String>(
        i1.$RecipesTable.$convertertagsn.toSql(tags),
      );
    }
    if (!nullToAbsent || preferences != null) {
      map['preferences'] = i0.Variable<String>(
        i1.$RecipesTable.$converterpreferencesn.toSql(preferences),
      );
    }
    return map;
  }

  i1.RecipesCompanion toCompanion(bool nullToAbsent) {
    return i1.RecipesCompanion(
      id: i0.Value(id),
      settings: i0.Value(settings),
      blocks: blocks == null && nullToAbsent
          ? const i0.Value.absent()
          : i0.Value(blocks),
      counts: i0.Value(counts),
      tags: tags == null && nullToAbsent
          ? const i0.Value.absent()
          : i0.Value(tags),
      preferences: preferences == null && nullToAbsent
          ? const i0.Value.absent()
          : i0.Value(preferences),
    );
  }

  factory Recipe.fromJson(
    Map<String, dynamic> json, {
    i0.ValueSerializer? serializer,
  }) {
    serializer ??= i0.driftRuntimeOptions.defaultSerializer;
    return Recipe(
      id: serializer.fromJson<String>(json['id']),
      settings: i1.$RecipesTable.$convertersettings.fromJson(
        serializer.fromJson<Object?>(json['settings']),
      ),
      blocks: i1.$RecipesTable.$converterblocksn.fromJson(
        serializer.fromJson<Object?>(json['blocks']),
      ),
      counts: i1.$RecipesTable.$convertercounts.fromJson(
        serializer.fromJson<Object?>(json['counts']),
      ),
      tags: i1.$RecipesTable.$convertertagsn.fromJson(
        serializer.fromJson<Object?>(json['tags']),
      ),
      preferences: i1.$RecipesTable.$converterpreferencesn.fromJson(
        serializer.fromJson<Object?>(json['preferences']),
      ),
    );
  }
  @override
  Map<String, dynamic> toJson({i0.ValueSerializer? serializer}) {
    serializer ??= i0.driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'id': serializer.toJson<String>(id),
      'settings': serializer.toJson<Object?>(
        i1.$RecipesTable.$convertersettings.toJson(settings),
      ),
      'blocks': serializer.toJson<Object?>(
        i1.$RecipesTable.$converterblocksn.toJson(blocks),
      ),
      'counts': serializer.toJson<Object?>(
        i1.$RecipesTable.$convertercounts.toJson(counts),
      ),
      'tags': serializer.toJson<Object?>(
        i1.$RecipesTable.$convertertagsn.toJson(tags),
      ),
      'preferences': serializer.toJson<Object?>(
        i1.$RecipesTable.$converterpreferencesn.toJson(preferences),
      ),
    };
  }

  i1.Recipe copyWith({
    String? id,
    Map<String, Object?>? settings,
    i0.Value<List<Map<String, Object?>>?> blocks = const i0.Value.absent(),
    List<int>? counts,
    i0.Value<List<String>?> tags = const i0.Value.absent(),
    i0.Value<i2.Preferences?> preferences = const i0.Value.absent(),
  }) => i1.Recipe(
    id: id ?? this.id,
    settings: settings ?? this.settings,
    blocks: blocks.present ? blocks.value : this.blocks,
    counts: counts ?? this.counts,
    tags: tags.present ? tags.value : this.tags,
    preferences: preferences.present ? preferences.value : this.preferences,
  );
  Recipe copyWithCompanion(i1.RecipesCompanion data) {
    return Recipe(
      id: data.id.present ? data.id.value : this.id,
      settings: data.settings.present ? data.settings.value : this.settings,
      blocks: data.blocks.present ? data.blocks.value : this.blocks,
      counts: data.counts.present ? data.counts.value : this.counts,
      tags: data.tags.present ? data.tags.value : this.tags,
      preferences: data.preferences.present
          ? data.preferences.value
          : this.preferences,
    );
  }

  @override
  String toString() {
    return (StringBuffer('Recipe(')
          ..write('id: $id, ')
          ..write('settings: $settings, ')
          ..write('blocks: $blocks, ')
          ..write('counts: $counts, ')
          ..write('tags: $tags, ')
          ..write('preferences: $preferences')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode =>
      Object.hash(id, settings, blocks, counts, tags, preferences);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is i1.Recipe &&
          other.id == this.id &&
          other.settings == this.settings &&
          other.blocks == this.blocks &&
          other.counts == this.counts &&
          other.tags == this.tags &&
          other.preferences == this.preferences);
}

class RecipesCompanion extends i0.UpdateCompanion<i1.Recipe> {
  final i0.Value<String> id;
  final i0.Value<Map<String, Object?>> settings;
  final i0.Value<List<Map<String, Object?>>?> blocks;
  final i0.Value<List<int>> counts;
  final i0.Value<List<String>?> tags;
  final i0.Value<i2.Preferences?> preferences;
  final i0.Value<int> rowid;
  const RecipesCompanion({
    this.id = const i0.Value.absent(),
    this.settings = const i0.Value.absent(),
    this.blocks = const i0.Value.absent(),
    this.counts = const i0.Value.absent(),
    this.tags = const i0.Value.absent(),
    this.preferences = const i0.Value.absent(),
    this.rowid = const i0.Value.absent(),
  });
  RecipesCompanion.insert({
    required String id,
    required Map<String, Object?> settings,
    this.blocks = const i0.Value.absent(),
    required List<int> counts,
    this.tags = const i0.Value.absent(),
    this.preferences = const i0.Value.absent(),
    this.rowid = const i0.Value.absent(),
  }) : id = i0.Value(id),
       settings = i0.Value(settings),
       counts = i0.Value(counts);
  static i0.Insertable<i1.Recipe> custom({
    i0.Expression<String>? id,
    i0.Expression<String>? settings,
    i0.Expression<String>? blocks,
    i0.Expression<String>? counts,
    i0.Expression<String>? tags,
    i0.Expression<String>? preferences,
    i0.Expression<int>? rowid,
  }) {
    return i0.RawValuesInsertable({
      if (id != null) 'id': id,
      if (settings != null) 'settings': settings,
      if (blocks != null) 'blocks': blocks,
      if (counts != null) 'counts': counts,
      if (tags != null) 'tags': tags,
      if (preferences != null) 'preferences': preferences,
      if (rowid != null) 'rowid': rowid,
    });
  }

  i1.RecipesCompanion copyWith({
    i0.Value<String>? id,
    i0.Value<Map<String, Object?>>? settings,
    i0.Value<List<Map<String, Object?>>?>? blocks,
    i0.Value<List<int>>? counts,
    i0.Value<List<String>?>? tags,
    i0.Value<i2.Preferences?>? preferences,
    i0.Value<int>? rowid,
  }) {
    return i1.RecipesCompanion(
      id: id ?? this.id,
      settings: settings ?? this.settings,
      blocks: blocks ?? this.blocks,
      counts: counts ?? this.counts,
      tags: tags ?? this.tags,
      preferences: preferences ?? this.preferences,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, i0.Expression> toColumns(bool nullToAbsent) {
    final map = <String, i0.Expression>{};
    if (id.present) {
      map['id'] = i0.Variable<String>(id.value);
    }
    if (settings.present) {
      map['settings'] = i0.Variable<String>(
        i1.$RecipesTable.$convertersettings.toSql(settings.value),
      );
    }
    if (blocks.present) {
      map['blocks'] = i0.Variable<String>(
        i1.$RecipesTable.$converterblocksn.toSql(blocks.value),
      );
    }
    if (counts.present) {
      map['counts'] = i0.Variable<String>(
        i1.$RecipesTable.$convertercounts.toSql(counts.value),
      );
    }
    if (tags.present) {
      map['tags'] = i0.Variable<String>(
        i1.$RecipesTable.$convertertagsn.toSql(tags.value),
      );
    }
    if (preferences.present) {
      map['preferences'] = i0.Variable<String>(
        i1.$RecipesTable.$converterpreferencesn.toSql(preferences.value),
      );
    }
    if (rowid.present) {
      map['rowid'] = i0.Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('RecipesCompanion(')
          ..write('id: $id, ')
          ..write('settings: $settings, ')
          ..write('blocks: $blocks, ')
          ..write('counts: $counts, ')
          ..write('tags: $tags, ')
          ..write('preferences: $preferences, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}
