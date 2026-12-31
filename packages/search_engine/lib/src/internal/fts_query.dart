import 'package:drift/drift.dart';
import 'package:meta/meta.dart';
import 'package:search_engine/src/config.dart';
import 'package:search_engine/src/internal/fts_tables.dart';
import 'package:search_engine/src/internal/query_folding.dart';
import 'package:search_engine/src/internal/search_schema.dart';
import 'package:search_engine/src/internal/segments.dart';
import 'package:search_engine/src/models/search_query.dart';
import 'package:search_engine/src/models/search_results.dart';
import 'package:search_engine/src/search_database.dart';

/// One FTS5 table a search reads: its name, the generation its lookup rows
/// carry, and whose documents it holds — a user id, or `''` for the shared
/// ones.
@internal
typedef IndexTable = ({String table, int generation, String scope});

/// What the trigram tokenizer can index: nothing shorter than this.
@internal
const int shortestIndexedWord = 3;

/// Whether [text] holds nothing long enough to search for — every word of
/// it, as a search takes them ([queryWords]: a phrase is one, closing
/// punctuation is none), is shorter than [minLength], which is
/// `SearchConfig.minQueryLength`. Counted on those words and not on what
/// was typed: `ab,` is as short as `ab`.
///
/// An empty query is not too short; it is empty, and answered with nothing
/// either way.
@internal
bool isTooShort(String text, int minLength) {
  final words = queryWords(text);
  return words.isNotEmpty && words.every((word) => word.length < minLength);
}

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

/// Executes [query] across [kinds] for [userId], resolving each kind's live
/// generation inside its own transaction so a concurrent rebuild swap is
/// atomic with respect to search reads.
@internal
Future<SearchResults> executeFtsSearch({
  required SearchDatabaseMixin db,
  required QueryFolding folding,
  required SearchConfig config,
  required SearchQuery query,
  required String userId,
  required List<String> kinds,
  required Future<List<IndexTable>> Function(
    String kind, {
    required String userId,
  })
  liveOf,
}) async {
  final took = Stopwatch()..start();
  // Nothing long enough to look up: the answer is "too short", and no
  // statement is worth running for it.
  if (isTooShort(query.text, config.minQueryLength)) {
    return SearchResults(
      query: query,
      groups: const [],
      took: Duration.zero,
      tooShort: true,
    );
  }
  // The query's words and their spellings, once for every kind.
  final terms = searchableTerms(folding, query.text);
  if (terms.isEmpty) {
    return SearchResults(query: query, groups: const [], took: took.elapsed);
  }
  // What the hits are marked with, folded like the text once per search.
  final variants = foldedVariants(terms);
  final groups = <SearchGroup>[];
  final failedKinds = <String, Object>{};
  var usedFallback = false;

  Future<List<QueryRow>> rowsOf(Statement statement) =>
      db.customSelect(statement.sql, variables: statement.variables).get();

  SearchHit hitOf(
    String kind,
    QueryRow row, {
    required QueryRow? text,
    bool content = true,
  }) => SearchHit(
    kind: kind,
    id: row.read<String>('original_id'),
    userId: row.read<String>('user_id'),
    scope: row.readNullable<String>('scope'),
    updatedAt: switch (row.readNullable<int>('updated_at_ms')) {
      final ms? => DateTime.fromMillisecondsSinceEpoch(ms, isUtc: true),
      null => null,
    },
    title: markVariants(text?.read<String>('title') ?? '', variants),
    description: markVariants(
      text?.read<String>('description') ?? '',
      variants,
    ),
    snippet: content
        ? snippetOf(
            text?.read<String>('content') ?? '',
            variants,
            tokens: config.snippetTokens,
          )
        : const [],
  );

  for (final kind in kinds) {
    // One transaction per kind, and the live generation resolved inside
    // it: a rebuild's swap is a transaction too, so it is either entirely
    // before this one or entirely after it. Without that, a search can
    // resolve a generation and then run its statements against the table
    // the swap has just dropped — `no such table: global_search__…__g0`,
    // out of a search the app did nothing wrong to ask for.
    final ({bool fallback, SearchGroup? group})? found;
    try {
      found = await db.transaction(() async {
        final branches = await liveOf(kind, userId: userId);
        if (branches.isEmpty) return null;
        final plan = FtsQuery(
          query: query,
          userId: userId,
          kind: kind,
          branches: branches,
          terms: terms,
          config: config,
        );
        if (plan.needsFallback) {
          // The fallback reads the titles and descriptions it matched on along
          // with the page; it never looks at the content, so there is no
          // snippet.
          final page = await rowsOf(plan.fallbackPage());
          return (
            fallback: true,
            group: page.isEmpty
                ? null
                : SearchGroup(
                    kind: kind,
                    total: page.first.read<int>('total'),
                    hits: [
                      for (final row in page)
                        hitOf(kind, row, text: row, content: false),
                    ],
                  ),
          );
        }
        final page = await rowsOf(plan.page());
        if (page.isEmpty) return (fallback: false, group: null);
        // The page's rowids, table by table: rowids of different tables
        // collide, and every table's text is read with one statement of its
        // own.
        final rowidsByOwner = <String, List<int>>{};
        for (final row in page) {
          rowidsByOwner
              .putIfAbsent(row.read<String>('owner'), () => [])
              .add(row.read<int>('fts_rowid'));
        }
        final texts = <(String, int), QueryRow>{};
        for (final branch in plan.branches) {
          final rowids = rowidsByOwner[branch.scope];
          if (rowids == null) continue;
          for (final row in await rowsOf(plan.texts(branch, rowids))) {
            texts[(branch.scope, row.read<int>('fts_rowid'))] = row;
          }
        }
        return (
          fallback: false,
          group: SearchGroup(
            kind: kind,
            total: page.first.read<int>('total'),
            hits: [
              for (final row in page)
                hitOf(
                  kind,
                  row,
                  text:
                      texts[(
                        row.read<String>('owner'),
                        row.read<int>('fts_rowid'),
                      )],
                ),
            ],
          ),
        );
      });
    } catch (error) {
      // One damaged table must not take the answers of every other kind
      // with it: the kind is left out and named, and the engine repairs
      // it. Anything else — a database that is gone, a statement that is
      // wrong — fails the search, as it always did.
      if (!FtsTables.isDamage(error)) rethrow;
      failedKinds[kind] = error;
      continue;
    }
    if (found == null) continue;
    usedFallback |= found.fallback;
    if (found.group case final group?) groups.add(group);
  }
  return SearchResults(
    query: query,
    groups: groups,
    took: took.elapsed,
    usedFallback: usedFallback,
    failedKinds: failedKinds,
  );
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
  /// The total rides along on every row, as a scalar subquery SQLite runs
  /// once: a second `MATCH`, which FTS5 answers from its index without
  /// reading a row of anything — unless a scope narrows the page, in which
  /// case the lookup rows are joined and filtered the way the page's are. A
  /// window over the page's own match would save the second `MATCH`, but a
  /// window materializes every matching row, columns and all, before the
  /// page is cut from it: at 50,000 matches 37 ms against 25 with the count
  /// from the index. A page past the end of the matches has no row to carry
  /// the total, and needs none: a kind with nothing on the page is left out
  /// of the results.
  ///
  /// Two things are kept away from the FTS5 table on purpose — measured on
  /// 100,000 documents with a three-letter query that matched half of them:
  /// - nothing but the match is asked of it. The owner is the table's, and
  ///   the lookup row is found by rowid, which is its own key; an
  ///   `UNINDEXED` column would have been read from the content row, so a
  ///   filter on one loaded the text of every matching document — 17 ms of
  ///   a 65 ms page — which is why the document tables hold no such column
  ///   at all. The lookup row is read anyway, for `scope` and the date;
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
          'l.user_id, l.scope, l.updated_at_ms, (${_total()}) AS total '
          'FROM (${_matching(ranked: ranked)}) m '
          '$_lookupJoin '
          '${_scopeFilter()}'
          'ORDER BY $order LIMIT ? OFFSET ?',
      variables: [
        ..._totalVariables(),
        ..._matchingVariables(),
        ..._scopeVariables(),
        Variable.withInt(query.limit),
        Variable.withInt(query.offset),
      ],
    );
  }

  /// How many documents match in all — from the index alone, table by
  /// table, when nothing narrows the page; through the lookup rows when a
  /// scope does. Every document table row has its lookup row, so the two
  /// counts agree.
  String _total() => _scopes.isEmpty
      ? [
          for (final branch in branches)
            '(SELECT COUNT(*) FROM ${branch.table} '
                'WHERE ${branch.table} MATCH ?)',
        ].join(' + ')
      : 'SELECT COUNT(*) FROM (${_matching(ranked: false)}) m '
            '$_lookupJoin WHERE ${_inScopes()}';

  List<Variable<Object>> _totalVariables() => _scopes.isEmpty
      ? [for (final _ in branches) Variable.withString(match)]
      : [..._matchingVariables(), ..._scopeVariables()];

  /// The text of the rows on the page — the only ones a reader will see,
  /// and the only ones worth marking. Read by rowid, without a `MATCH`:
  /// asked to `highlight()` twenty rows, FTS5 walks the whole match again
  /// for each of them, which cost as much as the page. The marking is done
  /// in Dart on this text; see `markVariants`.
  Statement texts(IndexTable branch, List<int> rowids) => (
    sql:
        'SELECT rowid AS fts_rowid, title, description, content '
        'FROM ${branch.table} '
        'WHERE rowid IN (${sqlPlaceholders(rowids.length)})',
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
  /// query are tried, and it reads every row of the kind — once: here the
  /// total is a window over the scan, because a second scan for a count
  /// would cost what the window saves on [page].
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
      ..._scopeVariables(),
      Variable.withInt(query.limit),
      Variable.withInt(query.offset),
    ],
  );

  /// The lookup row of a matched rowid — its own key: a document's rowid is
  /// the id of its lookup row, unique across every table at once.
  static const String _lookupJoin = 'JOIN search_lookup l ON l.id = m.rowid';

  /// What matched in every table of this search, with its rank when the
  /// page is ordered by it, and with the owner of the table it came from —
  /// which is how the page's text is then read, table by table.
  String _matching({required bool ranked}) => [
    for (final branch in branches)
      ranked
          ? 'SELECT rowid, bm25(${branch.table}, '
                '${config.weights.$1}, ${config.weights.$2}, '
                '${config.weights.$3}) AS rank, ? AS owner '
                'FROM ${branch.table} WHERE ${branch.table} MATCH ?'
          : 'SELECT rowid, ? AS owner '
                'FROM ${branch.table} WHERE ${branch.table} MATCH ?',
  ].join(' UNION ALL ');

  List<Variable<Object>> _matchingVariables() => [
    for (final branch in branches) ...[
      Variable.withString(branch.scope),
      Variable.withString(match),
    ],
  ];

  /// The fallback's scan of every table: the rows whose title or
  /// description holds every word, with the text it matched on.
  String _scanning() => [
    for (final branch in branches)
      'SELECT rowid, ? AS owner, title, description '
          'FROM ${branch.table} WHERE ${_like()}',
  ].join(' UNION ALL ');

  List<Variable<Object>> _scanningVariables() => [
    for (final branch in branches) ...[
      Variable.withString(branch.scope),
      ..._likeVariables(),
    ],
  ];

  /// The scopes the page is narrowed to — `SearchQuery.scope` and `scopes`
  /// together, empty when nothing narrows it.
  Set<String> get _scopes => query.scopeFilter;

  String _scopeFilter() => _scopes.isEmpty ? '' : 'WHERE ${_inScopes()} ';

  /// The scope of a matched row, compared on its lookup row — found by
  /// rowid, so neither form reads a lookup row the match did not name. One
  /// scope keeps the `= ?` it always had; several are one `IN`, with a `?`
  /// each. A document of a kind without a scope column has none, and
  /// `NULL` is in no list.
  String _inScopes() => _scopes.length == 1
      ? 'l.scope = ?'
      : 'l.scope IN (${sqlPlaceholders(_scopes.length)})';

  List<Variable<Object>> _scopeVariables() => [
    for (final scope in _scopes) Variable.withString(scope),
  ];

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
