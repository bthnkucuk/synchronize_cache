import 'package:drift/drift.dart';
import 'package:meta/meta.dart';
import 'package:search_engine/src/config.dart';
import 'package:search_engine/src/internal/query_folding.dart';
import 'package:search_engine/src/internal/segments.dart';
import 'package:search_engine/src/internal/sql_statement.dart';
import 'package:search_engine/src/models/search_query.dart';

/// What the trigram tokenizer can index: nothing shorter than this.
@internal
const int shortestIndexedWord = 3;

/// Whether [text] holds nothing long enough to search for — every word of it
/// is shorter than [minLength], which is `SearchConfig.minQueryLength`.
///
/// An empty query is not too short; it is empty, and answered with nothing
/// either way.
@internal
bool isTooShort(String text, int minLength) {
  final words = [
    for (final word in text.split(_whitespace))
      if (word.isNotEmpty) word,
  ];
  return words.isNotEmpty && words.every((word) => word.length < minLength);
}

final RegExp _whitespace = RegExp(r'\s+');

/// Where the text of a document sits in its FTS5 table.
const int _titleColumn = 2;
const int _descriptionColumn = 3;
const int _contentColumn = 4;

/// Builds the statements of a search over one kind's table.
///
/// A search runs in two stages, because only the first can use the index:
/// FTS5 answers which rows match and how well, `search_lookup` — a regular,
/// indexable table — answers where they belong and when they changed, and
/// only the page that is actually shown is marked up.
@internal
final class FtsQuery {
  const FtsQuery({
    required this.query,
    required this.userId,
    required this.table,
    required this.kind,
    required this.generation,
    required this.folding,
    required this.config,
  });

  final SearchQuery query;
  final String userId;

  /// The kind's live table, and the generation its lookup rows carry.
  final String table;
  final String kind;
  final int generation;

  final QueryFolding folding;
  final SearchConfig config;

  /// The words of the query that the index can match at all.
  List<TermVariants> get terms {
    final all = folding.terms(query.text);
    final long = [
      for (final term in all)
        if (term.term.length >= shortestIndexedWord) term,
    ];
    // "a meeting" is a search for "meeting"; only when every word is that
    // short does the fallback take over.
    return long.isEmpty ? all : long;
  }

  /// Whether the index cannot answer this query and [fallbackPage] has to.
  bool get needsFallback =>
      terms.isNotEmpty &&
      terms.every((term) => term.term.length < shortestIndexedWord);

  /// The FTS5 `MATCH` expression: every word, in any of its spellings.
  String get match {
    // A trailing space is how a reader says "this word, not words starting
    // with it". The trigram tokenizer matches inside words either way — every
    // one of its tokens is three characters, so there is nothing for a prefix
    // to widen — but the query says what it means, and a tokenizer that works
    // by word would act on it.
    final prefix = !query.text.endsWith(' ');
    String quote(String value) =>
        '"${value.replaceAll('"', '""')}"${prefix ? '*' : ''}';
    return [
      for (final term in terms) '(${term.variants.map(quote).join(' OR ')})',
    ].join(' AND ');
  }

  /// The hits of one page, and how many matches the kind has in all: what
  /// matched, ordered and paged on the regular table so that `scope` and
  /// recency are index lookups.
  ///
  /// The total rides along on every row, as a window over the whole match
  /// that SQLite computes before it applies the limit. The `MATCH` — the
  /// expensive part — therefore runs once for the page and its count, where
  /// a `COUNT(*)` of its own would run it a second time. A page past the end
  /// of the matches has no row to carry the total, and needs none: a kind
  /// with nothing on the page is left out of the results.
  ///
  /// Two things are kept away from the FTS5 table on purpose — measured on
  /// 100,000 documents with a three-letter query that matched half of them:
  /// - the owner is checked on the lookup row, never on the FTS5 `user_id`
  ///   column. An `UNINDEXED` column is read from the content row, so a
  ///   filter on it loads the text of every matching document: 17 ms of a
  ///   65 ms page. The lookup row is read anyway, for `scope` and the date;
  /// - for [SearchSort.recency] no `bm25()` is computed at all. It touched
  ///   every matching document — 14 ms — for a tiebreaker between rows of
  ///   the same millisecond that nobody could tell from the rowid's.
  Statement page() {
    final ranked = query.sort != SearchSort.recency;
    final order = ranked
        ? 'm.rank, l.updated_at_ms DESC'
        : 'l.updated_at_ms DESC, m.rowid DESC';
    return (
      sql:
          'SELECT m.rowid AS fts_rowid, l.original_id, l.user_id, l.scope, '
          'l.updated_at_ms, COUNT(*) OVER () AS total '
          'FROM (${_matching(ranked: ranked)}) m '
          'JOIN search_lookup l ON l.kind = ? AND l.generation = ? '
          "AND l.fts_rowid = m.rowid AND l.user_id IN (?, '') "
          '${_scopeFilter()}'
          'ORDER BY $order LIMIT ? OFFSET ?',
      variables: [
        Variable.withString(match),
        Variable.withString(kind),
        Variable.withInt(generation),
        Variable.withString(userId),
        ?_scopeVariable(),
        Variable.withInt(query.limit),
        Variable.withInt(query.offset),
      ],
    );
  }

  /// The marked-up text of the rows on the page — the only ones a reader
  /// will see, and the only ones worth the work.
  Statement highlights(List<int> rowids) => (
    sql:
        'SELECT rowid AS fts_rowid, '
        'highlight($table, $_titleColumn, ?, ?) AS title, '
        'highlight($table, $_descriptionColumn, ?, ?) AS description, '
        'snippet($table, $_contentColumn, ?, ?, ?, ?) AS snippet '
        'FROM $table WHERE $table MATCH ? '
        'AND rowid IN (${List.filled(rowids.length, '?').join(', ')})',
    variables: [
      for (var i = 0; i < 2; i++) ...[
        Variable.withString(matchStart),
        Variable.withString(matchEnd),
      ],
      Variable.withString(matchStart),
      Variable.withString(matchEnd),
      Variable.withString('…'),
      Variable.withInt(config.snippetTokens),
      Variable.withString(match),
      for (final rowid in rowids) Variable.withInt(rowid),
    ],
  );

  /// What answers a query the index cannot match, for an app that asked for
  /// those to be answered at all (`SearchConfig.minQueryLength` below the
  /// three characters a trigram index needs): a `LIKE` over the titles and
  /// descriptions, newest first.
  ///
  /// For Chinese or Japanese one or two characters are a whole word, which
  /// is what this is for. What it cannot do is match the content, or fold
  /// anything the tokenizer would have folded: only the spellings of the
  /// query are tried, and it reads every row of the kind — once, with the
  /// total riding along the way it does on [page].
  Statement fallbackPage() => (
    sql:
        'SELECT f.rowid AS fts_rowid, l.original_id, l.user_id, l.scope, '
        'l.updated_at_ms, f.title, f.description, COUNT(*) OVER () AS total '
        'FROM $table f JOIN search_lookup l ON l.kind = ? AND l.generation = ? '
        'AND l.fts_rowid = f.rowid '
        'WHERE ${_owned('f')} AND ${_like()} ${_scopeFilter(join: 'AND')}'
        'ORDER BY l.updated_at_ms DESC LIMIT ? OFFSET ?',
    variables: [
      Variable.withString(kind),
      Variable.withInt(generation),
      Variable.withString(userId),
      ..._likeVariables(),
      ?_scopeVariable(),
      Variable.withInt(query.limit),
      Variable.withInt(query.offset),
    ],
  );

  /// What matched, with its rank when the page is ordered by it.
  String _matching({required bool ranked}) => ranked
      ? 'SELECT rowid, bm25($table, 0.0, 0.0, ${config.weights.$1}, '
            '${config.weights.$2}, ${config.weights.$3}) AS rank '
            'FROM $table WHERE $table MATCH ?'
      : 'SELECT rowid FROM $table WHERE $table MATCH ?';

  /// A user sees their own documents and the shared ones of tables that have
  /// no user column. Only the fallback checks this on the FTS5 table, where
  /// it reads the content row: the fallback reads every row anyway.
  String _owned(String prefix) {
    final column = prefix.isEmpty ? 'user_id' : '$prefix.user_id';
    return "($column = ? OR $column = '')";
  }

  String _scopeFilter({String join = 'WHERE'}) =>
      query.scope == null ? '' : '$join l.scope = ? ';

  Variable<Object>? _scopeVariable() =>
      query.scope == null ? null : Variable.withString(query.scope!);

  /// Every word has to be in the title or the description, in one of its
  /// spellings.
  ///
  /// `%` and `_` are wildcards in `LIKE`, and a reader who types "5%" means
  /// a per cent sign — so they are escaped, and the escape character is
  /// declared, which SQLite does not assume.
  String _like() => [
    for (final term in terms)
      '(${[for (final _ in term.variants) "(f.title LIKE ? ESCAPE '\\' OR f.description LIKE ? ESCAPE '\\')"].join(' OR ')})',
  ].join(' AND ');

  List<Variable<Object>> _likeVariables() => [
    for (final term in terms)
      for (final variant in term.variants)
        for (var i = 0; i < 2; i++)
          Variable.withString('%${_escaped(variant)}%'),
  ];

  static String _escaped(String term) => term
      .replaceAll('\\', '\\\\')
      .replaceAll('%', '\\%')
      .replaceAll('_', '\\_');
}
