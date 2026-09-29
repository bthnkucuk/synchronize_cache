/// The app's one log.
///
/// Every service writes here — the docs index, the search, the session, the
/// sync engine and its live feed — and so does every route change and every
/// failing cubit. Talker prints it to the console, and hands every line to
/// the log's store (`LogStoreObserver`): the `logs` table of the device's
/// database, indexed by the device's search engine, which `/logs` searches
/// and filters — so what the app did is one tap away on any device, a phone
/// included.
///
/// The log is the [Talker] registered in `DI` (`setupTalker` builds it in
/// `bootstrap`). Like ire's `LoggerMixin`, [log] writes nothing when none is
/// registered — a unit test that does not ask for the log.
library;

import 'package:get_it/get_it.dart';
import 'package:talker/talker.dart';
import 'package:zenrouter/zenrouter.dart';

export 'package:talker/talker.dart' show LogLevel, Talker, TalkerData;

/// What a line of the log is about: its key — the entry's type — which
/// `/logs` filters by.
enum LogTopic {
  /// A URL the app went to, and how the browser history took it.
  route(TalkerKey.route),

  /// The pages: the manifest, a page read, a page written to the index.
  docs('docs'),

  /// The search engine: indexing passes, failures, searches.
  search('search'),

  /// Who is signed in, and the switch between users.
  session('session'),

  /// The sync engine and its live feed.
  sync('sync'),

  /// A state container: created, failed, closed.
  state('state');

  const new(this.key);

  /// The talker key of this topic's lines.
  final String key;
}

/// Writes [message] under [topic] to the app's log.
void log(
  LogTopic topic,
  String message, {
  LogLevel level = LogLevel.info,
  Object? error,
  StackTrace? stackTrace,
}) {
  final locator = GetIt.instance;
  if (!locator.isRegistered<Talker>()) return;
  writeLog(
    locator<Talker>(),
    topic,
    message,
    level: level,
    error: error,
    stackTrace: stackTrace,
  );
}

/// Writes [message] under [topic] to [talker].
void writeLog(
  Talker talker,
  LogTopic topic,
  String message, {
  LogLevel level = LogLevel.info,
  Object? error,
  StackTrace? stackTrace,
}) => talker.logCustom(
  TalkerLog(
    message,
    key: topic.key,
    title: topic.name,
    logLevel: level,
    // Talker keeps an `Error` apart from any other thrown object.
    error: error is Error ? error : null,
    exception: error is Error ? null : error,
    stackTrace: stackTrace,
  ),
);

/// Writes each navigation [coordinator] commits, once: where the app went,
/// and whether the browser got a new history entry, replaced one or
/// travelled through them.
///
/// A URL that changes in place — the same path, the entry replaced — is
/// typing in a search field or reading down a page, not a navigation: a
/// line per keystroke would bury the log, and the log's own search would
/// find the URL of every search typed into it. What the coordinator
/// notifies for that is no navigation — the devtools shown — writes
/// nothing.
void logNavigations(Coordinator coordinator) {
  int? logged;
  coordinator.addListener(() {
    final commit = coordinator.lastNavigationCommit;
    if (commit == null || commit.revision == logged) return;
    logged = commit.revision;
    final inPlace =
        commit.historyIntent == NavigationHistoryIntent.replace &&
        commit.previousUri.path == commit.currentUri.path;
    if (!commit.uriChanged || inPlace) return;
    log(
      LogTopic.route,
      '${commit.previousUri} → ${commit.currentUri} '
      '(${commit.historyIntent.name})',
    );
  });
}
