import 'package:drift/drift.dart';

/// One row as the index holds it: what a user searches for, and the little
/// that is needed to find its way back to the row.
///
/// The text is stored exactly as the app wrote it. Folding accents is the
/// tokenizer's job (`trigram remove_diacritics 1`), which is why
/// `highlight()` gives back the original glyphs — `şehir` stays `şehir` even
/// when it was found by typing `sehir`.
///
/// [scope] and [updatedAt] are not searchable text: they are stored next to
/// the document (in `search_lookup`, which can be indexed — an FTS5 table
/// cannot) so results can be narrowed to one project or sorted by recency.
class SearchDocument {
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
    this.hlTitle,
    this.hlDescription,
    this.hlContent,
  });

  /// Reads a hit, with the highlight columns a search adds to it.
  factory fromSql(QueryRow row) => SearchDocument(
    originalId: row.read<String>('original_id'),
    userId: row.read<String>('user_id'),
    kind: row.read<String>('kind'),
    title: row.read<String>('title'),
    description: row.read<String>('description'),
    content: row.read<String>('content'),
    scope: row.readNullable<String>('scope'),
    updatedAt: switch (row.readNullable<int>('updated_at_ms')) {
      final ms? => DateTime.fromMillisecondsSinceEpoch(ms, isUtc: true),
      _ => null,
    },
    hlTitle: row.readNullable<String>('hl_title'),
    hlDescription: row.readNullable<String>('hl_desc'),
    hlContent: row.readNullable<String>('hl_content'),
  );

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

  /// The matched title with the configured markers around the match — set
  /// on hits, `null` on documents an app built itself.
  final String? hlTitle;

  /// See [hlTitle].
  final String? hlDescription;

  /// See [hlTitle].
  final String? hlContent;

  /// The title to show for a hit: highlighted when there is one.
  String get displayedTitle => hlTitle ?? title;

  /// The second line to show for a hit: the description match, else the
  /// content match, else the description as it is.
  String get displayedDescription {
    if (hlDescription case final highlighted? when highlighted.isNotEmpty) {
      return highlighted;
    }
    if (hlContent case final highlighted? when highlighted.isNotEmpty) {
      return highlighted;
    }
    return description;
  }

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
          updatedAt == other.updatedAt &&
          hlTitle == other.hlTitle &&
          hlDescription == other.hlDescription &&
          hlContent == other.hlContent;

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
    hlTitle,
    hlDescription,
    hlContent,
  );

  @override
  String toString() =>
      'SearchDocument($kind/$originalId of "$userId", title: $title, '
      'scope: $scope, updatedAt: $updatedAt)';
}
