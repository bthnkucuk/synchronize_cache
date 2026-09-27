import 'package:drift/drift.dart';
import 'package:meta/meta.dart';
import 'package:search_engine/src/models/search_dependency.dart';
import 'package:search_engine/src/models/searchable.dart';

/// Registers a table that cannot say everything about itself in its table
/// class — the search-side counterpart of `SyncableTable`.
///
/// Use it when the table does not (or cannot) mix in [Searchable], or when
/// part of what should be searchable is computed instead of stored:
///
/// ```dart
/// SearchEngine(
///   db: db,
///   tables: [
///     db.projectNotes,                                   // columns only
///     SearchableTable.of(
///       db.generationTranscriptions,
///       kind: 'transcription',
///       title: (t) => t.fileName ?? 'Recording',
///       include: (t) => t.status == 'ready',
///     ),
///   ],
/// );
/// ```
///
/// Anything left out falls back to what the table class declares: a wrapped
/// [Searchable] table keeps its [SearchText] columns and its conventions, so
/// overriding one field does not cost the others. [include] is combined with
/// the soft-delete columns — a row is indexed while it is not deleted *and*
/// [include] accepts it.
final class SearchableTable<Tbl extends Table, Row> implements SearchSource {
  /// Registers [table], overriding what the table class says (or does not
  /// say) about it.
  ///
  /// [title], [description] and [scope] replace the matching column of
  /// [SearchText]; returning `null` from one leaves that field of the
  /// document empty. [include] filters rows out of the index without
  /// deleting them.
  ///
  /// [content] is the searchable text that is not in the row: the text of
  /// child rows, a file behind a URL, anything the app can produce. It runs
  /// after the title and description are already searchable, it may take its
  /// time, and it may throw — the engine wants to see the error, so do not
  /// swallow it (see `SearchRetryLater` for errors worth retrying for free).
  ///
  /// [dependsOn] names the tables that [content] reads, so a change to one of
  /// them re-indexes the row it belongs to.
  SearchableTable.of(
    this.table, {
    this._kind,
    String? Function(Row row)? title,
    String? Function(Row row)? description,
    String? Function(Row row)? scope,
    bool Function(Row row)? include,
    Future<String> Function(Row row)? content,
    this.dependsOn = const [],
  }) : titleOf = _erase(title),
       descriptionOf = _erase(description),
       scopeOf = _erase(scope),
       includeRow = include == null
           ? null
           : ((Object? row) => include(row as Row)),
       contentOf = content == null
           ? null
           : ((Object? row) => content(row as Row));

  /// The generated drift table this registration is about.
  final TableInfo<Tbl, Row> table;

  /// Tables whose rows belong to a row of [table]: a change to one of them
  /// re-indexes the parent.
  final List<SearchDependency> dependsOn;

  final String? _kind;

  /// Callbacks of [SearchableTable.of] with the row type erased, so the
  /// engine can run them without knowing the table's data class.
  @internal
  final String? Function(Object? row)? titleOf;

  /// See [titleOf].
  @internal
  final String? Function(Object? row)? descriptionOf;

  /// See [titleOf].
  @internal
  final String? Function(Object? row)? scopeOf;

  /// See [titleOf].
  @internal
  final bool Function(Object? row)? includeRow;

  /// See [titleOf].
  @internal
  final Future<String> Function(Object? row)? contentOf;

  /// Whether the engine has to load whole rows for this table: it only does
  /// so when one of the callbacks needs them.
  @internal
  bool get needsRows =>
      titleOf != null ||
      descriptionOf != null ||
      scopeOf != null ||
      includeRow != null ||
      contentOf != null;

  /// What the wrapped table declares about itself, when it is [Searchable].
  SearchSource? get _declared => switch (table) {
    final SearchSource declared => declared,
    _ => null,
  };

  @override
  String get searchKind =>
      _kind ?? _declared?.searchKind ?? table.actualTableName;

  @override
  SearchText get searchText => _declared?.searchText ?? const SearchText();

  @override
  String get searchIdColumn => _declared?.searchIdColumn ?? SearchColumns.id;

  @override
  String? get searchUserColumn =>
      _declared == null ? SearchColumns.userId : _declared!.searchUserColumn;

  @override
  List<String> get searchDeletedColumns =>
      _declared?.searchDeletedColumns ?? SearchColumns.deleted;

  @override
  String? get searchUpdatedAtColumn => _declared == null
      ? SearchColumns.updatedAt
      : _declared!.searchUpdatedAtColumn;

  static String? Function(Object? row)? _erase<R>(
    String? Function(R row)? of,
  ) => of == null ? null : ((Object? row) => of(row as R));
}
