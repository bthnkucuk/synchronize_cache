/// Drift-backed full-text search engine: SQLite triggers queue every change
/// of the tables you register, a durable queue with a retry budget turns them
/// into FTS5 documents, and `SearchEngine` is the one object an app talks to.
///
/// What an app no longer has to do for itself:
/// - **notice writes**: the triggers queue every insert, update and delete of
///   a registered table, whoever wrote it — the app, a sync, raw SQL, another
///   isolate — and a change to a `dependsOn` table queues the row it belongs
///   to;
/// - **survive a crash**: the queue is a table, and a row leaves it in the
///   same transaction that writes its document;
/// - **work around one bad row**: every document is built on its own, and a
///   row that keeps failing is parked after `SearchConfig.maxTryCount`
///   instead of blocking the ones behind it;
/// - **wait for slow text**: titles are searchable at once, while `content`
///   callbacks fetch what is not in the row;
/// - **fill a new index**: the first `start()` of a user queues every row of
///   every kind, and so do a bumped `SearchConfig.indexVersion` and
///   `rebuild()`;
/// - **bind to sign-in**: `followUser` starts and stops with the user.
///
/// ## What a search can and cannot do
///
/// Every kind has its own FTS5 table with a `trigram` tokenizer, which is
/// what makes "find it while I type" work: a match may sit anywhere inside a
/// word. Three consequences are worth knowing.
///
/// - **Ranking** rests on where a match is, not on how rare it is. Every
///   three-character sequence is about as common as the next, so the
///   statistical half of bm25 barely moves; `SearchConfig.weights` (title
///   10, description 4, content 1) is what decides, and `updated_at` breaks
///   the ties.
/// - **Words of one or two characters** cannot be in a trigram index at all.
///   They are dropped from a query that has longer words as well ("a
///   meeting" searches for "meeting"), and a query made only of them is not
///   run: it comes back empty with `SearchResults.tooShort` set, and nothing
///   reaches the database. Pretending otherwise would make the first two
///   keystrokes of a search field behave differently from the third. An app
///   whose words are that short — Chinese, Japanese — lowers
///   `SearchConfig.minQueryLength` and gets a `LIKE` over titles and
///   descriptions instead (`usedFallback`): exact characters, newest first,
///   no folding, and a scan of the kind.
/// - **Accents** are folded by the tokenizer (`sehir` finds `şehir`, and the
///   highlight still reads `şehir`). Letters that stand on their own — `ı`,
///   `ß`, `ø`, `ά`, `ё` — are not; `SearchConfig.foldings` handles those on
///   the query side. See `SearchFolding`.
library;

export 'src/config.dart';
export 'src/exceptions.dart';
export 'src/models/search_document.dart';
export 'src/models/index_state.dart';
export 'src/models/index_stats.dart';
export 'src/models/search_dependency.dart';
export 'src/models/search_folding.dart';
export 'src/models/search_query.dart';
export 'src/models/search_results.dart';
export 'src/models/searchable.dart';
export 'src/models/stuck_document.dart';
export 'src/models/searchable_table.dart';
export 'src/search_database.dart';
export 'src/search_engine.dart';
export 'src/search_events.dart';
export 'src/tables/search_lookup.dart';
export 'src/tables/search_queue.dart';
export 'src/tables/search_state.dart';
export 'src/transport/drift_fts_search_transport.dart';
export 'src/transport/search_transport.dart';
