// dart format width=80
// ignore_for_file: type=lint
import 'package:drift/drift.dart' as i0;
import 'package:search_engine/src/tables/search_state.drift.dart' as i1;
import 'package:search_engine/src/tables/search_queue.drift.dart' as i2;
import 'package:search_engine/src/tables/search_lookup.drift.dart' as i3;
import 'package:search_engine/src/tables/search_index.drift.dart' as i4;

import 'test_database.drift.dart' as i5;
import 'test_database.dart' as i6;

import 'package:drift/src/runtime/query_builder/query_builder.dart' as i7;

typedef $$NotesTableCreateCompanionBuilder = i5.NotesCompanion Function({
  required DateTime updatedAt,
  i0.Value<DateTime?> deletedAt,
  i0.Value<DateTime?> deletedAtLocal,
  required String id,
  required String userId,
  i0.Value<String?> projectId,
  i0.Value<String?> title,
  i0.Value<String?> description,
  i0.Value<int> rowid,
});
typedef $$NotesTableUpdateCompanionBuilder = i5.NotesCompanion Function({
  i0.Value<DateTime> updatedAt,
  i0.Value<DateTime?> deletedAt,
  i0.Value<DateTime?> deletedAtLocal,
  i0.Value<String> id,
  i0.Value<String> userId,
  i0.Value<String?> projectId,
  i0.Value<String?> title,
  i0.Value<String?> description,
  i0.Value<int> rowid,
});

class $$NotesTableFilterComposer
    extends i0.Composer<i0.GeneratedDatabase, i5.$NotesTable> {
  $$NotesTableFilterComposer({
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

  i0.ColumnFilters<String> get userId => $composableBuilder(
    column: $table.userId,
    builder: (column) => i0.ColumnFilters(column),
  );

  i0.ColumnFilters<String> get projectId => $composableBuilder(
    column: $table.projectId,
    builder: (column) => i0.ColumnFilters(column),
  );

  i0.ColumnFilters<String> get title => $composableBuilder(
    column: $table.title,
    builder: (column) => i0.ColumnFilters(column),
  );

  i0.ColumnFilters<String> get description => $composableBuilder(
    column: $table.description,
    builder: (column) => i0.ColumnFilters(column),
  );
}

class $$NotesTableOrderingComposer
    extends i0.Composer<i0.GeneratedDatabase, i5.$NotesTable> {
  $$NotesTableOrderingComposer({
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

  i0.ColumnOrderings<String> get userId => $composableBuilder(
    column: $table.userId,
    builder: (column) => i0.ColumnOrderings(column),
  );

  i0.ColumnOrderings<String> get projectId => $composableBuilder(
    column: $table.projectId,
    builder: (column) => i0.ColumnOrderings(column),
  );

  i0.ColumnOrderings<String> get title => $composableBuilder(
    column: $table.title,
    builder: (column) => i0.ColumnOrderings(column),
  );

  i0.ColumnOrderings<String> get description => $composableBuilder(
    column: $table.description,
    builder: (column) => i0.ColumnOrderings(column),
  );
}

class $$NotesTableAnnotationComposer
    extends i0.Composer<i0.GeneratedDatabase, i5.$NotesTable> {
  $$NotesTableAnnotationComposer({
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

  i0.GeneratedColumn<String> get userId =>
      $composableBuilder(column: $table.userId, builder: (column) => column);

  i0.GeneratedColumn<String> get projectId =>
      $composableBuilder(column: $table.projectId, builder: (column) => column);

  i0.GeneratedColumn<String> get title =>
      $composableBuilder(column: $table.title, builder: (column) => column);

  i0.GeneratedColumn<String> get description => $composableBuilder(
    column: $table.description,
    builder: (column) => column,
  );
}

class $$NotesTableTableManager
    extends
        i0.RootTableManager<
          i0.GeneratedDatabase,
          i5.$NotesTable,
          i5.Note,
          i5.$$NotesTableFilterComposer,
          i5.$$NotesTableOrderingComposer,
          i5.$$NotesTableAnnotationComposer,
          $$NotesTableCreateCompanionBuilder,
          $$NotesTableUpdateCompanionBuilder,
          (
            i5.Note,
            i0.BaseReferences<i0.GeneratedDatabase, i5.$NotesTable, i5.Note>,
          ),
          i5.Note,
          i0.PrefetchHooks Function()
        > {
  $$NotesTableTableManager(i0.GeneratedDatabase db, i5.$NotesTable table)
    : super(
        i0.TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              i5.$$NotesTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              i5.$$NotesTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              i5.$$NotesTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                i0.Value<DateTime> updatedAt = const i0.Value.absent(),
                i0.Value<DateTime?> deletedAt = const i0.Value.absent(),
                i0.Value<DateTime?> deletedAtLocal = const i0.Value.absent(),
                i0.Value<String> id = const i0.Value.absent(),
                i0.Value<String> userId = const i0.Value.absent(),
                i0.Value<String?> projectId = const i0.Value.absent(),
                i0.Value<String?> title = const i0.Value.absent(),
                i0.Value<String?> description = const i0.Value.absent(),
                i0.Value<int> rowid = const i0.Value.absent(),
              }) => i5.NotesCompanion(
                updatedAt: updatedAt,
                deletedAt: deletedAt,
                deletedAtLocal: deletedAtLocal,
                id: id,
                userId: userId,
                projectId: projectId,
                title: title,
                description: description,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required DateTime updatedAt,
                i0.Value<DateTime?> deletedAt = const i0.Value.absent(),
                i0.Value<DateTime?> deletedAtLocal = const i0.Value.absent(),
                required String id,
                required String userId,
                i0.Value<String?> projectId = const i0.Value.absent(),
                i0.Value<String?> title = const i0.Value.absent(),
                i0.Value<String?> description = const i0.Value.absent(),
                i0.Value<int> rowid = const i0.Value.absent(),
              }) => i5.NotesCompanion.insert(
                updatedAt: updatedAt,
                deletedAt: deletedAt,
                deletedAtLocal: deletedAtLocal,
                id: id,
                userId: userId,
                projectId: projectId,
                title: title,
                description: description,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable<i5.$NotesTable, i5.Note>(table),
                  i0.BaseReferences<
                    i0.GeneratedDatabase,
                    i5.$NotesTable,
                    i5.Note
                  >(db, table, e),
                ),
              )
              .toList(),
          prefetchHooksCallback: null,
        ),
      );
}

typedef $$NotesTableProcessedTableManager =
    i0.ProcessedTableManager<
      i0.GeneratedDatabase,
      i5.$NotesTable,
      i5.Note,
      i5.$$NotesTableFilterComposer,
      i5.$$NotesTableOrderingComposer,
      i5.$$NotesTableAnnotationComposer,
      $$NotesTableCreateCompanionBuilder,
      $$NotesTableUpdateCompanionBuilder,
      (
        i5.Note,
        i0.BaseReferences<i0.GeneratedDatabase, i5.$NotesTable, i5.Note>,
      ),
      i5.Note,
      i0.PrefetchHooks Function()
    >;
typedef $$TagsTableCreateCompanionBuilder = i5.TagsCompanion Function({
  required String id,
  required String label,
  i0.Value<int> rowid,
});
typedef $$TagsTableUpdateCompanionBuilder = i5.TagsCompanion Function({
  i0.Value<String> id,
  i0.Value<String> label,
  i0.Value<int> rowid,
});

class $$TagsTableFilterComposer
    extends i0.Composer<i0.GeneratedDatabase, i5.$TagsTable> {
  $$TagsTableFilterComposer({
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

  i0.ColumnFilters<String> get label => $composableBuilder(
    column: $table.label,
    builder: (column) => i0.ColumnFilters(column),
  );
}

class $$TagsTableOrderingComposer
    extends i0.Composer<i0.GeneratedDatabase, i5.$TagsTable> {
  $$TagsTableOrderingComposer({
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

  i0.ColumnOrderings<String> get label => $composableBuilder(
    column: $table.label,
    builder: (column) => i0.ColumnOrderings(column),
  );
}

class $$TagsTableAnnotationComposer
    extends i0.Composer<i0.GeneratedDatabase, i5.$TagsTable> {
  $$TagsTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  i0.GeneratedColumn<String> get id =>
      $composableBuilder(column: $table.id, builder: (column) => column);

  i0.GeneratedColumn<String> get label =>
      $composableBuilder(column: $table.label, builder: (column) => column);
}

class $$TagsTableTableManager
    extends
        i0.RootTableManager<
          i0.GeneratedDatabase,
          i5.$TagsTable,
          i5.Tag,
          i5.$$TagsTableFilterComposer,
          i5.$$TagsTableOrderingComposer,
          i5.$$TagsTableAnnotationComposer,
          $$TagsTableCreateCompanionBuilder,
          $$TagsTableUpdateCompanionBuilder,
          (
            i5.Tag,
            i0.BaseReferences<i0.GeneratedDatabase, i5.$TagsTable, i5.Tag>,
          ),
          i5.Tag,
          i0.PrefetchHooks Function()
        > {
  $$TagsTableTableManager(i0.GeneratedDatabase db, i5.$TagsTable table)
    : super(
        i0.TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              i5.$$TagsTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              i5.$$TagsTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              i5.$$TagsTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback: ({
            i0.Value<String> id = const i0.Value.absent(),
            i0.Value<String> label = const i0.Value.absent(),
            i0.Value<int> rowid = const i0.Value.absent(),
          }) => i5.TagsCompanion(id: id, label: label, rowid: rowid),
          createCompanionCallback: ({
            required String id,
            required String label,
            i0.Value<int> rowid = const i0.Value.absent(),
          }) => i5.TagsCompanion.insert(id: id, label: label, rowid: rowid),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable<i5.$TagsTable, i5.Tag>(table),
                  i0.BaseReferences<
                    i0.GeneratedDatabase,
                    i5.$TagsTable,
                    i5.Tag
                  >(db, table, e),
                ),
              )
              .toList(),
          prefetchHooksCallback: null,
        ),
      );
}

typedef $$TagsTableProcessedTableManager =
    i0.ProcessedTableManager<
      i0.GeneratedDatabase,
      i5.$TagsTable,
      i5.Tag,
      i5.$$TagsTableFilterComposer,
      i5.$$TagsTableOrderingComposer,
      i5.$$TagsTableAnnotationComposer,
      $$TagsTableCreateCompanionBuilder,
      $$TagsTableUpdateCompanionBuilder,
      (i5.Tag, i0.BaseReferences<i0.GeneratedDatabase, i5.$TagsTable, i5.Tag>),
      i5.Tag,
      i0.PrefetchHooks Function()
    >;
typedef $$ArticlesTableCreateCompanionBuilder = i5.ArticlesCompanion Function({
  required String id,
  required String userId,
  required String headline,
  i0.Value<String?> body,
  i0.Value<bool> archived,
  i0.Value<int> rowid,
});
typedef $$ArticlesTableUpdateCompanionBuilder = i5.ArticlesCompanion Function({
  i0.Value<String> id,
  i0.Value<String> userId,
  i0.Value<String> headline,
  i0.Value<String?> body,
  i0.Value<bool> archived,
  i0.Value<int> rowid,
});

class $$ArticlesTableFilterComposer
    extends i0.Composer<i0.GeneratedDatabase, i5.$ArticlesTable> {
  $$ArticlesTableFilterComposer({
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

  i0.ColumnFilters<String> get userId => $composableBuilder(
    column: $table.userId,
    builder: (column) => i0.ColumnFilters(column),
  );

  i0.ColumnFilters<String> get headline => $composableBuilder(
    column: $table.headline,
    builder: (column) => i0.ColumnFilters(column),
  );

  i0.ColumnFilters<String> get body => $composableBuilder(
    column: $table.body,
    builder: (column) => i0.ColumnFilters(column),
  );

  i0.ColumnFilters<bool> get archived => $composableBuilder(
    column: $table.archived,
    builder: (column) => i0.ColumnFilters(column),
  );
}

class $$ArticlesTableOrderingComposer
    extends i0.Composer<i0.GeneratedDatabase, i5.$ArticlesTable> {
  $$ArticlesTableOrderingComposer({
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

  i0.ColumnOrderings<String> get userId => $composableBuilder(
    column: $table.userId,
    builder: (column) => i0.ColumnOrderings(column),
  );

  i0.ColumnOrderings<String> get headline => $composableBuilder(
    column: $table.headline,
    builder: (column) => i0.ColumnOrderings(column),
  );

  i0.ColumnOrderings<String> get body => $composableBuilder(
    column: $table.body,
    builder: (column) => i0.ColumnOrderings(column),
  );

  i0.ColumnOrderings<bool> get archived => $composableBuilder(
    column: $table.archived,
    builder: (column) => i0.ColumnOrderings(column),
  );
}

class $$ArticlesTableAnnotationComposer
    extends i0.Composer<i0.GeneratedDatabase, i5.$ArticlesTable> {
  $$ArticlesTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  i0.GeneratedColumn<String> get id =>
      $composableBuilder(column: $table.id, builder: (column) => column);

  i0.GeneratedColumn<String> get userId =>
      $composableBuilder(column: $table.userId, builder: (column) => column);

  i0.GeneratedColumn<String> get headline =>
      $composableBuilder(column: $table.headline, builder: (column) => column);

  i0.GeneratedColumn<String> get body =>
      $composableBuilder(column: $table.body, builder: (column) => column);

  i0.GeneratedColumn<bool> get archived =>
      $composableBuilder(column: $table.archived, builder: (column) => column);
}

class $$ArticlesTableTableManager
    extends
        i0.RootTableManager<
          i0.GeneratedDatabase,
          i5.$ArticlesTable,
          i5.Article,
          i5.$$ArticlesTableFilterComposer,
          i5.$$ArticlesTableOrderingComposer,
          i5.$$ArticlesTableAnnotationComposer,
          $$ArticlesTableCreateCompanionBuilder,
          $$ArticlesTableUpdateCompanionBuilder,
          (
            i5.Article,
            i0.BaseReferences<
              i0.GeneratedDatabase,
              i5.$ArticlesTable,
              i5.Article
            >,
          ),
          i5.Article,
          i0.PrefetchHooks Function()
        > {
  $$ArticlesTableTableManager(i0.GeneratedDatabase db, i5.$ArticlesTable table)
    : super(
        i0.TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              i5.$$ArticlesTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              i5.$$ArticlesTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              i5.$$ArticlesTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                i0.Value<String> id = const i0.Value.absent(),
                i0.Value<String> userId = const i0.Value.absent(),
                i0.Value<String> headline = const i0.Value.absent(),
                i0.Value<String?> body = const i0.Value.absent(),
                i0.Value<bool> archived = const i0.Value.absent(),
                i0.Value<int> rowid = const i0.Value.absent(),
              }) => i5.ArticlesCompanion(
                id: id,
                userId: userId,
                headline: headline,
                body: body,
                archived: archived,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String id,
                required String userId,
                required String headline,
                i0.Value<String?> body = const i0.Value.absent(),
                i0.Value<bool> archived = const i0.Value.absent(),
                i0.Value<int> rowid = const i0.Value.absent(),
              }) => i5.ArticlesCompanion.insert(
                id: id,
                userId: userId,
                headline: headline,
                body: body,
                archived: archived,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable<i5.$ArticlesTable, i5.Article>(table),
                  i0.BaseReferences<
                    i0.GeneratedDatabase,
                    i5.$ArticlesTable,
                    i5.Article
                  >(db, table, e),
                ),
              )
              .toList(),
          prefetchHooksCallback: null,
        ),
      );
}

typedef $$ArticlesTableProcessedTableManager =
    i0.ProcessedTableManager<
      i0.GeneratedDatabase,
      i5.$ArticlesTable,
      i5.Article,
      i5.$$ArticlesTableFilterComposer,
      i5.$$ArticlesTableOrderingComposer,
      i5.$$ArticlesTableAnnotationComposer,
      $$ArticlesTableCreateCompanionBuilder,
      $$ArticlesTableUpdateCompanionBuilder,
      (
        i5.Article,
        i0.BaseReferences<i0.GeneratedDatabase, i5.$ArticlesTable, i5.Article>,
      ),
      i5.Article,
      i0.PrefetchHooks Function()
    >;
typedef $$BoardsTableCreateCompanionBuilder = i5.BoardsCompanion Function({
  required String boardId,
  required String name,
  i0.Value<int> rowid,
});
typedef $$BoardsTableUpdateCompanionBuilder = i5.BoardsCompanion Function({
  i0.Value<String> boardId,
  i0.Value<String> name,
  i0.Value<int> rowid,
});

class $$BoardsTableFilterComposer
    extends i0.Composer<i0.GeneratedDatabase, i5.$BoardsTable> {
  $$BoardsTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  i0.ColumnFilters<String> get boardId => $composableBuilder(
    column: $table.boardId,
    builder: (column) => i0.ColumnFilters(column),
  );

  i0.ColumnFilters<String> get name => $composableBuilder(
    column: $table.name,
    builder: (column) => i0.ColumnFilters(column),
  );
}

class $$BoardsTableOrderingComposer
    extends i0.Composer<i0.GeneratedDatabase, i5.$BoardsTable> {
  $$BoardsTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  i0.ColumnOrderings<String> get boardId => $composableBuilder(
    column: $table.boardId,
    builder: (column) => i0.ColumnOrderings(column),
  );

  i0.ColumnOrderings<String> get name => $composableBuilder(
    column: $table.name,
    builder: (column) => i0.ColumnOrderings(column),
  );
}

class $$BoardsTableAnnotationComposer
    extends i0.Composer<i0.GeneratedDatabase, i5.$BoardsTable> {
  $$BoardsTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  i0.GeneratedColumn<String> get boardId =>
      $composableBuilder(column: $table.boardId, builder: (column) => column);

  i0.GeneratedColumn<String> get name =>
      $composableBuilder(column: $table.name, builder: (column) => column);
}

class $$BoardsTableTableManager
    extends
        i0.RootTableManager<
          i0.GeneratedDatabase,
          i5.$BoardsTable,
          i5.Board,
          i5.$$BoardsTableFilterComposer,
          i5.$$BoardsTableOrderingComposer,
          i5.$$BoardsTableAnnotationComposer,
          $$BoardsTableCreateCompanionBuilder,
          $$BoardsTableUpdateCompanionBuilder,
          (
            i5.Board,
            i0.BaseReferences<i0.GeneratedDatabase, i5.$BoardsTable, i5.Board>,
          ),
          i5.Board,
          i0.PrefetchHooks Function()
        > {
  $$BoardsTableTableManager(i0.GeneratedDatabase db, i5.$BoardsTable table)
    : super(
        i0.TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              i5.$$BoardsTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              i5.$$BoardsTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              i5.$$BoardsTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback: ({
            i0.Value<String> boardId = const i0.Value.absent(),
            i0.Value<String> name = const i0.Value.absent(),
            i0.Value<int> rowid = const i0.Value.absent(),
          }) => i5.BoardsCompanion(boardId: boardId, name: name, rowid: rowid),
          createCompanionCallback:
              ({
                required String boardId,
                required String name,
                i0.Value<int> rowid = const i0.Value.absent(),
              }) => i5.BoardsCompanion.insert(
                boardId: boardId,
                name: name,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable<i5.$BoardsTable, i5.Board>(table),
                  i0.BaseReferences<
                    i0.GeneratedDatabase,
                    i5.$BoardsTable,
                    i5.Board
                  >(db, table, e),
                ),
              )
              .toList(),
          prefetchHooksCallback: null,
        ),
      );
}

typedef $$BoardsTableProcessedTableManager =
    i0.ProcessedTableManager<
      i0.GeneratedDatabase,
      i5.$BoardsTable,
      i5.Board,
      i5.$$BoardsTableFilterComposer,
      i5.$$BoardsTableOrderingComposer,
      i5.$$BoardsTableAnnotationComposer,
      $$BoardsTableCreateCompanionBuilder,
      $$BoardsTableUpdateCompanionBuilder,
      (
        i5.Board,
        i0.BaseReferences<i0.GeneratedDatabase, i5.$BoardsTable, i5.Board>,
      ),
      i5.Board,
      i0.PrefetchHooks Function()
    >;
typedef $$NoteNodesTableCreateCompanionBuilder =
    i5.NoteNodesCompanion Function({
      required String id,
      required String noteId,
      required String userId,
      required String body,
      i0.Value<int> rowid,
    });
typedef $$NoteNodesTableUpdateCompanionBuilder =
    i5.NoteNodesCompanion Function({
      i0.Value<String> id,
      i0.Value<String> noteId,
      i0.Value<String> userId,
      i0.Value<String> body,
      i0.Value<int> rowid,
    });

class $$NoteNodesTableFilterComposer
    extends i0.Composer<i0.GeneratedDatabase, i5.$NoteNodesTable> {
  $$NoteNodesTableFilterComposer({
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

  i0.ColumnFilters<String> get noteId => $composableBuilder(
    column: $table.noteId,
    builder: (column) => i0.ColumnFilters(column),
  );

  i0.ColumnFilters<String> get userId => $composableBuilder(
    column: $table.userId,
    builder: (column) => i0.ColumnFilters(column),
  );

  i0.ColumnFilters<String> get body => $composableBuilder(
    column: $table.body,
    builder: (column) => i0.ColumnFilters(column),
  );
}

class $$NoteNodesTableOrderingComposer
    extends i0.Composer<i0.GeneratedDatabase, i5.$NoteNodesTable> {
  $$NoteNodesTableOrderingComposer({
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

  i0.ColumnOrderings<String> get noteId => $composableBuilder(
    column: $table.noteId,
    builder: (column) => i0.ColumnOrderings(column),
  );

  i0.ColumnOrderings<String> get userId => $composableBuilder(
    column: $table.userId,
    builder: (column) => i0.ColumnOrderings(column),
  );

  i0.ColumnOrderings<String> get body => $composableBuilder(
    column: $table.body,
    builder: (column) => i0.ColumnOrderings(column),
  );
}

class $$NoteNodesTableAnnotationComposer
    extends i0.Composer<i0.GeneratedDatabase, i5.$NoteNodesTable> {
  $$NoteNodesTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  i0.GeneratedColumn<String> get id =>
      $composableBuilder(column: $table.id, builder: (column) => column);

  i0.GeneratedColumn<String> get noteId =>
      $composableBuilder(column: $table.noteId, builder: (column) => column);

  i0.GeneratedColumn<String> get userId =>
      $composableBuilder(column: $table.userId, builder: (column) => column);

  i0.GeneratedColumn<String> get body =>
      $composableBuilder(column: $table.body, builder: (column) => column);
}

class $$NoteNodesTableTableManager
    extends
        i0.RootTableManager<
          i0.GeneratedDatabase,
          i5.$NoteNodesTable,
          i5.NoteNode,
          i5.$$NoteNodesTableFilterComposer,
          i5.$$NoteNodesTableOrderingComposer,
          i5.$$NoteNodesTableAnnotationComposer,
          $$NoteNodesTableCreateCompanionBuilder,
          $$NoteNodesTableUpdateCompanionBuilder,
          (
            i5.NoteNode,
            i0.BaseReferences<
              i0.GeneratedDatabase,
              i5.$NoteNodesTable,
              i5.NoteNode
            >,
          ),
          i5.NoteNode,
          i0.PrefetchHooks Function()
        > {
  $$NoteNodesTableTableManager(
    i0.GeneratedDatabase db,
    i5.$NoteNodesTable table,
  ) : super(
        i0.TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              i5.$$NoteNodesTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              i5.$$NoteNodesTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              i5.$$NoteNodesTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                i0.Value<String> id = const i0.Value.absent(),
                i0.Value<String> noteId = const i0.Value.absent(),
                i0.Value<String> userId = const i0.Value.absent(),
                i0.Value<String> body = const i0.Value.absent(),
                i0.Value<int> rowid = const i0.Value.absent(),
              }) => i5.NoteNodesCompanion(
                id: id,
                noteId: noteId,
                userId: userId,
                body: body,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String id,
                required String noteId,
                required String userId,
                required String body,
                i0.Value<int> rowid = const i0.Value.absent(),
              }) => i5.NoteNodesCompanion.insert(
                id: id,
                noteId: noteId,
                userId: userId,
                body: body,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable<i5.$NoteNodesTable, i5.NoteNode>(table),
                  i0.BaseReferences<
                    i0.GeneratedDatabase,
                    i5.$NoteNodesTable,
                    i5.NoteNode
                  >(db, table, e),
                ),
              )
              .toList(),
          prefetchHooksCallback: null,
        ),
      );
}

typedef $$NoteNodesTableProcessedTableManager =
    i0.ProcessedTableManager<
      i0.GeneratedDatabase,
      i5.$NoteNodesTable,
      i5.NoteNode,
      i5.$$NoteNodesTableFilterComposer,
      i5.$$NoteNodesTableOrderingComposer,
      i5.$$NoteNodesTableAnnotationComposer,
      $$NoteNodesTableCreateCompanionBuilder,
      $$NoteNodesTableUpdateCompanionBuilder,
      (
        i5.NoteNode,
        i0.BaseReferences<
          i0.GeneratedDatabase,
          i5.$NoteNodesTable,
          i5.NoteNode
        >,
      ),
      i5.NoteNode,
      i0.PrefetchHooks Function()
    >;

abstract class $TestDatabase extends i0.GeneratedDatabase {
  $TestDatabase(i0.QueryExecutor e) : super(e);
  $TestDatabaseManager get managers => $TestDatabaseManager(this);
  late final i1.$SearchStateTable searchState = i1.$SearchStateTable(this);
  late final i2.$SearchQueueTable searchQueue = i2.$SearchQueueTable(this);
  late final i3.$SearchLookupTable searchLookup = i3.$SearchLookupTable(this);
  late final i4.$SearchIndexTable searchIndex = i4.$SearchIndexTable(this);
  late final i5.$NotesTable notes = i5.$NotesTable(this);
  late final i5.$TagsTable tags = i5.$TagsTable(this);
  late final i5.$ArticlesTable articles = i5.$ArticlesTable(this);
  late final i5.$BoardsTable boards = i5.$BoardsTable(this);
  late final i5.$NoteNodesTable noteNodes = i5.$NoteNodesTable(this);
  @override
  Iterable<i0.TableInfo<i0.Table, Object?>> get allTables =>
      allSchemaEntities.whereType<i0.TableInfo<i0.Table, Object?>>();
  @override
  List<i0.DatabaseSchemaEntity> get allSchemaEntities => [
    searchState,
    searchQueue,
    i2.idxSearchQueueSeq,
    searchLookup,
    i3.idxSearchLookupUserKindScope,
    i3.idxSearchLookupKindRowid,
    searchIndex,
    notes,
    tags,
    articles,
    boards,
    noteNodes,
  ];
  @override
  i0.DriftDatabaseOptions get options =>
      const i0.DriftDatabaseOptions(storeDateTimeAsText: true);
}

class $TestDatabaseManager {
  final $TestDatabase _db;
  $TestDatabaseManager(this._db);
  i1.$$SearchStateTableTableManager get searchState =>
      i1.$$SearchStateTableTableManager(_db, _db.searchState);
  i2.$$SearchQueueTableTableManager get searchQueue =>
      i2.$$SearchQueueTableTableManager(_db, _db.searchQueue);
  i3.$$SearchLookupTableTableManager get searchLookup =>
      i3.$$SearchLookupTableTableManager(_db, _db.searchLookup);
  i4.$$SearchIndexTableTableManager get searchIndex =>
      i4.$$SearchIndexTableTableManager(_db, _db.searchIndex);
  i5.$$NotesTableTableManager get notes =>
      i5.$$NotesTableTableManager(_db, _db.notes);
  i5.$$TagsTableTableManager get tags =>
      i5.$$TagsTableTableManager(_db, _db.tags);
  i5.$$ArticlesTableTableManager get articles =>
      i5.$$ArticlesTableTableManager(_db, _db.articles);
  i5.$$BoardsTableTableManager get boards =>
      i5.$$BoardsTableTableManager(_db, _db.boards);
  i5.$$NoteNodesTableTableManager get noteNodes =>
      i5.$$NoteNodesTableTableManager(_db, _db.noteNodes);
}

class $NotesTable extends i6.Notes with i0.TableInfo<$NotesTable, i5.Note> {
  @override
  final i0.GeneratedDatabase attachedDatabase;
  final String? _alias;
  $NotesTable(this.attachedDatabase, [this._alias]);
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
  static const i0.VerificationMeta _userIdMeta = const i0.VerificationMeta(
    'userId',
  );
  @override
  late final i0.GeneratedColumn<String> userId = i0.GeneratedColumn<String>(
    'user_id',
    aliasedName,
    false,
    type: i0.DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const i0.VerificationMeta _projectIdMeta = const i0.VerificationMeta(
    'projectId',
  );
  @override
  late final i0.GeneratedColumn<String> projectId = i0.GeneratedColumn<String>(
    'project_id',
    aliasedName,
    true,
    type: i0.DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const i0.VerificationMeta _titleMeta = const i0.VerificationMeta(
    'title',
  );
  @override
  late final i0.GeneratedColumn<String> title = i0.GeneratedColumn<String>(
    'title',
    aliasedName,
    true,
    type: i0.DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const i0.VerificationMeta _descriptionMeta = const i0.VerificationMeta(
    'description',
  );
  @override
  late final i0.GeneratedColumn<String> description =
      i0.GeneratedColumn<String>(
        'description',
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
    userId,
    projectId,
    title,
    description,
  ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'project_notes';
  @override
  i0.VerificationContext validateIntegrity(
    i0.Insertable<i5.Note> instance, {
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
    if (data.containsKey('user_id')) {
      context.handle(
        _userIdMeta,
        userId.isAcceptableOrUnknown(data['user_id']!, _userIdMeta),
      );
    } else if (isInserting) {
      context.missing(_userIdMeta);
    }
    if (data.containsKey('project_id')) {
      context.handle(
        _projectIdMeta,
        projectId.isAcceptableOrUnknown(data['project_id']!, _projectIdMeta),
      );
    }
    if (data.containsKey('title')) {
      context.handle(
        _titleMeta,
        title.isAcceptableOrUnknown(data['title']!, _titleMeta),
      );
    }
    if (data.containsKey('description')) {
      context.handle(
        _descriptionMeta,
        description.isAcceptableOrUnknown(
          data['description']!,
          _descriptionMeta,
        ),
      );
    }
    return context;
  }

  @override
  Set<i0.GeneratedColumn> get $primaryKey => {userId, id};
  @override
  i5.Note map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return i5.Note(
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
      id: attachedDatabase.typeMapping.read(
        i0.DriftSqlType.string,
        data['${effectivePrefix}id'],
      )!,
      userId: attachedDatabase.typeMapping.read(
        i0.DriftSqlType.string,
        data['${effectivePrefix}user_id'],
      )!,
      projectId: attachedDatabase.typeMapping.read(
        i0.DriftSqlType.string,
        data['${effectivePrefix}project_id'],
      ),
      title: attachedDatabase.typeMapping.read(
        i0.DriftSqlType.string,
        data['${effectivePrefix}title'],
      ),
      description: attachedDatabase.typeMapping.read(
        i0.DriftSqlType.string,
        data['${effectivePrefix}description'],
      ),
    );
  }

  @override
  $NotesTable createAlias(String alias) {
    return $NotesTable(attachedDatabase, alias);
  }
}

class Note extends i0.DataClass implements i0.Insertable<i5.Note> {
  final DateTime updatedAt;
  final DateTime? deletedAt;
  final DateTime? deletedAtLocal;
  final String id;
  final String userId;
  final String? projectId;
  final String? title;
  final String? description;
  const Note({
    required this.updatedAt,
    this.deletedAt,
    this.deletedAtLocal,
    required this.id,
    required this.userId,
    this.projectId,
    this.title,
    this.description,
  });
  @override
  Map<String, i0.Expression> toColumns(bool nullToAbsent) {
    final map = <String, i0.Expression>{};
    map['updated_at'] = i0.Variable<DateTime>(updatedAt);
    if (!nullToAbsent || deletedAt != null) {
      map['deleted_at'] = i0.Variable<DateTime>(deletedAt);
    }
    if (!nullToAbsent || deletedAtLocal != null) {
      map['deleted_at_local'] = i0.Variable<DateTime>(deletedAtLocal);
    }
    map['id'] = i0.Variable<String>(id);
    map['user_id'] = i0.Variable<String>(userId);
    if (!nullToAbsent || projectId != null) {
      map['project_id'] = i0.Variable<String>(projectId);
    }
    if (!nullToAbsent || title != null) {
      map['title'] = i0.Variable<String>(title);
    }
    if (!nullToAbsent || description != null) {
      map['description'] = i0.Variable<String>(description);
    }
    return map;
  }

  i5.NotesCompanion toCompanion(bool nullToAbsent) {
    return i5.NotesCompanion(
      updatedAt: i0.Value(updatedAt),
      deletedAt: deletedAt == null && nullToAbsent
          ? const i0.Value.absent()
          : i0.Value(deletedAt),
      deletedAtLocal: deletedAtLocal == null && nullToAbsent
          ? const i0.Value.absent()
          : i0.Value(deletedAtLocal),
      id: i0.Value(id),
      userId: i0.Value(userId),
      projectId: projectId == null && nullToAbsent
          ? const i0.Value.absent()
          : i0.Value(projectId),
      title: title == null && nullToAbsent
          ? const i0.Value.absent()
          : i0.Value(title),
      description: description == null && nullToAbsent
          ? const i0.Value.absent()
          : i0.Value(description),
    );
  }

  factory Note.fromJson(
    Map<String, dynamic> json, {
    i0.ValueSerializer? serializer,
  }) {
    serializer ??= i0.driftRuntimeOptions.defaultSerializer;
    return Note(
      updatedAt: serializer.fromJson<DateTime>(json['updatedAt']),
      deletedAt: serializer.fromJson<DateTime?>(json['deletedAt']),
      deletedAtLocal: serializer.fromJson<DateTime?>(json['deletedAtLocal']),
      id: serializer.fromJson<String>(json['id']),
      userId: serializer.fromJson<String>(json['userId']),
      projectId: serializer.fromJson<String?>(json['projectId']),
      title: serializer.fromJson<String?>(json['title']),
      description: serializer.fromJson<String?>(json['description']),
    );
  }
  @override
  Map<String, dynamic> toJson({i0.ValueSerializer? serializer}) {
    serializer ??= i0.driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'updatedAt': serializer.toJson<DateTime>(updatedAt),
      'deletedAt': serializer.toJson<DateTime?>(deletedAt),
      'deletedAtLocal': serializer.toJson<DateTime?>(deletedAtLocal),
      'id': serializer.toJson<String>(id),
      'userId': serializer.toJson<String>(userId),
      'projectId': serializer.toJson<String?>(projectId),
      'title': serializer.toJson<String?>(title),
      'description': serializer.toJson<String?>(description),
    };
  }

  i5.Note copyWith({
    DateTime? updatedAt,
    i0.Value<DateTime?> deletedAt = const i0.Value.absent(),
    i0.Value<DateTime?> deletedAtLocal = const i0.Value.absent(),
    String? id,
    String? userId,
    i0.Value<String?> projectId = const i0.Value.absent(),
    i0.Value<String?> title = const i0.Value.absent(),
    i0.Value<String?> description = const i0.Value.absent(),
  }) => i5.Note(
    updatedAt: updatedAt ?? this.updatedAt,
    deletedAt: deletedAt.present ? deletedAt.value : this.deletedAt,
    deletedAtLocal: deletedAtLocal.present
        ? deletedAtLocal.value
        : this.deletedAtLocal,
    id: id ?? this.id,
    userId: userId ?? this.userId,
    projectId: projectId.present ? projectId.value : this.projectId,
    title: title.present ? title.value : this.title,
    description: description.present ? description.value : this.description,
  );
  Note copyWithCompanion(i5.NotesCompanion data) {
    return Note(
      updatedAt: data.updatedAt.present ? data.updatedAt.value : this.updatedAt,
      deletedAt: data.deletedAt.present ? data.deletedAt.value : this.deletedAt,
      deletedAtLocal: data.deletedAtLocal.present
          ? data.deletedAtLocal.value
          : this.deletedAtLocal,
      id: data.id.present ? data.id.value : this.id,
      userId: data.userId.present ? data.userId.value : this.userId,
      projectId: data.projectId.present ? data.projectId.value : this.projectId,
      title: data.title.present ? data.title.value : this.title,
      description: data.description.present
          ? data.description.value
          : this.description,
    );
  }

  @override
  String toString() {
    return (StringBuffer('Note(')
          ..write('updatedAt: $updatedAt, ')
          ..write('deletedAt: $deletedAt, ')
          ..write('deletedAtLocal: $deletedAtLocal, ')
          ..write('id: $id, ')
          ..write('userId: $userId, ')
          ..write('projectId: $projectId, ')
          ..write('title: $title, ')
          ..write('description: $description')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(
    updatedAt,
    deletedAt,
    deletedAtLocal,
    id,
    userId,
    projectId,
    title,
    description,
  );
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is i5.Note &&
          other.updatedAt == this.updatedAt &&
          other.deletedAt == this.deletedAt &&
          other.deletedAtLocal == this.deletedAtLocal &&
          other.id == this.id &&
          other.userId == this.userId &&
          other.projectId == this.projectId &&
          other.title == this.title &&
          other.description == this.description);
}

class NotesCompanion extends i0.UpdateCompanion<i5.Note> {
  final i0.Value<DateTime> updatedAt;
  final i0.Value<DateTime?> deletedAt;
  final i0.Value<DateTime?> deletedAtLocal;
  final i0.Value<String> id;
  final i0.Value<String> userId;
  final i0.Value<String?> projectId;
  final i0.Value<String?> title;
  final i0.Value<String?> description;
  final i0.Value<int> rowid;
  const NotesCompanion({
    this.updatedAt = const i0.Value.absent(),
    this.deletedAt = const i0.Value.absent(),
    this.deletedAtLocal = const i0.Value.absent(),
    this.id = const i0.Value.absent(),
    this.userId = const i0.Value.absent(),
    this.projectId = const i0.Value.absent(),
    this.title = const i0.Value.absent(),
    this.description = const i0.Value.absent(),
    this.rowid = const i0.Value.absent(),
  });
  NotesCompanion.insert({
    required DateTime updatedAt,
    this.deletedAt = const i0.Value.absent(),
    this.deletedAtLocal = const i0.Value.absent(),
    required String id,
    required String userId,
    this.projectId = const i0.Value.absent(),
    this.title = const i0.Value.absent(),
    this.description = const i0.Value.absent(),
    this.rowid = const i0.Value.absent(),
  }) : updatedAt = i0.Value(updatedAt),
       id = i0.Value(id),
       userId = i0.Value(userId);
  static i0.Insertable<i5.Note> custom({
    i0.Expression<DateTime>? updatedAt,
    i0.Expression<DateTime>? deletedAt,
    i0.Expression<DateTime>? deletedAtLocal,
    i0.Expression<String>? id,
    i0.Expression<String>? userId,
    i0.Expression<String>? projectId,
    i0.Expression<String>? title,
    i0.Expression<String>? description,
    i0.Expression<int>? rowid,
  }) {
    return i0.RawValuesInsertable({
      if (updatedAt != null) 'updated_at': updatedAt,
      if (deletedAt != null) 'deleted_at': deletedAt,
      if (deletedAtLocal != null) 'deleted_at_local': deletedAtLocal,
      if (id != null) 'id': id,
      if (userId != null) 'user_id': userId,
      if (projectId != null) 'project_id': projectId,
      if (title != null) 'title': title,
      if (description != null) 'description': description,
      if (rowid != null) 'rowid': rowid,
    });
  }

  i5.NotesCompanion copyWith({
    i0.Value<DateTime>? updatedAt,
    i0.Value<DateTime?>? deletedAt,
    i0.Value<DateTime?>? deletedAtLocal,
    i0.Value<String>? id,
    i0.Value<String>? userId,
    i0.Value<String?>? projectId,
    i0.Value<String?>? title,
    i0.Value<String?>? description,
    i0.Value<int>? rowid,
  }) {
    return i5.NotesCompanion(
      updatedAt: updatedAt ?? this.updatedAt,
      deletedAt: deletedAt ?? this.deletedAt,
      deletedAtLocal: deletedAtLocal ?? this.deletedAtLocal,
      id: id ?? this.id,
      userId: userId ?? this.userId,
      projectId: projectId ?? this.projectId,
      title: title ?? this.title,
      description: description ?? this.description,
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
    if (userId.present) {
      map['user_id'] = i0.Variable<String>(userId.value);
    }
    if (projectId.present) {
      map['project_id'] = i0.Variable<String>(projectId.value);
    }
    if (title.present) {
      map['title'] = i0.Variable<String>(title.value);
    }
    if (description.present) {
      map['description'] = i0.Variable<String>(description.value);
    }
    if (rowid.present) {
      map['rowid'] = i0.Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('NotesCompanion(')
          ..write('updatedAt: $updatedAt, ')
          ..write('deletedAt: $deletedAt, ')
          ..write('deletedAtLocal: $deletedAtLocal, ')
          ..write('id: $id, ')
          ..write('userId: $userId, ')
          ..write('projectId: $projectId, ')
          ..write('title: $title, ')
          ..write('description: $description, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $TagsTable extends i6.Tags with i0.TableInfo<$TagsTable, i5.Tag> {
  @override
  final i0.GeneratedDatabase attachedDatabase;
  final String? _alias;
  $TagsTable(this.attachedDatabase, [this._alias]);
  static const i0.VerificationMeta _idMeta = const i0.VerificationMeta('id');
  @override
  late final i0.GeneratedColumn<String> id = i0.GeneratedColumn<String>(
    'id',
    aliasedName,
    false,
    type: i0.DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const i0.VerificationMeta _labelMeta = const i0.VerificationMeta(
    'label',
  );
  @override
  late final i0.GeneratedColumn<String> label = i0.GeneratedColumn<String>(
    'label',
    aliasedName,
    false,
    type: i0.DriftSqlType.string,
    requiredDuringInsert: true,
  );
  @override
  List<i0.GeneratedColumn> get $columns => [id, label];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'tags';
  @override
  i0.VerificationContext validateIntegrity(
    i0.Insertable<i5.Tag> instance, {
    bool isInserting = false,
  }) {
    final context = i0.VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('id')) {
      context.handle(_idMeta, id.isAcceptableOrUnknown(data['id']!, _idMeta));
    } else if (isInserting) {
      context.missing(_idMeta);
    }
    if (data.containsKey('label')) {
      context.handle(
        _labelMeta,
        label.isAcceptableOrUnknown(data['label']!, _labelMeta),
      );
    } else if (isInserting) {
      context.missing(_labelMeta);
    }
    return context;
  }

  @override
  Set<i0.GeneratedColumn> get $primaryKey => {id};
  @override
  i5.Tag map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return i5.Tag(
      id: attachedDatabase.typeMapping.read(
        i0.DriftSqlType.string,
        data['${effectivePrefix}id'],
      )!,
      label: attachedDatabase.typeMapping.read(
        i0.DriftSqlType.string,
        data['${effectivePrefix}label'],
      )!,
    );
  }

  @override
  $TagsTable createAlias(String alias) {
    return $TagsTable(attachedDatabase, alias);
  }
}

class Tag extends i0.DataClass implements i0.Insertable<i5.Tag> {
  final String id;
  final String label;
  const Tag({required this.id, required this.label});
  @override
  Map<String, i0.Expression> toColumns(bool nullToAbsent) {
    final map = <String, i0.Expression>{};
    map['id'] = i0.Variable<String>(id);
    map['label'] = i0.Variable<String>(label);
    return map;
  }

  i5.TagsCompanion toCompanion(bool nullToAbsent) {
    return i5.TagsCompanion(id: i0.Value(id), label: i0.Value(label));
  }

  factory Tag.fromJson(
    Map<String, dynamic> json, {
    i0.ValueSerializer? serializer,
  }) {
    serializer ??= i0.driftRuntimeOptions.defaultSerializer;
    return Tag(
      id: serializer.fromJson<String>(json['id']),
      label: serializer.fromJson<String>(json['label']),
    );
  }
  @override
  Map<String, dynamic> toJson({i0.ValueSerializer? serializer}) {
    serializer ??= i0.driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'id': serializer.toJson<String>(id),
      'label': serializer.toJson<String>(label),
    };
  }

  i5.Tag copyWith({String? id, String? label}) =>
      i5.Tag(id: id ?? this.id, label: label ?? this.label);
  Tag copyWithCompanion(i5.TagsCompanion data) {
    return Tag(
      id: data.id.present ? data.id.value : this.id,
      label: data.label.present ? data.label.value : this.label,
    );
  }

  @override
  String toString() {
    return (StringBuffer('Tag(')
          ..write('id: $id, ')
          ..write('label: $label')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(id, label);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is i5.Tag && other.id == this.id && other.label == this.label);
}

class TagsCompanion extends i0.UpdateCompanion<i5.Tag> {
  final i0.Value<String> id;
  final i0.Value<String> label;
  final i0.Value<int> rowid;
  const TagsCompanion({
    this.id = const i0.Value.absent(),
    this.label = const i0.Value.absent(),
    this.rowid = const i0.Value.absent(),
  });
  TagsCompanion.insert({
    required String id,
    required String label,
    this.rowid = const i0.Value.absent(),
  }) : id = i0.Value(id),
       label = i0.Value(label);
  static i0.Insertable<i5.Tag> custom({
    i0.Expression<String>? id,
    i0.Expression<String>? label,
    i0.Expression<int>? rowid,
  }) {
    return i0.RawValuesInsertable({
      if (id != null) 'id': id,
      if (label != null) 'label': label,
      if (rowid != null) 'rowid': rowid,
    });
  }

  i5.TagsCompanion copyWith({
    i0.Value<String>? id,
    i0.Value<String>? label,
    i0.Value<int>? rowid,
  }) {
    return i5.TagsCompanion(
      id: id ?? this.id,
      label: label ?? this.label,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, i0.Expression> toColumns(bool nullToAbsent) {
    final map = <String, i0.Expression>{};
    if (id.present) {
      map['id'] = i0.Variable<String>(id.value);
    }
    if (label.present) {
      map['label'] = i0.Variable<String>(label.value);
    }
    if (rowid.present) {
      map['rowid'] = i0.Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('TagsCompanion(')
          ..write('id: $id, ')
          ..write('label: $label, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $ArticlesTable extends i6.Articles
    with i0.TableInfo<$ArticlesTable, i5.Article> {
  @override
  final i0.GeneratedDatabase attachedDatabase;
  final String? _alias;
  $ArticlesTable(this.attachedDatabase, [this._alias]);
  static const i0.VerificationMeta _idMeta = const i0.VerificationMeta('id');
  @override
  late final i0.GeneratedColumn<String> id = i0.GeneratedColumn<String>(
    'id',
    aliasedName,
    false,
    type: i0.DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const i0.VerificationMeta _userIdMeta = const i0.VerificationMeta(
    'userId',
  );
  @override
  late final i0.GeneratedColumn<String> userId = i0.GeneratedColumn<String>(
    'user_id',
    aliasedName,
    false,
    type: i0.DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const i0.VerificationMeta _headlineMeta = const i0.VerificationMeta(
    'headline',
  );
  @override
  late final i0.GeneratedColumn<String> headline = i0.GeneratedColumn<String>(
    'headline',
    aliasedName,
    false,
    type: i0.DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const i0.VerificationMeta _bodyMeta = const i0.VerificationMeta(
    'body',
  );
  @override
  late final i0.GeneratedColumn<String> body = i0.GeneratedColumn<String>(
    'body',
    aliasedName,
    true,
    type: i0.DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const i0.VerificationMeta _archivedMeta = const i0.VerificationMeta(
    'archived',
  );
  @override
  late final i0.GeneratedColumn<bool> archived = i0.GeneratedColumn<bool>(
    'archived',
    aliasedName,
    false,
    type: i0.DriftSqlType.bool,
    requiredDuringInsert: false,
    defaultConstraints: i0.GeneratedColumn.constraintIsAlways(
      'CHECK ("archived" IN (0, 1))',
    ),
    defaultValue: const i7.Constant(false),
  );
  @override
  List<i0.GeneratedColumn> get $columns => [
    id,
    userId,
    headline,
    body,
    archived,
  ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'articles';
  @override
  i0.VerificationContext validateIntegrity(
    i0.Insertable<i5.Article> instance, {
    bool isInserting = false,
  }) {
    final context = i0.VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('id')) {
      context.handle(_idMeta, id.isAcceptableOrUnknown(data['id']!, _idMeta));
    } else if (isInserting) {
      context.missing(_idMeta);
    }
    if (data.containsKey('user_id')) {
      context.handle(
        _userIdMeta,
        userId.isAcceptableOrUnknown(data['user_id']!, _userIdMeta),
      );
    } else if (isInserting) {
      context.missing(_userIdMeta);
    }
    if (data.containsKey('headline')) {
      context.handle(
        _headlineMeta,
        headline.isAcceptableOrUnknown(data['headline']!, _headlineMeta),
      );
    } else if (isInserting) {
      context.missing(_headlineMeta);
    }
    if (data.containsKey('body')) {
      context.handle(
        _bodyMeta,
        body.isAcceptableOrUnknown(data['body']!, _bodyMeta),
      );
    }
    if (data.containsKey('archived')) {
      context.handle(
        _archivedMeta,
        archived.isAcceptableOrUnknown(data['archived']!, _archivedMeta),
      );
    }
    return context;
  }

  @override
  Set<i0.GeneratedColumn> get $primaryKey => {id};
  @override
  i5.Article map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return i5.Article(
      id: attachedDatabase.typeMapping.read(
        i0.DriftSqlType.string,
        data['${effectivePrefix}id'],
      )!,
      userId: attachedDatabase.typeMapping.read(
        i0.DriftSqlType.string,
        data['${effectivePrefix}user_id'],
      )!,
      headline: attachedDatabase.typeMapping.read(
        i0.DriftSqlType.string,
        data['${effectivePrefix}headline'],
      )!,
      body: attachedDatabase.typeMapping.read(
        i0.DriftSqlType.string,
        data['${effectivePrefix}body'],
      ),
      archived: attachedDatabase.typeMapping.read(
        i0.DriftSqlType.bool,
        data['${effectivePrefix}archived'],
      )!,
    );
  }

  @override
  $ArticlesTable createAlias(String alias) {
    return $ArticlesTable(attachedDatabase, alias);
  }
}

class Article extends i0.DataClass implements i0.Insertable<i5.Article> {
  final String id;
  final String userId;
  final String headline;
  final String? body;
  final bool archived;
  const Article({
    required this.id,
    required this.userId,
    required this.headline,
    this.body,
    required this.archived,
  });
  @override
  Map<String, i0.Expression> toColumns(bool nullToAbsent) {
    final map = <String, i0.Expression>{};
    map['id'] = i0.Variable<String>(id);
    map['user_id'] = i0.Variable<String>(userId);
    map['headline'] = i0.Variable<String>(headline);
    if (!nullToAbsent || body != null) {
      map['body'] = i0.Variable<String>(body);
    }
    map['archived'] = i0.Variable<bool>(archived);
    return map;
  }

  i5.ArticlesCompanion toCompanion(bool nullToAbsent) {
    return i5.ArticlesCompanion(
      id: i0.Value(id),
      userId: i0.Value(userId),
      headline: i0.Value(headline),
      body: body == null && nullToAbsent
          ? const i0.Value.absent()
          : i0.Value(body),
      archived: i0.Value(archived),
    );
  }

  factory Article.fromJson(
    Map<String, dynamic> json, {
    i0.ValueSerializer? serializer,
  }) {
    serializer ??= i0.driftRuntimeOptions.defaultSerializer;
    return Article(
      id: serializer.fromJson<String>(json['id']),
      userId: serializer.fromJson<String>(json['userId']),
      headline: serializer.fromJson<String>(json['headline']),
      body: serializer.fromJson<String?>(json['body']),
      archived: serializer.fromJson<bool>(json['archived']),
    );
  }
  @override
  Map<String, dynamic> toJson({i0.ValueSerializer? serializer}) {
    serializer ??= i0.driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'id': serializer.toJson<String>(id),
      'userId': serializer.toJson<String>(userId),
      'headline': serializer.toJson<String>(headline),
      'body': serializer.toJson<String?>(body),
      'archived': serializer.toJson<bool>(archived),
    };
  }

  i5.Article copyWith({
    String? id,
    String? userId,
    String? headline,
    i0.Value<String?> body = const i0.Value.absent(),
    bool? archived,
  }) => i5.Article(
    id: id ?? this.id,
    userId: userId ?? this.userId,
    headline: headline ?? this.headline,
    body: body.present ? body.value : this.body,
    archived: archived ?? this.archived,
  );
  Article copyWithCompanion(i5.ArticlesCompanion data) {
    return Article(
      id: data.id.present ? data.id.value : this.id,
      userId: data.userId.present ? data.userId.value : this.userId,
      headline: data.headline.present ? data.headline.value : this.headline,
      body: data.body.present ? data.body.value : this.body,
      archived: data.archived.present ? data.archived.value : this.archived,
    );
  }

  @override
  String toString() {
    return (StringBuffer('Article(')
          ..write('id: $id, ')
          ..write('userId: $userId, ')
          ..write('headline: $headline, ')
          ..write('body: $body, ')
          ..write('archived: $archived')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(id, userId, headline, body, archived);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is i5.Article &&
          other.id == this.id &&
          other.userId == this.userId &&
          other.headline == this.headline &&
          other.body == this.body &&
          other.archived == this.archived);
}

class ArticlesCompanion extends i0.UpdateCompanion<i5.Article> {
  final i0.Value<String> id;
  final i0.Value<String> userId;
  final i0.Value<String> headline;
  final i0.Value<String?> body;
  final i0.Value<bool> archived;
  final i0.Value<int> rowid;
  const ArticlesCompanion({
    this.id = const i0.Value.absent(),
    this.userId = const i0.Value.absent(),
    this.headline = const i0.Value.absent(),
    this.body = const i0.Value.absent(),
    this.archived = const i0.Value.absent(),
    this.rowid = const i0.Value.absent(),
  });
  ArticlesCompanion.insert({
    required String id,
    required String userId,
    required String headline,
    this.body = const i0.Value.absent(),
    this.archived = const i0.Value.absent(),
    this.rowid = const i0.Value.absent(),
  }) : id = i0.Value(id),
       userId = i0.Value(userId),
       headline = i0.Value(headline);
  static i0.Insertable<i5.Article> custom({
    i0.Expression<String>? id,
    i0.Expression<String>? userId,
    i0.Expression<String>? headline,
    i0.Expression<String>? body,
    i0.Expression<bool>? archived,
    i0.Expression<int>? rowid,
  }) {
    return i0.RawValuesInsertable({
      if (id != null) 'id': id,
      if (userId != null) 'user_id': userId,
      if (headline != null) 'headline': headline,
      if (body != null) 'body': body,
      if (archived != null) 'archived': archived,
      if (rowid != null) 'rowid': rowid,
    });
  }

  i5.ArticlesCompanion copyWith({
    i0.Value<String>? id,
    i0.Value<String>? userId,
    i0.Value<String>? headline,
    i0.Value<String?>? body,
    i0.Value<bool>? archived,
    i0.Value<int>? rowid,
  }) {
    return i5.ArticlesCompanion(
      id: id ?? this.id,
      userId: userId ?? this.userId,
      headline: headline ?? this.headline,
      body: body ?? this.body,
      archived: archived ?? this.archived,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, i0.Expression> toColumns(bool nullToAbsent) {
    final map = <String, i0.Expression>{};
    if (id.present) {
      map['id'] = i0.Variable<String>(id.value);
    }
    if (userId.present) {
      map['user_id'] = i0.Variable<String>(userId.value);
    }
    if (headline.present) {
      map['headline'] = i0.Variable<String>(headline.value);
    }
    if (body.present) {
      map['body'] = i0.Variable<String>(body.value);
    }
    if (archived.present) {
      map['archived'] = i0.Variable<bool>(archived.value);
    }
    if (rowid.present) {
      map['rowid'] = i0.Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('ArticlesCompanion(')
          ..write('id: $id, ')
          ..write('userId: $userId, ')
          ..write('headline: $headline, ')
          ..write('body: $body, ')
          ..write('archived: $archived, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $BoardsTable extends i6.Boards with i0.TableInfo<$BoardsTable, i5.Board> {
  @override
  final i0.GeneratedDatabase attachedDatabase;
  final String? _alias;
  $BoardsTable(this.attachedDatabase, [this._alias]);
  static const i0.VerificationMeta _boardIdMeta = const i0.VerificationMeta(
    'boardId',
  );
  @override
  late final i0.GeneratedColumn<String> boardId = i0.GeneratedColumn<String>(
    'board_id',
    aliasedName,
    false,
    type: i0.DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const i0.VerificationMeta _nameMeta = const i0.VerificationMeta(
    'name',
  );
  @override
  late final i0.GeneratedColumn<String> name = i0.GeneratedColumn<String>(
    'name',
    aliasedName,
    false,
    type: i0.DriftSqlType.string,
    requiredDuringInsert: true,
  );
  @override
  List<i0.GeneratedColumn> get $columns => [boardId, name];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'boards';
  @override
  i0.VerificationContext validateIntegrity(
    i0.Insertable<i5.Board> instance, {
    bool isInserting = false,
  }) {
    final context = i0.VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('board_id')) {
      context.handle(
        _boardIdMeta,
        boardId.isAcceptableOrUnknown(data['board_id']!, _boardIdMeta),
      );
    } else if (isInserting) {
      context.missing(_boardIdMeta);
    }
    if (data.containsKey('name')) {
      context.handle(
        _nameMeta,
        name.isAcceptableOrUnknown(data['name']!, _nameMeta),
      );
    } else if (isInserting) {
      context.missing(_nameMeta);
    }
    return context;
  }

  @override
  Set<i0.GeneratedColumn> get $primaryKey => {boardId};
  @override
  i5.Board map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return i5.Board(
      boardId: attachedDatabase.typeMapping.read(
        i0.DriftSqlType.string,
        data['${effectivePrefix}board_id'],
      )!,
      name: attachedDatabase.typeMapping.read(
        i0.DriftSqlType.string,
        data['${effectivePrefix}name'],
      )!,
    );
  }

  @override
  $BoardsTable createAlias(String alias) {
    return $BoardsTable(attachedDatabase, alias);
  }
}

class Board extends i0.DataClass implements i0.Insertable<i5.Board> {
  final String boardId;
  final String name;
  const Board({required this.boardId, required this.name});
  @override
  Map<String, i0.Expression> toColumns(bool nullToAbsent) {
    final map = <String, i0.Expression>{};
    map['board_id'] = i0.Variable<String>(boardId);
    map['name'] = i0.Variable<String>(name);
    return map;
  }

  i5.BoardsCompanion toCompanion(bool nullToAbsent) {
    return i5.BoardsCompanion(boardId: i0.Value(boardId), name: i0.Value(name));
  }

  factory Board.fromJson(
    Map<String, dynamic> json, {
    i0.ValueSerializer? serializer,
  }) {
    serializer ??= i0.driftRuntimeOptions.defaultSerializer;
    return Board(
      boardId: serializer.fromJson<String>(json['boardId']),
      name: serializer.fromJson<String>(json['name']),
    );
  }
  @override
  Map<String, dynamic> toJson({i0.ValueSerializer? serializer}) {
    serializer ??= i0.driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'boardId': serializer.toJson<String>(boardId),
      'name': serializer.toJson<String>(name),
    };
  }

  i5.Board copyWith({String? boardId, String? name}) =>
      i5.Board(boardId: boardId ?? this.boardId, name: name ?? this.name);
  Board copyWithCompanion(i5.BoardsCompanion data) {
    return Board(
      boardId: data.boardId.present ? data.boardId.value : this.boardId,
      name: data.name.present ? data.name.value : this.name,
    );
  }

  @override
  String toString() {
    return (StringBuffer('Board(')
          ..write('boardId: $boardId, ')
          ..write('name: $name')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(boardId, name);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is i5.Board &&
          other.boardId == this.boardId &&
          other.name == this.name);
}

class BoardsCompanion extends i0.UpdateCompanion<i5.Board> {
  final i0.Value<String> boardId;
  final i0.Value<String> name;
  final i0.Value<int> rowid;
  const BoardsCompanion({
    this.boardId = const i0.Value.absent(),
    this.name = const i0.Value.absent(),
    this.rowid = const i0.Value.absent(),
  });
  BoardsCompanion.insert({
    required String boardId,
    required String name,
    this.rowid = const i0.Value.absent(),
  }) : boardId = i0.Value(boardId),
       name = i0.Value(name);
  static i0.Insertable<i5.Board> custom({
    i0.Expression<String>? boardId,
    i0.Expression<String>? name,
    i0.Expression<int>? rowid,
  }) {
    return i0.RawValuesInsertable({
      if (boardId != null) 'board_id': boardId,
      if (name != null) 'name': name,
      if (rowid != null) 'rowid': rowid,
    });
  }

  i5.BoardsCompanion copyWith({
    i0.Value<String>? boardId,
    i0.Value<String>? name,
    i0.Value<int>? rowid,
  }) {
    return i5.BoardsCompanion(
      boardId: boardId ?? this.boardId,
      name: name ?? this.name,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, i0.Expression> toColumns(bool nullToAbsent) {
    final map = <String, i0.Expression>{};
    if (boardId.present) {
      map['board_id'] = i0.Variable<String>(boardId.value);
    }
    if (name.present) {
      map['name'] = i0.Variable<String>(name.value);
    }
    if (rowid.present) {
      map['rowid'] = i0.Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('BoardsCompanion(')
          ..write('boardId: $boardId, ')
          ..write('name: $name, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $NoteNodesTable extends i6.NoteNodes
    with i0.TableInfo<$NoteNodesTable, i5.NoteNode> {
  @override
  final i0.GeneratedDatabase attachedDatabase;
  final String? _alias;
  $NoteNodesTable(this.attachedDatabase, [this._alias]);
  static const i0.VerificationMeta _idMeta = const i0.VerificationMeta('id');
  @override
  late final i0.GeneratedColumn<String> id = i0.GeneratedColumn<String>(
    'id',
    aliasedName,
    false,
    type: i0.DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const i0.VerificationMeta _noteIdMeta = const i0.VerificationMeta(
    'noteId',
  );
  @override
  late final i0.GeneratedColumn<String> noteId = i0.GeneratedColumn<String>(
    'note_id',
    aliasedName,
    false,
    type: i0.DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const i0.VerificationMeta _userIdMeta = const i0.VerificationMeta(
    'userId',
  );
  @override
  late final i0.GeneratedColumn<String> userId = i0.GeneratedColumn<String>(
    'user_id',
    aliasedName,
    false,
    type: i0.DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const i0.VerificationMeta _bodyMeta = const i0.VerificationMeta(
    'body',
  );
  @override
  late final i0.GeneratedColumn<String> body = i0.GeneratedColumn<String>(
    'body',
    aliasedName,
    false,
    type: i0.DriftSqlType.string,
    requiredDuringInsert: true,
  );
  @override
  List<i0.GeneratedColumn> get $columns => [id, noteId, userId, body];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'note_nodes';
  @override
  i0.VerificationContext validateIntegrity(
    i0.Insertable<i5.NoteNode> instance, {
    bool isInserting = false,
  }) {
    final context = i0.VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('id')) {
      context.handle(_idMeta, id.isAcceptableOrUnknown(data['id']!, _idMeta));
    } else if (isInserting) {
      context.missing(_idMeta);
    }
    if (data.containsKey('note_id')) {
      context.handle(
        _noteIdMeta,
        noteId.isAcceptableOrUnknown(data['note_id']!, _noteIdMeta),
      );
    } else if (isInserting) {
      context.missing(_noteIdMeta);
    }
    if (data.containsKey('user_id')) {
      context.handle(
        _userIdMeta,
        userId.isAcceptableOrUnknown(data['user_id']!, _userIdMeta),
      );
    } else if (isInserting) {
      context.missing(_userIdMeta);
    }
    if (data.containsKey('body')) {
      context.handle(
        _bodyMeta,
        body.isAcceptableOrUnknown(data['body']!, _bodyMeta),
      );
    } else if (isInserting) {
      context.missing(_bodyMeta);
    }
    return context;
  }

  @override
  Set<i0.GeneratedColumn> get $primaryKey => {id};
  @override
  i5.NoteNode map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return i5.NoteNode(
      id: attachedDatabase.typeMapping.read(
        i0.DriftSqlType.string,
        data['${effectivePrefix}id'],
      )!,
      noteId: attachedDatabase.typeMapping.read(
        i0.DriftSqlType.string,
        data['${effectivePrefix}note_id'],
      )!,
      userId: attachedDatabase.typeMapping.read(
        i0.DriftSqlType.string,
        data['${effectivePrefix}user_id'],
      )!,
      body: attachedDatabase.typeMapping.read(
        i0.DriftSqlType.string,
        data['${effectivePrefix}body'],
      )!,
    );
  }

  @override
  $NoteNodesTable createAlias(String alias) {
    return $NoteNodesTable(attachedDatabase, alias);
  }
}

class NoteNode extends i0.DataClass implements i0.Insertable<i5.NoteNode> {
  final String id;
  final String noteId;
  final String userId;
  final String body;
  const NoteNode({
    required this.id,
    required this.noteId,
    required this.userId,
    required this.body,
  });
  @override
  Map<String, i0.Expression> toColumns(bool nullToAbsent) {
    final map = <String, i0.Expression>{};
    map['id'] = i0.Variable<String>(id);
    map['note_id'] = i0.Variable<String>(noteId);
    map['user_id'] = i0.Variable<String>(userId);
    map['body'] = i0.Variable<String>(body);
    return map;
  }

  i5.NoteNodesCompanion toCompanion(bool nullToAbsent) {
    return i5.NoteNodesCompanion(
      id: i0.Value(id),
      noteId: i0.Value(noteId),
      userId: i0.Value(userId),
      body: i0.Value(body),
    );
  }

  factory NoteNode.fromJson(
    Map<String, dynamic> json, {
    i0.ValueSerializer? serializer,
  }) {
    serializer ??= i0.driftRuntimeOptions.defaultSerializer;
    return NoteNode(
      id: serializer.fromJson<String>(json['id']),
      noteId: serializer.fromJson<String>(json['noteId']),
      userId: serializer.fromJson<String>(json['userId']),
      body: serializer.fromJson<String>(json['body']),
    );
  }
  @override
  Map<String, dynamic> toJson({i0.ValueSerializer? serializer}) {
    serializer ??= i0.driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'id': serializer.toJson<String>(id),
      'noteId': serializer.toJson<String>(noteId),
      'userId': serializer.toJson<String>(userId),
      'body': serializer.toJson<String>(body),
    };
  }

  i5.NoteNode copyWith({
    String? id,
    String? noteId,
    String? userId,
    String? body,
  }) => i5.NoteNode(
    id: id ?? this.id,
    noteId: noteId ?? this.noteId,
    userId: userId ?? this.userId,
    body: body ?? this.body,
  );
  NoteNode copyWithCompanion(i5.NoteNodesCompanion data) {
    return NoteNode(
      id: data.id.present ? data.id.value : this.id,
      noteId: data.noteId.present ? data.noteId.value : this.noteId,
      userId: data.userId.present ? data.userId.value : this.userId,
      body: data.body.present ? data.body.value : this.body,
    );
  }

  @override
  String toString() {
    return (StringBuffer('NoteNode(')
          ..write('id: $id, ')
          ..write('noteId: $noteId, ')
          ..write('userId: $userId, ')
          ..write('body: $body')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(id, noteId, userId, body);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is i5.NoteNode &&
          other.id == this.id &&
          other.noteId == this.noteId &&
          other.userId == this.userId &&
          other.body == this.body);
}

class NoteNodesCompanion extends i0.UpdateCompanion<i5.NoteNode> {
  final i0.Value<String> id;
  final i0.Value<String> noteId;
  final i0.Value<String> userId;
  final i0.Value<String> body;
  final i0.Value<int> rowid;
  const NoteNodesCompanion({
    this.id = const i0.Value.absent(),
    this.noteId = const i0.Value.absent(),
    this.userId = const i0.Value.absent(),
    this.body = const i0.Value.absent(),
    this.rowid = const i0.Value.absent(),
  });
  NoteNodesCompanion.insert({
    required String id,
    required String noteId,
    required String userId,
    required String body,
    this.rowid = const i0.Value.absent(),
  }) : id = i0.Value(id),
       noteId = i0.Value(noteId),
       userId = i0.Value(userId),
       body = i0.Value(body);
  static i0.Insertable<i5.NoteNode> custom({
    i0.Expression<String>? id,
    i0.Expression<String>? noteId,
    i0.Expression<String>? userId,
    i0.Expression<String>? body,
    i0.Expression<int>? rowid,
  }) {
    return i0.RawValuesInsertable({
      if (id != null) 'id': id,
      if (noteId != null) 'note_id': noteId,
      if (userId != null) 'user_id': userId,
      if (body != null) 'body': body,
      if (rowid != null) 'rowid': rowid,
    });
  }

  i5.NoteNodesCompanion copyWith({
    i0.Value<String>? id,
    i0.Value<String>? noteId,
    i0.Value<String>? userId,
    i0.Value<String>? body,
    i0.Value<int>? rowid,
  }) {
    return i5.NoteNodesCompanion(
      id: id ?? this.id,
      noteId: noteId ?? this.noteId,
      userId: userId ?? this.userId,
      body: body ?? this.body,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, i0.Expression> toColumns(bool nullToAbsent) {
    final map = <String, i0.Expression>{};
    if (id.present) {
      map['id'] = i0.Variable<String>(id.value);
    }
    if (noteId.present) {
      map['note_id'] = i0.Variable<String>(noteId.value);
    }
    if (userId.present) {
      map['user_id'] = i0.Variable<String>(userId.value);
    }
    if (body.present) {
      map['body'] = i0.Variable<String>(body.value);
    }
    if (rowid.present) {
      map['rowid'] = i0.Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('NoteNodesCompanion(')
          ..write('id: $id, ')
          ..write('noteId: $noteId, ')
          ..write('userId: $userId, ')
          ..write('body: $body, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

abstract class $UnmixedDatabase extends i0.GeneratedDatabase {
  $UnmixedDatabase(i0.QueryExecutor e) : super(e);
  $UnmixedDatabaseManager get managers => $UnmixedDatabaseManager(this);
  late final i1.$SearchStateTable searchState = i1.$SearchStateTable(this);
  late final i2.$SearchQueueTable searchQueue = i2.$SearchQueueTable(this);
  late final i3.$SearchLookupTable searchLookup = i3.$SearchLookupTable(this);
  late final i4.$SearchIndexTable searchIndex = i4.$SearchIndexTable(this);
  late final i5.$NotesTable notes = i5.$NotesTable(this);
  @override
  Iterable<i0.TableInfo<i0.Table, Object?>> get allTables =>
      allSchemaEntities.whereType<i0.TableInfo<i0.Table, Object?>>();
  @override
  List<i0.DatabaseSchemaEntity> get allSchemaEntities => [
    searchState,
    searchQueue,
    i2.idxSearchQueueSeq,
    searchLookup,
    i3.idxSearchLookupUserKindScope,
    i3.idxSearchLookupKindRowid,
    searchIndex,
    notes,
  ];
  @override
  i0.DriftDatabaseOptions get options =>
      const i0.DriftDatabaseOptions(storeDateTimeAsText: true);
}

class $UnmixedDatabaseManager {
  final $UnmixedDatabase _db;
  $UnmixedDatabaseManager(this._db);
  i1.$$SearchStateTableTableManager get searchState =>
      i1.$$SearchStateTableTableManager(_db, _db.searchState);
  i2.$$SearchQueueTableTableManager get searchQueue =>
      i2.$$SearchQueueTableTableManager(_db, _db.searchQueue);
  i3.$$SearchLookupTableTableManager get searchLookup =>
      i3.$$SearchLookupTableTableManager(_db, _db.searchLookup);
  i4.$$SearchIndexTableTableManager get searchIndex =>
      i4.$$SearchIndexTableTableManager(_db, _db.searchIndex);
  i5.$$NotesTableTableManager get notes =>
      i5.$$NotesTableTableManager(_db, _db.notes);
}
