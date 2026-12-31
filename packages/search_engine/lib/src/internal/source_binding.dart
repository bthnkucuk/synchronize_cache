import 'package:collection/collection.dart';
import 'package:drift/drift.dart';
import 'package:meta/meta.dart';
import 'package:search_engine/src/internal/search_schema.dart';
import 'package:search_engine/src/models/search_dependency.dart';
import 'package:search_engine/src/models/searchable.dart';
import 'package:search_engine/src/models/searchable_table.dart';

/// Resolves every registered [SearchSource] and rejects invalid or duplicate
/// kind/table registrations up front.
@internal
Map<String, SourceBinding> resolveBindings(List<SearchSource> tables) {
  final bindings = <String, SourceBinding>{};
  final kindByTable = <String, String>{};
  for (final source in tables) {
    final binding = SourceBinding.resolve(source);
    if (!_kindPattern.hasMatch(binding.kind)) {
      throw ArgumentError.value(
        binding.kind,
        'tables',
        'a kind becomes part of the name of its index table, so it may only '
            'contain letters, digits and underscores. Override searchKind '
            'with such a name',
      );
    }
    if (bindings.containsKey(binding.kind)) {
      throw ArgumentError.value(
        binding.kind,
        'tables',
        'two tables are registered as kind "${binding.kind}". A kind names '
            'one table: give one of them another searchKind',
      );
    }
    final table = binding.table.actualTableName;
    if (kindByTable[table] case final kind?) {
      throw ArgumentError.value(
        table,
        'tables',
        'table "$table" is registered twice, as "$kind" and as '
            '"${binding.kind}". One table is indexed as one kind',
      );
    }
    bindings[binding.kind] = binding;
    kindByTable[table] = binding.kind;
  }
  return bindings;
}

final RegExp _kindPattern = RegExp(r'^[A-Za-z0-9_]+$');

/// A `dependsOn` entry resolved against the child table: where the parent id
/// is, and whose rows they are.
@internal
final class const DependencyBinding({
  /// The table holding the child rows.
  required final TableInfo<Table, Object?> table,

  /// Column of [table] holding the id of the parent row.
  required final GeneratedColumn<String> parentIdColumn,

  /// The child's own user column, when it has one under the parent's name.
  required final GeneratedColumn<Object>? userColumn,
});

/// One row of a registered table, reduced to what a document is made of.
@internal
typedef SourceRow = ({
  String id,
  String? title,
  String? description,
  String? scope,
  DateTime? updatedAt,

  /// Whether the row belongs in the index at all: not soft-deleted, and
  /// accepted by `SearchableTable.include`.
  bool indexable,
});

/// A registration (`db.notes` or `SearchableTable.of(db.notes, …)`) resolved
/// against the real table: which columns hold what, and how to read a batch
/// of rows.
///
/// Everything that can be wrong with a registration is found here, when the
/// engine is built — not on the first write of a user who has been using the
/// app for a week.
@internal
final class SourceBinding {
  SourceBinding._({
    required this.kind,
    required this.table,
    required this.idColumn,
    required this.userColumn,
    required this.dependencies,
    required this.titleColumn,
    required this.descriptionColumn,
    required this.scopeColumn,
    required this.updatedAtColumn,
    required this.deletedColumns,
    required this.readUpdatedAt,
    required this.wrapper,
  });

  /// Resolves [source], or throws an [ArgumentError] saying how to fix it.
  factory SourceBinding.resolve(SearchSource source) {
    final wrapper = source is SearchableTable<Table, Object?> ? source : null;
    final table = wrapper?.table ?? _tableOf(source);

    final kind = source.searchKind.trim();
    if (kind.isEmpty) {
      throw ArgumentError.value(
        source.searchKind,
        'tables',
        'searchKind of table "${table.actualTableName}" is empty. Give the '
            'kind a stable name — it is what SearchQuery(kinds:) filters on',
      );
    }

    final columns = {for (final c in table.$columns) c.$name: c};

    final idColumn = columns[source.searchIdColumn];
    if (idColumn == null) {
      throw ArgumentError.value(
        source.searchIdColumn,
        'tables',
        'table "${table.actualTableName}" (kind "$kind") has no column '
            '"${source.searchIdColumn}". Add one, or override searchIdColumn '
            'with the name of the column holding the stable row id',
      );
    }
    if (idColumn is! GeneratedColumn<String>) {
      throw ArgumentError.value(
        source.searchIdColumn,
        'tables',
        'column "${source.searchIdColumn}" of table '
            '"${table.actualTableName}" is not a text column. Documents are '
            'identified by a text id; store the id as text, or point '
            'searchIdColumn at a column that is',
      );
    }

    final text = source.searchText;
    GeneratedColumn<String>? textColumn(Column<String>? column, String label) {
      if (column == null) return null;
      if (column is! GeneratedColumn<String>) {
        throw ArgumentError.value(
          column,
          'tables',
          'SearchText.$label of kind "$kind" is not a column of a generated '
              'table. Declare it with the column getters of the table class, '
              'as in SearchText($label: $label)',
        );
      }
      if (column.tableName != table.actualTableName) {
        throw ArgumentError.value(
          column.$name,
          'tables',
          'SearchText.$label of kind "$kind" is column "${column.$name}" of '
              'table "${column.tableName}", which is not the indexed table '
              '"${table.actualTableName}". A document is built from one row: '
              'register that other table separately, or add a content '
              'callback with SearchableTable.of',
        );
      }
      return column;
    }

    final deleted = [
      for (final name in source.searchDeletedColumns) ?columns[name],
    ];
    final updatedAt = switch (source.searchUpdatedAtColumn) {
      final name? => columns[name],
      null => null,
    };

    final userColumnName = source.searchUserColumn;
    final userColumn = switch (userColumnName) {
      final name? => columns[name],
      null => null,
    };
    return SourceBinding._(
      kind: kind,
      table: table,
      idColumn: idColumn,
      userColumn: userColumn,
      dependencies: [
        for (final dependency
            in wrapper?.dependsOn ?? const <SearchDependency>[])
          DependencyBinding(
            table: dependency.child,
            parentIdColumn: dependency.parentId as GeneratedColumn<String>,
            userColumn: userColumn == null
                ? null
                : dependency.child.$columns
                      .where((c) => c.$name == userColumnName)
                      .firstOrNull,
          ),
      ],
      titleColumn: textColumn(text.title, 'title'),
      descriptionColumn: textColumn(text.description, 'description'),
      scopeColumn: textColumn(text.scope, 'scope'),
      updatedAtColumn: _readableTimestamp(updatedAt) ? updatedAt : null,
      deletedColumns: deleted,
      readUpdatedAt: _timestampReader(updatedAt),
      wrapper: wrapper,
    );
  }

  /// Stable name of this kind in the index.
  final String kind;

  /// The generated table the rows come from.
  final TableInfo<Table, Object?> table;

  /// Column holding the id of a row.
  final GeneratedColumn<String> idColumn;

  /// Column scoping rows to a user, `null` for a table shared by everybody.
  final GeneratedColumn<Object>? userColumn;

  /// Tables whose rows belong to a row of this one, resolved against them.
  final List<DependencyBinding> dependencies;

  /// Columns of [SearchText], resolved against the table.
  final GeneratedColumn<String>? titleColumn;

  /// See [titleColumn].
  final GeneratedColumn<String>? descriptionColumn;

  /// See [titleColumn].
  final GeneratedColumn<String>? scopeColumn;

  /// Column stored with the document as its `updated_at`.
  final GeneratedColumn<Object>? updatedAtColumn;

  /// The columns that say a row is deleted while they are not null.
  final List<GeneratedColumn<Object>> deletedColumns;

  /// "This row is soft-deleted", or `null` when the table has no such
  /// column.
  late final Expression<bool>? deletedExpression = deletedColumns.isEmpty
      ? null
      : deletedColumns
            .map((column) => column.isNotNull())
            .reduce((a, b) => a | b);

  final DateTime? Function(TypedResult result)? readUpdatedAt;

  /// The `SearchableTable.of` wrapper, when the app used one.
  final SearchableTable<Table, Object?>? wrapper;

  /// The `search_state.user_id` of rows of this table while [userId] is signed
  /// in: rows of a table without a user column are tracked once, under `''`.
  String userScope(String userId) => userColumn == null ? '' : userId;

  /// Every index scope [userId] reads and rebuilds for this table: their own
  /// and the shared `''` scope when the table has a user column and [userId] is
  /// non-empty, or `['']` otherwise.
  List<String> userScopes(String userId) =>
      userColumn == null || userId.isEmpty ? const [''] : [userId, ''];

  /// Whether whole rows have to be loaded — only when a callback needs one.
  bool get needsRows => wrapper?.needsRows ?? false;

  /// The `content` callback of this kind, or `null` when everything it
  /// indexes is in the row itself.
  Future<String> Function(Object? row)? get contentOf => wrapper?.contentOf;

  /// Whether documents of this kind get a content pass after the first one.
  bool get hasContent => contentOf != null;

  /// The typed row behind a result of [read], for the callbacks.
  Object? rowOf(TypedResult result) => result.readTable(table);

  /// Reads the rows [ids] that belong to [userId], by id. Rows that are
  /// missing are simply not in the result: the drain removes their documents.
  ///
  /// The rows are not projected here — [project] does that one row at a time,
  /// so a callback that throws over one row cannot take the batch with it.
  Future<Map<String, TypedResult>> read(
    GeneratedDatabase db, {
    required List<String> ids,
    required String userId,
  }) async {
    final rows = <String, TypedResult>{};
    // One query per batch of ids, never one per row. The chunk keeps the
    // bound ids under the variable limit of older SQLite builds.
    for (final chunk in ids.slices(maxSqlVariables)) {
      rows.addAll(await _readChunk(db, ids: chunk, userId: userId));
    }
    return rows;
  }

  Future<Map<String, TypedResult>> _readChunk(
    GeneratedDatabase db, {
    required List<String> ids,
    required String userId,
  }) async {
    final filter = _filter(ids, userId);
    // `join` is declared without type arguments in drift; the rows are read
    // through the column objects below either way.
    final JoinedSelectStatement<HasResultSet, dynamic> query;
    if (needsRows) {
      // The callbacks take the row class, so the whole row is read. `join`
      // keeps the typed row available next to the columns below.
      query = (db.select<Table, Object?>(
        table,
      )..where((_) => filter)).join(const []);
    } else {
      // Nothing needs the data class: read the handful of declared columns.
      query = db.selectOnly<Table, Object?>(table)
        ..addColumns([
          idColumn,
          ?titleColumn,
          ?descriptionColumn,
          ?scopeColumn,
          ?updatedAtColumn,
        ])
        ..where(filter);
    }
    if (deletedExpression case final deleted?) query.addColumns([deleted]);

    return {
      for (final result in await query.get()) result.read(idColumn)!: result,
    };
  }

  /// The rows behind a page of hits, by id — for an app that wants to open
  /// what it found. One query per chunk of ids, user-scoped like every
  /// other read.
  Future<Map<String, Object?>> rowsById(
    GeneratedDatabase db, {
    required List<String> ids,
    required String userId,
  }) async {
    final rows = <String, Object?>{};
    for (final chunk in ids.slices(maxSqlVariables)) {
      final query = (db.select<Table, Object?>(
        table,
      )..where((_) => _filter(chunk, userId))).join(const []);
      for (final result in await query.get()) {
        rows[result.read(idColumn)!] = result.readTable(table);
      }
    }
    return rows;
  }

  /// Turns one row read by [read] into what its document is made of. Runs the
  /// app's callbacks, so it can throw — on behalf of that row alone.
  SourceRow project(TypedResult result) {
    final row = needsRows ? result.readTable(table) : null;
    String? pick(
      String? Function(Object? row)? callback,
      GeneratedColumn<String>? column,
    ) => callback != null
        ? callback(row)
        : (column == null ? null : result.read(column));

    final deleted = switch (deletedExpression) {
      final expression? => result.read(expression) ?? false,
      null => false,
    };

    return (
      id: result.read(idColumn)!,
      title: pick(wrapper?.titleOf, titleColumn),
      description: pick(wrapper?.descriptionOf, descriptionColumn),
      scope: pick(wrapper?.scopeOf, scopeColumn),
      updatedAt: readUpdatedAt?.call(result),
      indexable: !deleted && (wrapper?.includeRow?.call(row) ?? true),
    );
  }

  Expression<bool> _filter(List<String> ids, String userId) {
    final byId = idColumn.isIn(ids);
    final user = userColumn;
    if (user == null) return byId;
    // A row whose user column is null has no owner: it is queued under `''`
    // and indexed as a shared document, like a table without a user column.
    return byId &
        (userId.isEmpty
            ? user.isNull() | user.equals('')
            : user.equals(userId));
  }

  static TableInfo<Table, Object?> _tableOf(SearchSource source) =>
      switch (source) {
        final TableInfo<Table, Object?> table => table,
        _ => throw ArgumentError.value(
          source,
          'tables',
          'SearchEngine(tables:) takes the tables of your database — '
              'db.notes for a table that mixes in Searchable, or '
              'SearchableTable.of(db.notes, …) — not ${source.runtimeType}',
        ),
      };

  static bool _readableTimestamp(GeneratedColumn<Object>? column) =>
      column is GeneratedColumn<DateTime> || column is GeneratedColumn<int>;

  /// `updated_at` is read through the column object, so drift decodes it the
  /// way the host database stores it (text or unix seconds). A plain int
  /// column is taken as milliseconds since epoch.
  static DateTime? Function(TypedResult result)? _timestampReader(
    GeneratedColumn<Object>? column,
  ) => switch (column) {
    final GeneratedColumn<DateTime> dateTime => (result) => result.read(
      dateTime,
    ),
    final GeneratedColumn<int> ms => (result) => switch (result.read(ms)) {
      final value? => DateTime.fromMillisecondsSinceEpoch(value, isUtc: true),
      null => null,
    },
    _ => null,
  };
}
