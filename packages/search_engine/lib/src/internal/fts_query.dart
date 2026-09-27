import 'package:drift/drift.dart';
import 'package:meta/meta.dart';
import 'package:search_engine/src/config.dart';
import 'package:search_engine/src/internal/fts_index.dart';
import 'package:search_engine/src/internal/query_folding.dart';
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

/// The words of [text] that the index can match, each with its spellings.
///
/// Worked out once per search, not once per kind: expanding a query runs
/// the foldings and the app's `queryVariants` hook for every word, and a
/// search over five kinds used to do that about seven times per kind.
///
/// "a meeting" is a search for "meeting"; only when every word is shorter
/// than a trigram does the fallback take over with all of them.
@internal
List<TermVariants> searchableTerms(QueryFolding folding, String text) {
  final all = folding.terms(text);
  final long = [
    for (final term in all)
      if (term.term.length >= shortestIndexedWord) term,
  ];
  return long.isEmpty ? all : long;
}

/// Builds the statements of a search over one kind's tables — the user's
/// own and, when the kind has documents everybody may see, the shared one.
///
/// A search runs in two stages, because only the first can use the index:
/// FTS5 answers which rows match and how well, `search_lookup` — a regular,
/// indexable table — answers where they belong and when they changed, and
/// only the page that is actually shown is read in full and marked.
@internal
final class FtsQuery {
  const FtsQuery({
    required this.query,
    required this.userId,
    required this.kind,
    required this.branches,
    required this.terms,
    required this.config,
  });

  final SearchQuery query;
  final String userId;
  final String kind;

  /// The tables this search reads, in the order their hits tie: the user's
  /// own first. Never empty; a kind without a table for this user is not
  /// searched at all.
  final List<IndexTable> branches;

  /// The words of the query the index can match at all, each with its
  /// spellings — [searchableTerms], worked out once per search and handed
  /// to the plan of every kind.
  final List<TermVariants> terms;
  final SearchConfig config;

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
          'SELECT m.rowid AS fts_rowid, m.owner AS owner, l.original_id, '
          'l.user_id, l.scope, l.updated_at_ms, COUNT(*) OVER () AS total '
          'FROM (${_matching(ranked: ranked)}) m '
          '$_lookupJoin '
          '${_scopeFilter()}'
          'ORDER BY $order LIMIT ? OFFSET ?',
      variables: [
        ..._matchingVariables(),
        Variable.withString(kind),
        ?_scopeVariable(),
        Variable.withInt(query.limit),
        Variable.withInt(query.offset),
      ],
    );
  }

  /// The text of the rows on the page — the only ones a reader will see,
  /// and the only ones worth marking. Read by rowid, without a `MATCH`:
  /// asked to `highlight()` twenty rows, FTS5 walks the whole match again
  /// for each of them, which cost as much as the page. The marking is done
  /// in Dart on this text; see `markVariants`.
  Statement texts(IndexTable branch, List<int> rowids) => (
    sql:
        'SELECT rowid AS fts_rowid, title, description, content '
        'FROM ${branch.table} '
        'WHERE rowid IN (${List.filled(rowids.length, '?').join(', ')})',
    variables: [for (final rowid in rowids) Variable.withInt(rowid)],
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
        'SELECT m.rowid AS fts_rowid, m.owner AS owner, l.original_id, '
        'l.user_id, l.scope, l.updated_at_ms, m.title, m.description, '
        'COUNT(*) OVER () AS total '
        'FROM (${_scanning()}) m '
        '$_lookupJoin '
        '${_scopeFilter()}'
        'ORDER BY l.updated_at_ms DESC, m.rowid DESC LIMIT ? OFFSET ?',
    variables: [
      ..._scanningVariables(),
      Variable.withString(kind),
      ?_scopeVariable(),
      Variable.withInt(query.limit),
      Variable.withInt(query.offset),
    ],
  );

  /// Every lookup row of a matched rowid: the kind's, of the table's owner,
  /// in the generation the table is.
  static const String _lookupJoin =
      'JOIN search_lookup l ON l.kind = ? AND l.user_id = m.owner '
      'AND l.generation = m.gen AND l.fts_rowid = m.rowid';

  /// What matched in every table of this search, with its rank when the
  /// page is ordered by it, and with the owner and generation of the table
  /// it came from — what the lookup join needs, since rowids of different
  /// tables collide.
  String _matching({required bool ranked}) => [
    for (final branch in branches)
      ranked
          ? 'SELECT rowid, bm25(${branch.table}, 0.0, 0.0, '
                '${config.weights.$1}, ${config.weights.$2}, '
                '${config.weights.$3}) AS rank, ? AS owner, ? AS gen '
                'FROM ${branch.table} WHERE ${branch.table} MATCH ?'
          : 'SELECT rowid, ? AS owner, ? AS gen '
                'FROM ${branch.table} WHERE ${branch.table} MATCH ?',
  ].join(' UNION ALL ');

  List<Variable<Object>> _matchingVariables() => [
    for (final branch in branches) ...[
      Variable.withString(branch.scope),
      Variable.withInt(branch.generation),
      Variable.withString(match),
    ],
  ];

  /// The fallback's scan of every table: the rows whose title or
  /// description holds every word, with the text it matched on.
  String _scanning() => [
    for (final branch in branches)
      'SELECT rowid, ? AS owner, ? AS gen, title, description '
          'FROM ${branch.table} WHERE ${_like()}',
  ].join(' UNION ALL ');

  List<Variable<Object>> _scanningVariables() => [
    for (final branch in branches) ...[
      Variable.withString(branch.scope),
      Variable.withInt(branch.generation),
      ..._likeVariables(),
    ],
  ];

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
      '(${[for (final _ in term.variants) "(title LIKE ? ESCAPE '\\' OR description LIKE ? ESCAPE '\\')"].join(' OR ')})',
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
