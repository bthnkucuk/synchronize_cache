import 'package:meta/meta.dart';

/// One row as the engine writes it into the index: what a user searches for,
/// and the little that is needed to find its way back to the row.
///
/// A write model, and the engine's own: documents are built from the rows of
/// the registered tables, never by an app. What a search hands back is a
/// `SearchHit`.
///
/// The text is stored exactly as the app wrote it. Folding accents is the
/// tokenizer's job (`trigram remove_diacritics 1`), which is why a highlight
/// gives back the original glyphs — `şehir` stays `şehir` even when it was
/// found by typing `sehir`.
///
/// [scope] and [updatedAt] are not searchable text: they are stored next to
/// the document (in `search_lookup`, which can be indexed — an FTS5 table
/// cannot) so results can be narrowed to one project or sorted by recency.
@internal
@immutable
final class SearchDocument {
  /// Builds the document a pass is about to write.
  const SearchDocument({
    required this.originalId,
    required this.userId,
    required this.kind,
    required this.title,
    required this.description,
    required this.content,
    this.scope,
    this.updatedAt,
  });

  /// Id of the row this document was built from.
  final String originalId;

  /// Its owner, `''` for the rows of a table without a user column.
  final String userId;

  /// Which registered kind it belongs to — and which FTS5 table it lives in.
  final String kind;

  /// The headline of a hit, weighted highest.
  final String title;

  /// The line under the title.
  final String description;

  /// Everything else that is searchable: child rows, a fetched file. Filled
  /// by the content pass, so it is empty until that has run.
  final String content;

  /// Where the row belongs — a project id, a folder. `null` when the kind
  /// declared no `SearchText.scope`.
  final String? scope;

  /// `updated_at` of the indexed row, `null` when it has no such column.
  final DateTime? updatedAt;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is SearchDocument &&
          originalId == other.originalId &&
          userId == other.userId &&
          kind == other.kind &&
          title == other.title &&
          description == other.description &&
          content == other.content &&
          scope == other.scope &&
          updatedAt == other.updatedAt;

  @override
  int get hashCode => Object.hash(
    originalId,
    userId,
    kind,
    title,
    description,
    content,
    scope,
    updatedAt,
  );

  @override
  String toString() =>
      'SearchDocument($kind/$originalId of "$userId", title: $title, '
      'scope: $scope, updatedAt: $updatedAt)';
}
