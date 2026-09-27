// dart format width=80
// ignore_for_file: type=lint
import 'package:drift/drift.dart' as i0;
import 'package:docs_example/database/tables/search_lab.drift.dart' as i1;
import 'package:docs_example/database/tables/search_lab.dart' as i2;

typedef $$ArticlesTableCreateCompanionBuilder = i1.ArticlesCompanion Function({
  required String id,
  required String title,
  i0.Value<String?> summary,
  required DateTime updatedAt,
  i0.Value<int> rowid,
});
typedef $$ArticlesTableUpdateCompanionBuilder = i1.ArticlesCompanion Function({
  i0.Value<String> id,
  i0.Value<String> title,
  i0.Value<String?> summary,
  i0.Value<DateTime> updatedAt,
  i0.Value<int> rowid,
});

class $$ArticlesTableFilterComposer
    extends i0.Composer<i0.GeneratedDatabase, i1.$ArticlesTable> {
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

  i0.ColumnFilters<String> get title => $composableBuilder(
    column: $table.title,
    builder: (column) => i0.ColumnFilters(column),
  );

  i0.ColumnFilters<String> get summary => $composableBuilder(
    column: $table.summary,
    builder: (column) => i0.ColumnFilters(column),
  );

  i0.ColumnFilters<DateTime> get updatedAt => $composableBuilder(
    column: $table.updatedAt,
    builder: (column) => i0.ColumnFilters(column),
  );
}

class $$ArticlesTableOrderingComposer
    extends i0.Composer<i0.GeneratedDatabase, i1.$ArticlesTable> {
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

  i0.ColumnOrderings<String> get title => $composableBuilder(
    column: $table.title,
    builder: (column) => i0.ColumnOrderings(column),
  );

  i0.ColumnOrderings<String> get summary => $composableBuilder(
    column: $table.summary,
    builder: (column) => i0.ColumnOrderings(column),
  );

  i0.ColumnOrderings<DateTime> get updatedAt => $composableBuilder(
    column: $table.updatedAt,
    builder: (column) => i0.ColumnOrderings(column),
  );
}

class $$ArticlesTableAnnotationComposer
    extends i0.Composer<i0.GeneratedDatabase, i1.$ArticlesTable> {
  $$ArticlesTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  i0.GeneratedColumn<String> get id =>
      $composableBuilder(column: $table.id, builder: (column) => column);

  i0.GeneratedColumn<String> get title =>
      $composableBuilder(column: $table.title, builder: (column) => column);

  i0.GeneratedColumn<String> get summary =>
      $composableBuilder(column: $table.summary, builder: (column) => column);

  i0.GeneratedColumn<DateTime> get updatedAt =>
      $composableBuilder(column: $table.updatedAt, builder: (column) => column);
}

class $$ArticlesTableTableManager
    extends
        i0.RootTableManager<
          i0.GeneratedDatabase,
          i1.$ArticlesTable,
          i1.Article,
          i1.$$ArticlesTableFilterComposer,
          i1.$$ArticlesTableOrderingComposer,
          i1.$$ArticlesTableAnnotationComposer,
          $$ArticlesTableCreateCompanionBuilder,
          $$ArticlesTableUpdateCompanionBuilder,
          (
            i1.Article,
            i0.BaseReferences<
              i0.GeneratedDatabase,
              i1.$ArticlesTable,
              i1.Article
            >,
          ),
          i1.Article,
          i0.PrefetchHooks Function()
        > {
  $$ArticlesTableTableManager(i0.GeneratedDatabase db, i1.$ArticlesTable table)
    : super(
        i0.TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              i1.$$ArticlesTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              i1.$$ArticlesTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              i1.$$ArticlesTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                i0.Value<String> id = const i0.Value.absent(),
                i0.Value<String> title = const i0.Value.absent(),
                i0.Value<String?> summary = const i0.Value.absent(),
                i0.Value<DateTime> updatedAt = const i0.Value.absent(),
                i0.Value<int> rowid = const i0.Value.absent(),
              }) => i1.ArticlesCompanion(
                id: id,
                title: title,
                summary: summary,
                updatedAt: updatedAt,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String id,
                required String title,
                i0.Value<String?> summary = const i0.Value.absent(),
                required DateTime updatedAt,
                i0.Value<int> rowid = const i0.Value.absent(),
              }) => i1.ArticlesCompanion.insert(
                id: id,
                title: title,
                summary: summary,
                updatedAt: updatedAt,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable<i1.$ArticlesTable, i1.Article>(table),
                  i0.BaseReferences<
                    i0.GeneratedDatabase,
                    i1.$ArticlesTable,
                    i1.Article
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
      i1.$ArticlesTable,
      i1.Article,
      i1.$$ArticlesTableFilterComposer,
      i1.$$ArticlesTableOrderingComposer,
      i1.$$ArticlesTableAnnotationComposer,
      $$ArticlesTableCreateCompanionBuilder,
      $$ArticlesTableUpdateCompanionBuilder,
      (
        i1.Article,
        i0.BaseReferences<i0.GeneratedDatabase, i1.$ArticlesTable, i1.Article>,
      ),
      i1.Article,
      i0.PrefetchHooks Function()
    >;
typedef $$ArticleSectionsTableCreateCompanionBuilder =
    i1.ArticleSectionsCompanion Function({
      required String id,
      required String articleId,
      required String heading,
      required String body,
      required int ordinal,
      i0.Value<int> rowid,
    });
typedef $$ArticleSectionsTableUpdateCompanionBuilder =
    i1.ArticleSectionsCompanion Function({
      i0.Value<String> id,
      i0.Value<String> articleId,
      i0.Value<String> heading,
      i0.Value<String> body,
      i0.Value<int> ordinal,
      i0.Value<int> rowid,
    });

class $$ArticleSectionsTableFilterComposer
    extends i0.Composer<i0.GeneratedDatabase, i1.$ArticleSectionsTable> {
  $$ArticleSectionsTableFilterComposer({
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

  i0.ColumnFilters<String> get articleId => $composableBuilder(
    column: $table.articleId,
    builder: (column) => i0.ColumnFilters(column),
  );

  i0.ColumnFilters<String> get heading => $composableBuilder(
    column: $table.heading,
    builder: (column) => i0.ColumnFilters(column),
  );

  i0.ColumnFilters<String> get body => $composableBuilder(
    column: $table.body,
    builder: (column) => i0.ColumnFilters(column),
  );

  i0.ColumnFilters<int> get ordinal => $composableBuilder(
    column: $table.ordinal,
    builder: (column) => i0.ColumnFilters(column),
  );
}

class $$ArticleSectionsTableOrderingComposer
    extends i0.Composer<i0.GeneratedDatabase, i1.$ArticleSectionsTable> {
  $$ArticleSectionsTableOrderingComposer({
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

  i0.ColumnOrderings<String> get articleId => $composableBuilder(
    column: $table.articleId,
    builder: (column) => i0.ColumnOrderings(column),
  );

  i0.ColumnOrderings<String> get heading => $composableBuilder(
    column: $table.heading,
    builder: (column) => i0.ColumnOrderings(column),
  );

  i0.ColumnOrderings<String> get body => $composableBuilder(
    column: $table.body,
    builder: (column) => i0.ColumnOrderings(column),
  );

  i0.ColumnOrderings<int> get ordinal => $composableBuilder(
    column: $table.ordinal,
    builder: (column) => i0.ColumnOrderings(column),
  );
}

class $$ArticleSectionsTableAnnotationComposer
    extends i0.Composer<i0.GeneratedDatabase, i1.$ArticleSectionsTable> {
  $$ArticleSectionsTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  i0.GeneratedColumn<String> get id =>
      $composableBuilder(column: $table.id, builder: (column) => column);

  i0.GeneratedColumn<String> get articleId =>
      $composableBuilder(column: $table.articleId, builder: (column) => column);

  i0.GeneratedColumn<String> get heading =>
      $composableBuilder(column: $table.heading, builder: (column) => column);

  i0.GeneratedColumn<String> get body =>
      $composableBuilder(column: $table.body, builder: (column) => column);

  i0.GeneratedColumn<int> get ordinal =>
      $composableBuilder(column: $table.ordinal, builder: (column) => column);
}

class $$ArticleSectionsTableTableManager
    extends
        i0.RootTableManager<
          i0.GeneratedDatabase,
          i1.$ArticleSectionsTable,
          i1.ArticleSection,
          i1.$$ArticleSectionsTableFilterComposer,
          i1.$$ArticleSectionsTableOrderingComposer,
          i1.$$ArticleSectionsTableAnnotationComposer,
          $$ArticleSectionsTableCreateCompanionBuilder,
          $$ArticleSectionsTableUpdateCompanionBuilder,
          (
            i1.ArticleSection,
            i0.BaseReferences<
              i0.GeneratedDatabase,
              i1.$ArticleSectionsTable,
              i1.ArticleSection
            >,
          ),
          i1.ArticleSection,
          i0.PrefetchHooks Function()
        > {
  $$ArticleSectionsTableTableManager(
    i0.GeneratedDatabase db,
    i1.$ArticleSectionsTable table,
  ) : super(
        i0.TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              i1.$$ArticleSectionsTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              i1.$$ArticleSectionsTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () => i1
              .$$ArticleSectionsTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                i0.Value<String> id = const i0.Value.absent(),
                i0.Value<String> articleId = const i0.Value.absent(),
                i0.Value<String> heading = const i0.Value.absent(),
                i0.Value<String> body = const i0.Value.absent(),
                i0.Value<int> ordinal = const i0.Value.absent(),
                i0.Value<int> rowid = const i0.Value.absent(),
              }) => i1.ArticleSectionsCompanion(
                id: id,
                articleId: articleId,
                heading: heading,
                body: body,
                ordinal: ordinal,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String id,
                required String articleId,
                required String heading,
                required String body,
                required int ordinal,
                i0.Value<int> rowid = const i0.Value.absent(),
              }) => i1.ArticleSectionsCompanion.insert(
                id: id,
                articleId: articleId,
                heading: heading,
                body: body,
                ordinal: ordinal,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable<i1.$ArticleSectionsTable, i1.ArticleSection>(
                    table,
                  ),
                  i0.BaseReferences<
                    i0.GeneratedDatabase,
                    i1.$ArticleSectionsTable,
                    i1.ArticleSection
                  >(db, table, e),
                ),
              )
              .toList(),
          prefetchHooksCallback: null,
        ),
      );
}

typedef $$ArticleSectionsTableProcessedTableManager =
    i0.ProcessedTableManager<
      i0.GeneratedDatabase,
      i1.$ArticleSectionsTable,
      i1.ArticleSection,
      i1.$$ArticleSectionsTableFilterComposer,
      i1.$$ArticleSectionsTableOrderingComposer,
      i1.$$ArticleSectionsTableAnnotationComposer,
      $$ArticleSectionsTableCreateCompanionBuilder,
      $$ArticleSectionsTableUpdateCompanionBuilder,
      (
        i1.ArticleSection,
        i0.BaseReferences<
          i0.GeneratedDatabase,
          i1.$ArticleSectionsTable,
          i1.ArticleSection
        >,
      ),
      i1.ArticleSection,
      i0.PrefetchHooks Function()
    >;
typedef $$QuotesTableCreateCompanionBuilder = i1.QuotesCompanion Function({
  required String id,
  required String author,
  required String body,
  required DateTime updatedAt,
  i0.Value<int> rowid,
});
typedef $$QuotesTableUpdateCompanionBuilder = i1.QuotesCompanion Function({
  i0.Value<String> id,
  i0.Value<String> author,
  i0.Value<String> body,
  i0.Value<DateTime> updatedAt,
  i0.Value<int> rowid,
});

class $$QuotesTableFilterComposer
    extends i0.Composer<i0.GeneratedDatabase, i1.$QuotesTable> {
  $$QuotesTableFilterComposer({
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

  i0.ColumnFilters<String> get author => $composableBuilder(
    column: $table.author,
    builder: (column) => i0.ColumnFilters(column),
  );

  i0.ColumnFilters<String> get body => $composableBuilder(
    column: $table.body,
    builder: (column) => i0.ColumnFilters(column),
  );

  i0.ColumnFilters<DateTime> get updatedAt => $composableBuilder(
    column: $table.updatedAt,
    builder: (column) => i0.ColumnFilters(column),
  );
}

class $$QuotesTableOrderingComposer
    extends i0.Composer<i0.GeneratedDatabase, i1.$QuotesTable> {
  $$QuotesTableOrderingComposer({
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

  i0.ColumnOrderings<String> get author => $composableBuilder(
    column: $table.author,
    builder: (column) => i0.ColumnOrderings(column),
  );

  i0.ColumnOrderings<String> get body => $composableBuilder(
    column: $table.body,
    builder: (column) => i0.ColumnOrderings(column),
  );

  i0.ColumnOrderings<DateTime> get updatedAt => $composableBuilder(
    column: $table.updatedAt,
    builder: (column) => i0.ColumnOrderings(column),
  );
}

class $$QuotesTableAnnotationComposer
    extends i0.Composer<i0.GeneratedDatabase, i1.$QuotesTable> {
  $$QuotesTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  i0.GeneratedColumn<String> get id =>
      $composableBuilder(column: $table.id, builder: (column) => column);

  i0.GeneratedColumn<String> get author =>
      $composableBuilder(column: $table.author, builder: (column) => column);

  i0.GeneratedColumn<String> get body =>
      $composableBuilder(column: $table.body, builder: (column) => column);

  i0.GeneratedColumn<DateTime> get updatedAt =>
      $composableBuilder(column: $table.updatedAt, builder: (column) => column);
}

class $$QuotesTableTableManager
    extends
        i0.RootTableManager<
          i0.GeneratedDatabase,
          i1.$QuotesTable,
          i1.Quote,
          i1.$$QuotesTableFilterComposer,
          i1.$$QuotesTableOrderingComposer,
          i1.$$QuotesTableAnnotationComposer,
          $$QuotesTableCreateCompanionBuilder,
          $$QuotesTableUpdateCompanionBuilder,
          (
            i1.Quote,
            i0.BaseReferences<i0.GeneratedDatabase, i1.$QuotesTable, i1.Quote>,
          ),
          i1.Quote,
          i0.PrefetchHooks Function()
        > {
  $$QuotesTableTableManager(i0.GeneratedDatabase db, i1.$QuotesTable table)
    : super(
        i0.TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              i1.$$QuotesTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              i1.$$QuotesTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              i1.$$QuotesTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                i0.Value<String> id = const i0.Value.absent(),
                i0.Value<String> author = const i0.Value.absent(),
                i0.Value<String> body = const i0.Value.absent(),
                i0.Value<DateTime> updatedAt = const i0.Value.absent(),
                i0.Value<int> rowid = const i0.Value.absent(),
              }) => i1.QuotesCompanion(
                id: id,
                author: author,
                body: body,
                updatedAt: updatedAt,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String id,
                required String author,
                required String body,
                required DateTime updatedAt,
                i0.Value<int> rowid = const i0.Value.absent(),
              }) => i1.QuotesCompanion.insert(
                id: id,
                author: author,
                body: body,
                updatedAt: updatedAt,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable<i1.$QuotesTable, i1.Quote>(table),
                  i0.BaseReferences<
                    i0.GeneratedDatabase,
                    i1.$QuotesTable,
                    i1.Quote
                  >(db, table, e),
                ),
              )
              .toList(),
          prefetchHooksCallback: null,
        ),
      );
}

typedef $$QuotesTableProcessedTableManager =
    i0.ProcessedTableManager<
      i0.GeneratedDatabase,
      i1.$QuotesTable,
      i1.Quote,
      i1.$$QuotesTableFilterComposer,
      i1.$$QuotesTableOrderingComposer,
      i1.$$QuotesTableAnnotationComposer,
      $$QuotesTableCreateCompanionBuilder,
      $$QuotesTableUpdateCompanionBuilder,
      (
        i1.Quote,
        i0.BaseReferences<i0.GeneratedDatabase, i1.$QuotesTable, i1.Quote>,
      ),
      i1.Quote,
      i0.PrefetchHooks Function()
    >;
typedef $$MessagesTableCreateCompanionBuilder = i1.MessagesCompanion Function({
  required String id,
  required String sender,
  required String body,
  required String channel,
  required DateTime updatedAt,
  i0.Value<int> rowid,
});
typedef $$MessagesTableUpdateCompanionBuilder = i1.MessagesCompanion Function({
  i0.Value<String> id,
  i0.Value<String> sender,
  i0.Value<String> body,
  i0.Value<String> channel,
  i0.Value<DateTime> updatedAt,
  i0.Value<int> rowid,
});

class $$MessagesTableFilterComposer
    extends i0.Composer<i0.GeneratedDatabase, i1.$MessagesTable> {
  $$MessagesTableFilterComposer({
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

  i0.ColumnFilters<String> get sender => $composableBuilder(
    column: $table.sender,
    builder: (column) => i0.ColumnFilters(column),
  );

  i0.ColumnFilters<String> get body => $composableBuilder(
    column: $table.body,
    builder: (column) => i0.ColumnFilters(column),
  );

  i0.ColumnFilters<String> get channel => $composableBuilder(
    column: $table.channel,
    builder: (column) => i0.ColumnFilters(column),
  );

  i0.ColumnFilters<DateTime> get updatedAt => $composableBuilder(
    column: $table.updatedAt,
    builder: (column) => i0.ColumnFilters(column),
  );
}

class $$MessagesTableOrderingComposer
    extends i0.Composer<i0.GeneratedDatabase, i1.$MessagesTable> {
  $$MessagesTableOrderingComposer({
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

  i0.ColumnOrderings<String> get sender => $composableBuilder(
    column: $table.sender,
    builder: (column) => i0.ColumnOrderings(column),
  );

  i0.ColumnOrderings<String> get body => $composableBuilder(
    column: $table.body,
    builder: (column) => i0.ColumnOrderings(column),
  );

  i0.ColumnOrderings<String> get channel => $composableBuilder(
    column: $table.channel,
    builder: (column) => i0.ColumnOrderings(column),
  );

  i0.ColumnOrderings<DateTime> get updatedAt => $composableBuilder(
    column: $table.updatedAt,
    builder: (column) => i0.ColumnOrderings(column),
  );
}

class $$MessagesTableAnnotationComposer
    extends i0.Composer<i0.GeneratedDatabase, i1.$MessagesTable> {
  $$MessagesTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  i0.GeneratedColumn<String> get id =>
      $composableBuilder(column: $table.id, builder: (column) => column);

  i0.GeneratedColumn<String> get sender =>
      $composableBuilder(column: $table.sender, builder: (column) => column);

  i0.GeneratedColumn<String> get body =>
      $composableBuilder(column: $table.body, builder: (column) => column);

  i0.GeneratedColumn<String> get channel =>
      $composableBuilder(column: $table.channel, builder: (column) => column);

  i0.GeneratedColumn<DateTime> get updatedAt =>
      $composableBuilder(column: $table.updatedAt, builder: (column) => column);
}

class $$MessagesTableTableManager
    extends
        i0.RootTableManager<
          i0.GeneratedDatabase,
          i1.$MessagesTable,
          i1.LabMessage,
          i1.$$MessagesTableFilterComposer,
          i1.$$MessagesTableOrderingComposer,
          i1.$$MessagesTableAnnotationComposer,
          $$MessagesTableCreateCompanionBuilder,
          $$MessagesTableUpdateCompanionBuilder,
          (
            i1.LabMessage,
            i0.BaseReferences<
              i0.GeneratedDatabase,
              i1.$MessagesTable,
              i1.LabMessage
            >,
          ),
          i1.LabMessage,
          i0.PrefetchHooks Function()
        > {
  $$MessagesTableTableManager(i0.GeneratedDatabase db, i1.$MessagesTable table)
    : super(
        i0.TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              i1.$$MessagesTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              i1.$$MessagesTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              i1.$$MessagesTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                i0.Value<String> id = const i0.Value.absent(),
                i0.Value<String> sender = const i0.Value.absent(),
                i0.Value<String> body = const i0.Value.absent(),
                i0.Value<String> channel = const i0.Value.absent(),
                i0.Value<DateTime> updatedAt = const i0.Value.absent(),
                i0.Value<int> rowid = const i0.Value.absent(),
              }) => i1.MessagesCompanion(
                id: id,
                sender: sender,
                body: body,
                channel: channel,
                updatedAt: updatedAt,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String id,
                required String sender,
                required String body,
                required String channel,
                required DateTime updatedAt,
                i0.Value<int> rowid = const i0.Value.absent(),
              }) => i1.MessagesCompanion.insert(
                id: id,
                sender: sender,
                body: body,
                channel: channel,
                updatedAt: updatedAt,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable<i1.$MessagesTable, i1.LabMessage>(table),
                  i0.BaseReferences<
                    i0.GeneratedDatabase,
                    i1.$MessagesTable,
                    i1.LabMessage
                  >(db, table, e),
                ),
              )
              .toList(),
          prefetchHooksCallback: null,
        ),
      );
}

typedef $$MessagesTableProcessedTableManager =
    i0.ProcessedTableManager<
      i0.GeneratedDatabase,
      i1.$MessagesTable,
      i1.LabMessage,
      i1.$$MessagesTableFilterComposer,
      i1.$$MessagesTableOrderingComposer,
      i1.$$MessagesTableAnnotationComposer,
      $$MessagesTableCreateCompanionBuilder,
      $$MessagesTableUpdateCompanionBuilder,
      (
        i1.LabMessage,
        i0.BaseReferences<
          i0.GeneratedDatabase,
          i1.$MessagesTable,
          i1.LabMessage
        >,
      ),
      i1.LabMessage,
      i0.PrefetchHooks Function()
    >;
i0.Index get idxArticlesUpdatedAt => i0.Index(
  'idx_articles_updated_at',
  'CREATE INDEX IF NOT EXISTS idx_articles_updated_at ON articles (updated_at)',
);

class $ArticlesTable extends i2.Articles
    with i0.TableInfo<$ArticlesTable, i1.Article> {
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
  static const i0.VerificationMeta _titleMeta = const i0.VerificationMeta(
    'title',
  );
  @override
  late final i0.GeneratedColumn<String> title = i0.GeneratedColumn<String>(
    'title',
    aliasedName,
    false,
    type: i0.DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const i0.VerificationMeta _summaryMeta = const i0.VerificationMeta(
    'summary',
  );
  @override
  late final i0.GeneratedColumn<String> summary = i0.GeneratedColumn<String>(
    'summary',
    aliasedName,
    true,
    type: i0.DriftSqlType.string,
    requiredDuringInsert: false,
  );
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
  @override
  List<i0.GeneratedColumn> get $columns => [id, title, summary, updatedAt];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'articles';
  @override
  i0.VerificationContext validateIntegrity(
    i0.Insertable<i1.Article> instance, {
    bool isInserting = false,
  }) {
    final context = i0.VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('id')) {
      context.handle(_idMeta, id.isAcceptableOrUnknown(data['id']!, _idMeta));
    } else if (isInserting) {
      context.missing(_idMeta);
    }
    if (data.containsKey('title')) {
      context.handle(
        _titleMeta,
        title.isAcceptableOrUnknown(data['title']!, _titleMeta),
      );
    } else if (isInserting) {
      context.missing(_titleMeta);
    }
    if (data.containsKey('summary')) {
      context.handle(
        _summaryMeta,
        summary.isAcceptableOrUnknown(data['summary']!, _summaryMeta),
      );
    }
    if (data.containsKey('updated_at')) {
      context.handle(
        _updatedAtMeta,
        updatedAt.isAcceptableOrUnknown(data['updated_at']!, _updatedAtMeta),
      );
    } else if (isInserting) {
      context.missing(_updatedAtMeta);
    }
    return context;
  }

  @override
  Set<i0.GeneratedColumn> get $primaryKey => {id};
  @override
  i1.Article map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return i1.Article(
      id: attachedDatabase.typeMapping.read(
        i0.DriftSqlType.string,
        data['${effectivePrefix}id'],
      )!,
      title: attachedDatabase.typeMapping.read(
        i0.DriftSqlType.string,
        data['${effectivePrefix}title'],
      )!,
      summary: attachedDatabase.typeMapping.read(
        i0.DriftSqlType.string,
        data['${effectivePrefix}summary'],
      ),
      updatedAt: attachedDatabase.typeMapping.read(
        i0.DriftSqlType.dateTime,
        data['${effectivePrefix}updated_at'],
      )!,
    );
  }

  @override
  $ArticlesTable createAlias(String alias) {
    return $ArticlesTable(attachedDatabase, alias);
  }
}

class Article extends i0.DataClass implements i0.Insertable<i1.Article> {
  final String id;
  final String title;
  final String? summary;
  final DateTime updatedAt;
  const Article({
    required this.id,
    required this.title,
    this.summary,
    required this.updatedAt,
  });
  @override
  Map<String, i0.Expression> toColumns(bool nullToAbsent) {
    final map = <String, i0.Expression>{};
    map['id'] = i0.Variable<String>(id);
    map['title'] = i0.Variable<String>(title);
    if (!nullToAbsent || summary != null) {
      map['summary'] = i0.Variable<String>(summary);
    }
    map['updated_at'] = i0.Variable<DateTime>(updatedAt);
    return map;
  }

  i1.ArticlesCompanion toCompanion(bool nullToAbsent) {
    return i1.ArticlesCompanion(
      id: i0.Value(id),
      title: i0.Value(title),
      summary: summary == null && nullToAbsent
          ? const i0.Value.absent()
          : i0.Value(summary),
      updatedAt: i0.Value(updatedAt),
    );
  }

  factory Article.fromJson(
    Map<String, dynamic> json, {
    i0.ValueSerializer? serializer,
  }) {
    serializer ??= i0.driftRuntimeOptions.defaultSerializer;
    return Article(
      id: serializer.fromJson<String>(json['id']),
      title: serializer.fromJson<String>(json['title']),
      summary: serializer.fromJson<String?>(json['summary']),
      updatedAt: serializer.fromJson<DateTime>(json['updatedAt']),
    );
  }
  @override
  Map<String, dynamic> toJson({i0.ValueSerializer? serializer}) {
    serializer ??= i0.driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'id': serializer.toJson<String>(id),
      'title': serializer.toJson<String>(title),
      'summary': serializer.toJson<String?>(summary),
      'updatedAt': serializer.toJson<DateTime>(updatedAt),
    };
  }

  i1.Article copyWith({
    String? id,
    String? title,
    i0.Value<String?> summary = const i0.Value.absent(),
    DateTime? updatedAt,
  }) => i1.Article(
    id: id ?? this.id,
    title: title ?? this.title,
    summary: summary.present ? summary.value : this.summary,
    updatedAt: updatedAt ?? this.updatedAt,
  );
  Article copyWithCompanion(i1.ArticlesCompanion data) {
    return Article(
      id: data.id.present ? data.id.value : this.id,
      title: data.title.present ? data.title.value : this.title,
      summary: data.summary.present ? data.summary.value : this.summary,
      updatedAt: data.updatedAt.present ? data.updatedAt.value : this.updatedAt,
    );
  }

  @override
  String toString() {
    return (StringBuffer('Article(')
          ..write('id: $id, ')
          ..write('title: $title, ')
          ..write('summary: $summary, ')
          ..write('updatedAt: $updatedAt')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(id, title, summary, updatedAt);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is i1.Article &&
          other.id == this.id &&
          other.title == this.title &&
          other.summary == this.summary &&
          other.updatedAt == this.updatedAt);
}

class ArticlesCompanion extends i0.UpdateCompanion<i1.Article> {
  final i0.Value<String> id;
  final i0.Value<String> title;
  final i0.Value<String?> summary;
  final i0.Value<DateTime> updatedAt;
  final i0.Value<int> rowid;
  const ArticlesCompanion({
    this.id = const i0.Value.absent(),
    this.title = const i0.Value.absent(),
    this.summary = const i0.Value.absent(),
    this.updatedAt = const i0.Value.absent(),
    this.rowid = const i0.Value.absent(),
  });
  ArticlesCompanion.insert({
    required String id,
    required String title,
    this.summary = const i0.Value.absent(),
    required DateTime updatedAt,
    this.rowid = const i0.Value.absent(),
  }) : id = i0.Value(id),
       title = i0.Value(title),
       updatedAt = i0.Value(updatedAt);
  static i0.Insertable<i1.Article> custom({
    i0.Expression<String>? id,
    i0.Expression<String>? title,
    i0.Expression<String>? summary,
    i0.Expression<DateTime>? updatedAt,
    i0.Expression<int>? rowid,
  }) {
    return i0.RawValuesInsertable({
      if (id != null) 'id': id,
      if (title != null) 'title': title,
      if (summary != null) 'summary': summary,
      if (updatedAt != null) 'updated_at': updatedAt,
      if (rowid != null) 'rowid': rowid,
    });
  }

  i1.ArticlesCompanion copyWith({
    i0.Value<String>? id,
    i0.Value<String>? title,
    i0.Value<String?>? summary,
    i0.Value<DateTime>? updatedAt,
    i0.Value<int>? rowid,
  }) {
    return i1.ArticlesCompanion(
      id: id ?? this.id,
      title: title ?? this.title,
      summary: summary ?? this.summary,
      updatedAt: updatedAt ?? this.updatedAt,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, i0.Expression> toColumns(bool nullToAbsent) {
    final map = <String, i0.Expression>{};
    if (id.present) {
      map['id'] = i0.Variable<String>(id.value);
    }
    if (title.present) {
      map['title'] = i0.Variable<String>(title.value);
    }
    if (summary.present) {
      map['summary'] = i0.Variable<String>(summary.value);
    }
    if (updatedAt.present) {
      map['updated_at'] = i0.Variable<DateTime>(updatedAt.value);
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
          ..write('title: $title, ')
          ..write('summary: $summary, ')
          ..write('updatedAt: $updatedAt, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

i0.Index get idxArticleSectionsArticle => i0.Index(
  'idx_article_sections_article',
  'CREATE INDEX IF NOT EXISTS idx_article_sections_article ON article_sections (article_id)',
);

class $ArticleSectionsTable extends i2.ArticleSections
    with i0.TableInfo<$ArticleSectionsTable, i1.ArticleSection> {
  @override
  final i0.GeneratedDatabase attachedDatabase;
  final String? _alias;
  $ArticleSectionsTable(this.attachedDatabase, [this._alias]);
  static const i0.VerificationMeta _idMeta = const i0.VerificationMeta('id');
  @override
  late final i0.GeneratedColumn<String> id = i0.GeneratedColumn<String>(
    'id',
    aliasedName,
    false,
    type: i0.DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const i0.VerificationMeta _articleIdMeta = const i0.VerificationMeta(
    'articleId',
  );
  @override
  late final i0.GeneratedColumn<String> articleId = i0.GeneratedColumn<String>(
    'article_id',
    aliasedName,
    false,
    type: i0.DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const i0.VerificationMeta _headingMeta = const i0.VerificationMeta(
    'heading',
  );
  @override
  late final i0.GeneratedColumn<String> heading = i0.GeneratedColumn<String>(
    'heading',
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
  static const i0.VerificationMeta _ordinalMeta = const i0.VerificationMeta(
    'ordinal',
  );
  @override
  late final i0.GeneratedColumn<int> ordinal = i0.GeneratedColumn<int>(
    'ordinal',
    aliasedName,
    false,
    type: i0.DriftSqlType.int,
    requiredDuringInsert: true,
  );
  @override
  List<i0.GeneratedColumn> get $columns => [
    id,
    articleId,
    heading,
    body,
    ordinal,
  ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'article_sections';
  @override
  i0.VerificationContext validateIntegrity(
    i0.Insertable<i1.ArticleSection> instance, {
    bool isInserting = false,
  }) {
    final context = i0.VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('id')) {
      context.handle(_idMeta, id.isAcceptableOrUnknown(data['id']!, _idMeta));
    } else if (isInserting) {
      context.missing(_idMeta);
    }
    if (data.containsKey('article_id')) {
      context.handle(
        _articleIdMeta,
        articleId.isAcceptableOrUnknown(data['article_id']!, _articleIdMeta),
      );
    } else if (isInserting) {
      context.missing(_articleIdMeta);
    }
    if (data.containsKey('heading')) {
      context.handle(
        _headingMeta,
        heading.isAcceptableOrUnknown(data['heading']!, _headingMeta),
      );
    } else if (isInserting) {
      context.missing(_headingMeta);
    }
    if (data.containsKey('body')) {
      context.handle(
        _bodyMeta,
        body.isAcceptableOrUnknown(data['body']!, _bodyMeta),
      );
    } else if (isInserting) {
      context.missing(_bodyMeta);
    }
    if (data.containsKey('ordinal')) {
      context.handle(
        _ordinalMeta,
        ordinal.isAcceptableOrUnknown(data['ordinal']!, _ordinalMeta),
      );
    } else if (isInserting) {
      context.missing(_ordinalMeta);
    }
    return context;
  }

  @override
  Set<i0.GeneratedColumn> get $primaryKey => {id};
  @override
  i1.ArticleSection map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return i1.ArticleSection(
      id: attachedDatabase.typeMapping.read(
        i0.DriftSqlType.string,
        data['${effectivePrefix}id'],
      )!,
      articleId: attachedDatabase.typeMapping.read(
        i0.DriftSqlType.string,
        data['${effectivePrefix}article_id'],
      )!,
      heading: attachedDatabase.typeMapping.read(
        i0.DriftSqlType.string,
        data['${effectivePrefix}heading'],
      )!,
      body: attachedDatabase.typeMapping.read(
        i0.DriftSqlType.string,
        data['${effectivePrefix}body'],
      )!,
      ordinal: attachedDatabase.typeMapping.read(
        i0.DriftSqlType.int,
        data['${effectivePrefix}ordinal'],
      )!,
    );
  }

  @override
  $ArticleSectionsTable createAlias(String alias) {
    return $ArticleSectionsTable(attachedDatabase, alias);
  }
}

class ArticleSection extends i0.DataClass
    implements i0.Insertable<i1.ArticleSection> {
  final String id;

  /// The article this section belongs to. `SearchDependency(parentId:)`
  /// names this column, so writing a section queues its article for
  /// indexing again.
  final String articleId;
  final String heading;
  final String body;

  /// The position inside the article, so the assembled text keeps its order.
  final int ordinal;
  const ArticleSection({
    required this.id,
    required this.articleId,
    required this.heading,
    required this.body,
    required this.ordinal,
  });
  @override
  Map<String, i0.Expression> toColumns(bool nullToAbsent) {
    final map = <String, i0.Expression>{};
    map['id'] = i0.Variable<String>(id);
    map['article_id'] = i0.Variable<String>(articleId);
    map['heading'] = i0.Variable<String>(heading);
    map['body'] = i0.Variable<String>(body);
    map['ordinal'] = i0.Variable<int>(ordinal);
    return map;
  }

  i1.ArticleSectionsCompanion toCompanion(bool nullToAbsent) {
    return i1.ArticleSectionsCompanion(
      id: i0.Value(id),
      articleId: i0.Value(articleId),
      heading: i0.Value(heading),
      body: i0.Value(body),
      ordinal: i0.Value(ordinal),
    );
  }

  factory ArticleSection.fromJson(
    Map<String, dynamic> json, {
    i0.ValueSerializer? serializer,
  }) {
    serializer ??= i0.driftRuntimeOptions.defaultSerializer;
    return ArticleSection(
      id: serializer.fromJson<String>(json['id']),
      articleId: serializer.fromJson<String>(json['articleId']),
      heading: serializer.fromJson<String>(json['heading']),
      body: serializer.fromJson<String>(json['body']),
      ordinal: serializer.fromJson<int>(json['ordinal']),
    );
  }
  @override
  Map<String, dynamic> toJson({i0.ValueSerializer? serializer}) {
    serializer ??= i0.driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'id': serializer.toJson<String>(id),
      'articleId': serializer.toJson<String>(articleId),
      'heading': serializer.toJson<String>(heading),
      'body': serializer.toJson<String>(body),
      'ordinal': serializer.toJson<int>(ordinal),
    };
  }

  i1.ArticleSection copyWith({
    String? id,
    String? articleId,
    String? heading,
    String? body,
    int? ordinal,
  }) => i1.ArticleSection(
    id: id ?? this.id,
    articleId: articleId ?? this.articleId,
    heading: heading ?? this.heading,
    body: body ?? this.body,
    ordinal: ordinal ?? this.ordinal,
  );
  ArticleSection copyWithCompanion(i1.ArticleSectionsCompanion data) {
    return ArticleSection(
      id: data.id.present ? data.id.value : this.id,
      articleId: data.articleId.present ? data.articleId.value : this.articleId,
      heading: data.heading.present ? data.heading.value : this.heading,
      body: data.body.present ? data.body.value : this.body,
      ordinal: data.ordinal.present ? data.ordinal.value : this.ordinal,
    );
  }

  @override
  String toString() {
    return (StringBuffer('ArticleSection(')
          ..write('id: $id, ')
          ..write('articleId: $articleId, ')
          ..write('heading: $heading, ')
          ..write('body: $body, ')
          ..write('ordinal: $ordinal')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(id, articleId, heading, body, ordinal);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is i1.ArticleSection &&
          other.id == this.id &&
          other.articleId == this.articleId &&
          other.heading == this.heading &&
          other.body == this.body &&
          other.ordinal == this.ordinal);
}

class ArticleSectionsCompanion extends i0.UpdateCompanion<i1.ArticleSection> {
  final i0.Value<String> id;
  final i0.Value<String> articleId;
  final i0.Value<String> heading;
  final i0.Value<String> body;
  final i0.Value<int> ordinal;
  final i0.Value<int> rowid;
  const ArticleSectionsCompanion({
    this.id = const i0.Value.absent(),
    this.articleId = const i0.Value.absent(),
    this.heading = const i0.Value.absent(),
    this.body = const i0.Value.absent(),
    this.ordinal = const i0.Value.absent(),
    this.rowid = const i0.Value.absent(),
  });
  ArticleSectionsCompanion.insert({
    required String id,
    required String articleId,
    required String heading,
    required String body,
    required int ordinal,
    this.rowid = const i0.Value.absent(),
  }) : id = i0.Value(id),
       articleId = i0.Value(articleId),
       heading = i0.Value(heading),
       body = i0.Value(body),
       ordinal = i0.Value(ordinal);
  static i0.Insertable<i1.ArticleSection> custom({
    i0.Expression<String>? id,
    i0.Expression<String>? articleId,
    i0.Expression<String>? heading,
    i0.Expression<String>? body,
    i0.Expression<int>? ordinal,
    i0.Expression<int>? rowid,
  }) {
    return i0.RawValuesInsertable({
      if (id != null) 'id': id,
      if (articleId != null) 'article_id': articleId,
      if (heading != null) 'heading': heading,
      if (body != null) 'body': body,
      if (ordinal != null) 'ordinal': ordinal,
      if (rowid != null) 'rowid': rowid,
    });
  }

  i1.ArticleSectionsCompanion copyWith({
    i0.Value<String>? id,
    i0.Value<String>? articleId,
    i0.Value<String>? heading,
    i0.Value<String>? body,
    i0.Value<int>? ordinal,
    i0.Value<int>? rowid,
  }) {
    return i1.ArticleSectionsCompanion(
      id: id ?? this.id,
      articleId: articleId ?? this.articleId,
      heading: heading ?? this.heading,
      body: body ?? this.body,
      ordinal: ordinal ?? this.ordinal,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, i0.Expression> toColumns(bool nullToAbsent) {
    final map = <String, i0.Expression>{};
    if (id.present) {
      map['id'] = i0.Variable<String>(id.value);
    }
    if (articleId.present) {
      map['article_id'] = i0.Variable<String>(articleId.value);
    }
    if (heading.present) {
      map['heading'] = i0.Variable<String>(heading.value);
    }
    if (body.present) {
      map['body'] = i0.Variable<String>(body.value);
    }
    if (ordinal.present) {
      map['ordinal'] = i0.Variable<int>(ordinal.value);
    }
    if (rowid.present) {
      map['rowid'] = i0.Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('ArticleSectionsCompanion(')
          ..write('id: $id, ')
          ..write('articleId: $articleId, ')
          ..write('heading: $heading, ')
          ..write('body: $body, ')
          ..write('ordinal: $ordinal, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $QuotesTable extends i2.Quotes with i0.TableInfo<$QuotesTable, i1.Quote> {
  @override
  final i0.GeneratedDatabase attachedDatabase;
  final String? _alias;
  $QuotesTable(this.attachedDatabase, [this._alias]);
  static const i0.VerificationMeta _idMeta = const i0.VerificationMeta('id');
  @override
  late final i0.GeneratedColumn<String> id = i0.GeneratedColumn<String>(
    'id',
    aliasedName,
    false,
    type: i0.DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const i0.VerificationMeta _authorMeta = const i0.VerificationMeta(
    'author',
  );
  @override
  late final i0.GeneratedColumn<String> author = i0.GeneratedColumn<String>(
    'author',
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
  @override
  List<i0.GeneratedColumn> get $columns => [id, author, body, updatedAt];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'quotes';
  @override
  i0.VerificationContext validateIntegrity(
    i0.Insertable<i1.Quote> instance, {
    bool isInserting = false,
  }) {
    final context = i0.VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('id')) {
      context.handle(_idMeta, id.isAcceptableOrUnknown(data['id']!, _idMeta));
    } else if (isInserting) {
      context.missing(_idMeta);
    }
    if (data.containsKey('author')) {
      context.handle(
        _authorMeta,
        author.isAcceptableOrUnknown(data['author']!, _authorMeta),
      );
    } else if (isInserting) {
      context.missing(_authorMeta);
    }
    if (data.containsKey('body')) {
      context.handle(
        _bodyMeta,
        body.isAcceptableOrUnknown(data['body']!, _bodyMeta),
      );
    } else if (isInserting) {
      context.missing(_bodyMeta);
    }
    if (data.containsKey('updated_at')) {
      context.handle(
        _updatedAtMeta,
        updatedAt.isAcceptableOrUnknown(data['updated_at']!, _updatedAtMeta),
      );
    } else if (isInserting) {
      context.missing(_updatedAtMeta);
    }
    return context;
  }

  @override
  Set<i0.GeneratedColumn> get $primaryKey => {id};
  @override
  i1.Quote map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return i1.Quote(
      id: attachedDatabase.typeMapping.read(
        i0.DriftSqlType.string,
        data['${effectivePrefix}id'],
      )!,
      author: attachedDatabase.typeMapping.read(
        i0.DriftSqlType.string,
        data['${effectivePrefix}author'],
      )!,
      body: attachedDatabase.typeMapping.read(
        i0.DriftSqlType.string,
        data['${effectivePrefix}body'],
      )!,
      updatedAt: attachedDatabase.typeMapping.read(
        i0.DriftSqlType.dateTime,
        data['${effectivePrefix}updated_at'],
      )!,
    );
  }

  @override
  $QuotesTable createAlias(String alias) {
    return $QuotesTable(attachedDatabase, alias);
  }
}

class Quote extends i0.DataClass implements i0.Insertable<i1.Quote> {
  final String id;
  final String author;
  final String body;
  final DateTime updatedAt;
  const Quote({
    required this.id,
    required this.author,
    required this.body,
    required this.updatedAt,
  });
  @override
  Map<String, i0.Expression> toColumns(bool nullToAbsent) {
    final map = <String, i0.Expression>{};
    map['id'] = i0.Variable<String>(id);
    map['author'] = i0.Variable<String>(author);
    map['body'] = i0.Variable<String>(body);
    map['updated_at'] = i0.Variable<DateTime>(updatedAt);
    return map;
  }

  i1.QuotesCompanion toCompanion(bool nullToAbsent) {
    return i1.QuotesCompanion(
      id: i0.Value(id),
      author: i0.Value(author),
      body: i0.Value(body),
      updatedAt: i0.Value(updatedAt),
    );
  }

  factory Quote.fromJson(
    Map<String, dynamic> json, {
    i0.ValueSerializer? serializer,
  }) {
    serializer ??= i0.driftRuntimeOptions.defaultSerializer;
    return Quote(
      id: serializer.fromJson<String>(json['id']),
      author: serializer.fromJson<String>(json['author']),
      body: serializer.fromJson<String>(json['body']),
      updatedAt: serializer.fromJson<DateTime>(json['updatedAt']),
    );
  }
  @override
  Map<String, dynamic> toJson({i0.ValueSerializer? serializer}) {
    serializer ??= i0.driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'id': serializer.toJson<String>(id),
      'author': serializer.toJson<String>(author),
      'body': serializer.toJson<String>(body),
      'updatedAt': serializer.toJson<DateTime>(updatedAt),
    };
  }

  i1.Quote copyWith({
    String? id,
    String? author,
    String? body,
    DateTime? updatedAt,
  }) => i1.Quote(
    id: id ?? this.id,
    author: author ?? this.author,
    body: body ?? this.body,
    updatedAt: updatedAt ?? this.updatedAt,
  );
  Quote copyWithCompanion(i1.QuotesCompanion data) {
    return Quote(
      id: data.id.present ? data.id.value : this.id,
      author: data.author.present ? data.author.value : this.author,
      body: data.body.present ? data.body.value : this.body,
      updatedAt: data.updatedAt.present ? data.updatedAt.value : this.updatedAt,
    );
  }

  @override
  String toString() {
    return (StringBuffer('Quote(')
          ..write('id: $id, ')
          ..write('author: $author, ')
          ..write('body: $body, ')
          ..write('updatedAt: $updatedAt')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(id, author, body, updatedAt);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is i1.Quote &&
          other.id == this.id &&
          other.author == this.author &&
          other.body == this.body &&
          other.updatedAt == this.updatedAt);
}

class QuotesCompanion extends i0.UpdateCompanion<i1.Quote> {
  final i0.Value<String> id;
  final i0.Value<String> author;
  final i0.Value<String> body;
  final i0.Value<DateTime> updatedAt;
  final i0.Value<int> rowid;
  const QuotesCompanion({
    this.id = const i0.Value.absent(),
    this.author = const i0.Value.absent(),
    this.body = const i0.Value.absent(),
    this.updatedAt = const i0.Value.absent(),
    this.rowid = const i0.Value.absent(),
  });
  QuotesCompanion.insert({
    required String id,
    required String author,
    required String body,
    required DateTime updatedAt,
    this.rowid = const i0.Value.absent(),
  }) : id = i0.Value(id),
       author = i0.Value(author),
       body = i0.Value(body),
       updatedAt = i0.Value(updatedAt);
  static i0.Insertable<i1.Quote> custom({
    i0.Expression<String>? id,
    i0.Expression<String>? author,
    i0.Expression<String>? body,
    i0.Expression<DateTime>? updatedAt,
    i0.Expression<int>? rowid,
  }) {
    return i0.RawValuesInsertable({
      if (id != null) 'id': id,
      if (author != null) 'author': author,
      if (body != null) 'body': body,
      if (updatedAt != null) 'updated_at': updatedAt,
      if (rowid != null) 'rowid': rowid,
    });
  }

  i1.QuotesCompanion copyWith({
    i0.Value<String>? id,
    i0.Value<String>? author,
    i0.Value<String>? body,
    i0.Value<DateTime>? updatedAt,
    i0.Value<int>? rowid,
  }) {
    return i1.QuotesCompanion(
      id: id ?? this.id,
      author: author ?? this.author,
      body: body ?? this.body,
      updatedAt: updatedAt ?? this.updatedAt,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, i0.Expression> toColumns(bool nullToAbsent) {
    final map = <String, i0.Expression>{};
    if (id.present) {
      map['id'] = i0.Variable<String>(id.value);
    }
    if (author.present) {
      map['author'] = i0.Variable<String>(author.value);
    }
    if (body.present) {
      map['body'] = i0.Variable<String>(body.value);
    }
    if (updatedAt.present) {
      map['updated_at'] = i0.Variable<DateTime>(updatedAt.value);
    }
    if (rowid.present) {
      map['rowid'] = i0.Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('QuotesCompanion(')
          ..write('id: $id, ')
          ..write('author: $author, ')
          ..write('body: $body, ')
          ..write('updatedAt: $updatedAt, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

i0.Index get idxMessagesChannel => i0.Index(
  'idx_messages_channel',
  'CREATE INDEX IF NOT EXISTS idx_messages_channel ON messages (channel)',
);

class $MessagesTable extends i2.Messages
    with i0.TableInfo<$MessagesTable, i1.LabMessage> {
  @override
  final i0.GeneratedDatabase attachedDatabase;
  final String? _alias;
  $MessagesTable(this.attachedDatabase, [this._alias]);
  static const i0.VerificationMeta _idMeta = const i0.VerificationMeta('id');
  @override
  late final i0.GeneratedColumn<String> id = i0.GeneratedColumn<String>(
    'id',
    aliasedName,
    false,
    type: i0.DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const i0.VerificationMeta _senderMeta = const i0.VerificationMeta(
    'sender',
  );
  @override
  late final i0.GeneratedColumn<String> sender = i0.GeneratedColumn<String>(
    'sender',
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
  static const i0.VerificationMeta _channelMeta = const i0.VerificationMeta(
    'channel',
  );
  @override
  late final i0.GeneratedColumn<String> channel = i0.GeneratedColumn<String>(
    'channel',
    aliasedName,
    false,
    type: i0.DriftSqlType.string,
    requiredDuringInsert: true,
  );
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
  @override
  List<i0.GeneratedColumn> get $columns => [
    id,
    sender,
    body,
    channel,
    updatedAt,
  ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'messages';
  @override
  i0.VerificationContext validateIntegrity(
    i0.Insertable<i1.LabMessage> instance, {
    bool isInserting = false,
  }) {
    final context = i0.VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('id')) {
      context.handle(_idMeta, id.isAcceptableOrUnknown(data['id']!, _idMeta));
    } else if (isInserting) {
      context.missing(_idMeta);
    }
    if (data.containsKey('sender')) {
      context.handle(
        _senderMeta,
        sender.isAcceptableOrUnknown(data['sender']!, _senderMeta),
      );
    } else if (isInserting) {
      context.missing(_senderMeta);
    }
    if (data.containsKey('body')) {
      context.handle(
        _bodyMeta,
        body.isAcceptableOrUnknown(data['body']!, _bodyMeta),
      );
    } else if (isInserting) {
      context.missing(_bodyMeta);
    }
    if (data.containsKey('channel')) {
      context.handle(
        _channelMeta,
        channel.isAcceptableOrUnknown(data['channel']!, _channelMeta),
      );
    } else if (isInserting) {
      context.missing(_channelMeta);
    }
    if (data.containsKey('updated_at')) {
      context.handle(
        _updatedAtMeta,
        updatedAt.isAcceptableOrUnknown(data['updated_at']!, _updatedAtMeta),
      );
    } else if (isInserting) {
      context.missing(_updatedAtMeta);
    }
    return context;
  }

  @override
  Set<i0.GeneratedColumn> get $primaryKey => {id};
  @override
  i1.LabMessage map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return i1.LabMessage(
      id: attachedDatabase.typeMapping.read(
        i0.DriftSqlType.string,
        data['${effectivePrefix}id'],
      )!,
      sender: attachedDatabase.typeMapping.read(
        i0.DriftSqlType.string,
        data['${effectivePrefix}sender'],
      )!,
      body: attachedDatabase.typeMapping.read(
        i0.DriftSqlType.string,
        data['${effectivePrefix}body'],
      )!,
      channel: attachedDatabase.typeMapping.read(
        i0.DriftSqlType.string,
        data['${effectivePrefix}channel'],
      )!,
      updatedAt: attachedDatabase.typeMapping.read(
        i0.DriftSqlType.dateTime,
        data['${effectivePrefix}updated_at'],
      )!,
    );
  }

  @override
  $MessagesTable createAlias(String alias) {
    return $MessagesTable(attachedDatabase, alias);
  }
}

class LabMessage extends i0.DataClass implements i0.Insertable<i1.LabMessage> {
  final String id;
  final String sender;
  final String body;

  /// Where the message was written. Declared as `SearchText.scope`: the
  /// engine stores it next to the document instead of indexing it as text,
  /// so "only in #random" narrows a search without matching the word
  /// "random" in somebody's message.
  final String channel;
  final DateTime updatedAt;
  const LabMessage({
    required this.id,
    required this.sender,
    required this.body,
    required this.channel,
    required this.updatedAt,
  });
  @override
  Map<String, i0.Expression> toColumns(bool nullToAbsent) {
    final map = <String, i0.Expression>{};
    map['id'] = i0.Variable<String>(id);
    map['sender'] = i0.Variable<String>(sender);
    map['body'] = i0.Variable<String>(body);
    map['channel'] = i0.Variable<String>(channel);
    map['updated_at'] = i0.Variable<DateTime>(updatedAt);
    return map;
  }

  i1.MessagesCompanion toCompanion(bool nullToAbsent) {
    return i1.MessagesCompanion(
      id: i0.Value(id),
      sender: i0.Value(sender),
      body: i0.Value(body),
      channel: i0.Value(channel),
      updatedAt: i0.Value(updatedAt),
    );
  }

  factory LabMessage.fromJson(
    Map<String, dynamic> json, {
    i0.ValueSerializer? serializer,
  }) {
    serializer ??= i0.driftRuntimeOptions.defaultSerializer;
    return LabMessage(
      id: serializer.fromJson<String>(json['id']),
      sender: serializer.fromJson<String>(json['sender']),
      body: serializer.fromJson<String>(json['body']),
      channel: serializer.fromJson<String>(json['channel']),
      updatedAt: serializer.fromJson<DateTime>(json['updatedAt']),
    );
  }
  @override
  Map<String, dynamic> toJson({i0.ValueSerializer? serializer}) {
    serializer ??= i0.driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'id': serializer.toJson<String>(id),
      'sender': serializer.toJson<String>(sender),
      'body': serializer.toJson<String>(body),
      'channel': serializer.toJson<String>(channel),
      'updatedAt': serializer.toJson<DateTime>(updatedAt),
    };
  }

  i1.LabMessage copyWith({
    String? id,
    String? sender,
    String? body,
    String? channel,
    DateTime? updatedAt,
  }) => i1.LabMessage(
    id: id ?? this.id,
    sender: sender ?? this.sender,
    body: body ?? this.body,
    channel: channel ?? this.channel,
    updatedAt: updatedAt ?? this.updatedAt,
  );
  LabMessage copyWithCompanion(i1.MessagesCompanion data) {
    return LabMessage(
      id: data.id.present ? data.id.value : this.id,
      sender: data.sender.present ? data.sender.value : this.sender,
      body: data.body.present ? data.body.value : this.body,
      channel: data.channel.present ? data.channel.value : this.channel,
      updatedAt: data.updatedAt.present ? data.updatedAt.value : this.updatedAt,
    );
  }

  @override
  String toString() {
    return (StringBuffer('LabMessage(')
          ..write('id: $id, ')
          ..write('sender: $sender, ')
          ..write('body: $body, ')
          ..write('channel: $channel, ')
          ..write('updatedAt: $updatedAt')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(id, sender, body, channel, updatedAt);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is i1.LabMessage &&
          other.id == this.id &&
          other.sender == this.sender &&
          other.body == this.body &&
          other.channel == this.channel &&
          other.updatedAt == this.updatedAt);
}

class MessagesCompanion extends i0.UpdateCompanion<i1.LabMessage> {
  final i0.Value<String> id;
  final i0.Value<String> sender;
  final i0.Value<String> body;
  final i0.Value<String> channel;
  final i0.Value<DateTime> updatedAt;
  final i0.Value<int> rowid;
  const MessagesCompanion({
    this.id = const i0.Value.absent(),
    this.sender = const i0.Value.absent(),
    this.body = const i0.Value.absent(),
    this.channel = const i0.Value.absent(),
    this.updatedAt = const i0.Value.absent(),
    this.rowid = const i0.Value.absent(),
  });
  MessagesCompanion.insert({
    required String id,
    required String sender,
    required String body,
    required String channel,
    required DateTime updatedAt,
    this.rowid = const i0.Value.absent(),
  }) : id = i0.Value(id),
       sender = i0.Value(sender),
       body = i0.Value(body),
       channel = i0.Value(channel),
       updatedAt = i0.Value(updatedAt);
  static i0.Insertable<i1.LabMessage> custom({
    i0.Expression<String>? id,
    i0.Expression<String>? sender,
    i0.Expression<String>? body,
    i0.Expression<String>? channel,
    i0.Expression<DateTime>? updatedAt,
    i0.Expression<int>? rowid,
  }) {
    return i0.RawValuesInsertable({
      if (id != null) 'id': id,
      if (sender != null) 'sender': sender,
      if (body != null) 'body': body,
      if (channel != null) 'channel': channel,
      if (updatedAt != null) 'updated_at': updatedAt,
      if (rowid != null) 'rowid': rowid,
    });
  }

  i1.MessagesCompanion copyWith({
    i0.Value<String>? id,
    i0.Value<String>? sender,
    i0.Value<String>? body,
    i0.Value<String>? channel,
    i0.Value<DateTime>? updatedAt,
    i0.Value<int>? rowid,
  }) {
    return i1.MessagesCompanion(
      id: id ?? this.id,
      sender: sender ?? this.sender,
      body: body ?? this.body,
      channel: channel ?? this.channel,
      updatedAt: updatedAt ?? this.updatedAt,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, i0.Expression> toColumns(bool nullToAbsent) {
    final map = <String, i0.Expression>{};
    if (id.present) {
      map['id'] = i0.Variable<String>(id.value);
    }
    if (sender.present) {
      map['sender'] = i0.Variable<String>(sender.value);
    }
    if (body.present) {
      map['body'] = i0.Variable<String>(body.value);
    }
    if (channel.present) {
      map['channel'] = i0.Variable<String>(channel.value);
    }
    if (updatedAt.present) {
      map['updated_at'] = i0.Variable<DateTime>(updatedAt.value);
    }
    if (rowid.present) {
      map['rowid'] = i0.Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('MessagesCompanion(')
          ..write('id: $id, ')
          ..write('sender: $sender, ')
          ..write('body: $body, ')
          ..write('channel: $channel, ')
          ..write('updatedAt: $updatedAt, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}
