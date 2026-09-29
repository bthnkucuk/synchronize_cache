import 'package:drift/drift.dart';
import 'package:search_engine/search_engine.dart';

/// The app's log: one row per line talker wrote — what `/logs` lists,
/// filters and searches.
///
/// The last `LogStore.defaultKeep` lines are kept, by [time]; the store
/// prunes the rest in the transaction that writes the new ones. The rows
/// belong to nobody: the device's search engine indexes them once, under
/// the shared scope, as the kind `logs` — the level and the type as the
/// title, the head of the message as the description, and the message
/// with its error and stack trace as the content (`LogStore.searchTable`).
///
/// The index is created `IF NOT EXISTS`, as every other statement of the
/// device's schema: creating the schema again over one that is already
/// there completes it instead of failing (QA round 5's N36 — see
/// `DeviceDatabase.migration`).
@DataClassName('LogEntry')
@TableIndex.sql('CREATE INDEX IF NOT EXISTS idx_logs_time ON logs (time)')
class Logs extends Table with Searchable {
  /// A UUID v7: unique, and in the order the lines were written. The id of
  /// the entry's document in the search index, and its URL: `/logs/<id>`.
  TextColumn get id => text()();

  /// When talker wrote the line.
  DateTimeColumn get time => dateTime()();

  /// The line's `LogLevel`, by name: critical, error, warning, info, debug,
  /// verbose.
  TextColumn get level => text()();

  /// What the line is about — talker's key: the app's own topics (route,
  /// docs, search, session, sync, state) and talker's for the lines it
  /// makes itself (error, exception, info…). The source of the line, for
  /// this app: every topic is one.
  TextColumn get type => text()();

  /// What happened.
  TextColumn get message => text()();

  /// The error or exception that came with it.
  TextColumn get error => text().nullable()();

  /// Where it came from.
  TextColumn get stackTrace => text().nullable()();

  /// `<level>/<type>` — `error/sync`: the line's one scope in the search
  /// index. A document has a single scope, and the screen filters by two
  /// things at once: the chips it picks are the product of the levels and
  /// the types picked (`SearchQuery.scopes`, any of them), which is exactly
  /// "one of these levels and one of these types".
  TextColumn get scope => text()();

  @override
  Set<Column> get primaryKey => {id};

  @override
  String get searchKind => 'logs';

  /// Nobody's: indexed once per device, under the shared scope.
  @override
  String? get searchUserColumn => null;

  /// A line is dated by when it was written; a search ordered by recency
  /// is ordered by it.
  @override
  String? get searchUpdatedAtColumn => 'time';

  @override
  SearchText get searchText => SearchText(scope: scope);
}
