import 'package:docs_example/database/database.dart';
import 'package:docs_example/features/session/data/auth_client.dart';
import 'package:drift/drift.dart' show QueryInterceptor;
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:uuid/uuid.dart';

const _uuid = Uuid();

/// Opens a database of a scenario's own, [name], that [interceptor] sees
/// every statement of: [AppDatabase.open], or a test's in memory.
typedef ScenarioDatabaseOpener = AppDatabase Function({
  required String name,
  QueryInterceptor? interceptor,
});

/// Result of running one [Scenario].
@immutable
class ScenarioOutcome {
  const new pass(this.details) : passed = true;

  const new fail(this.details) : passed = false;

  final bool passed;

  /// Human-readable evidence: what was observed and why it passes or fails.
  final String details;
}

/// Everything a scenario needs: a scratch database that is wiped before every
/// run, the URL of the demo backend, and whom to run as — a user made up for
/// the run, see [ScenarioRunner].
@immutable
class ScenarioContext {
  const new({
    required this.db,
    required this.backendUrl,
    required this.user,
    required this.token,
    this.client,
    this._openDatabase,
  });

  final AppDatabase db;
  final String backendUrl;

  /// See [openDatabase]; `null` for the platform's.
  final ScenarioDatabaseOpener? _openDatabase;

  /// A database of the scenario's own besides [db], [name] — seen by
  /// [interceptor], which is how a probe (`P…`) counts transactions and
  /// reads query plans. Where the platform keeps databases, or where the
  /// runner's opener puts it: a test's, in memory. The scenario closes it.
  AppDatabase openDatabase(String name, {QueryInterceptor? interceptor}) =>
      (_openDatabase ?? AppDatabase.open)(name: name, interceptor: interceptor);

  /// What the scenario's requests go through — a test's backend in memory;
  /// `null` for a client of each scenario's own. Not closed by a scenario.
  final http.Client? client;

  /// The user the scenario runs as: `scenario-` and six hex digits, signed
  /// in for this run alone.
  final String user;

  /// The scenario's own token for [user], signed in for the run — not the
  /// app's, so a scenario can sign it out without signing the app out.
  final String token;

  /// The `Authorization` header of a request the scenario makes by hand.
  Map<String, String> get authorization => {'Authorization': 'Bearer $token'};

  /// The token for `RestTransport(token: …)`, which asks before every
  /// request.
  Future<String> bearer() async => 'Bearer $token';
}

/// A request a scenario makes by hand: through the context's client when it
/// has one, otherwise through a client made for it alone.
extension ScenarioRequests on ScenarioContext {
  Future<http.Response> get(Uri url, {Map<String, String>? headers}) =>
      client?.get(url, headers: headers) ?? http.get(url, headers: headers);

  Future<http.Response> post(
    Uri url, {
    Map<String, String>? headers,
    Object? body,
  }) =>
      client?.post(url, headers: headers, body: body) ??
      http.post(url, headers: headers, body: body);

  Future<http.Response> put(
    Uri url, {
    Map<String, String>? headers,
    Object? body,
  }) =>
      client?.put(url, headers: headers, body: body) ??
      http.put(url, headers: headers, body: body);

  Future<http.Response> delete(Uri url, {Map<String, String>? headers}) =>
      client?.delete(url, headers: headers) ??
      http.delete(url, headers: headers);
}

typedef ScenarioBody = Future<ScenarioOutcome> Function(
  ScenarioContext context,
);

/// A reproducible check of one sync behaviour, runnable from the UI.
///
/// Every scenario states the behaviour users rely on and then exercises the
/// real sync stack to see whether it holds.
@immutable
class Scenario {
  const new({
    required this.id,
    required this.title,
    required this.expectation,
    required this.run,
  });

  /// Stable identifier, e.g. `K1-2`, matching `REVIEW_FINDINGS.md`.
  final String id;

  final String title;

  /// The behaviour that must hold for the scenario to pass.
  final String expectation;

  final ScenarioBody run;
}

/// Runs scenarios the way the scenario screens do: each one as a user made
/// up for it, never as whoever is signed in.
///
/// A scenario writes to the server — it creates, edits and deletes, and arms
/// the `/simulate/*` hooks — and a pull or a live update carries each of
/// those writes to every device of the user it ran as. Run as the signed-in
/// user, the sync scenarios once took a user's list from 4 todos to 38. So
/// every run signs in a user of its own: `scenario-` and six random hex
/// digits, its own `POST /auth/login`, its own token, on the scratch
/// database [wipe] empties first. Nothing of the signed-in user changes,
/// on this device or on the server, and no two runs share a record or an
/// armed hook. Afterwards the run's records go (`POST /reset` as that user)
/// and so does its token: nobody will sign in as that user again.
final class ScenarioRunner {
  /// [auth] signs the made-up users in and out; without one the runner
  /// makes its own over [client], and [close] closes it. [client] is what
  /// the runs' requests go through; `null` for clients of their own.
  ///
  /// [openDatabase] opens the databases a scenario asks for besides [db]
  /// ([ScenarioContext.openDatabase]); `null` for the platform's.
  new({
    required this.db,
    required this.backendUrl,
    required this.wipe,
    AuthClient? auth,
    this.client,
    this._openDatabase,
  }) : _auth =
           auth ??
           AuthClient(backendUrl: Uri.parse(backendUrl), client: client),
       _ownsAuth = auth == null;

  /// What every run's requests go through — a test's backend in memory;
  /// `null` for clients of their own.
  final http.Client? client;

  /// The scratch database every run starts from.
  final AppDatabase db;
  final String backendUrl;

  /// Empties [db] before a run; which tables that is depends on the list.
  final Future<void> Function(AppDatabase db) wipe;

  final ScenarioDatabaseOpener? _openDatabase;

  final AuthClient _auth;
  final bool _ownsAuth;

  /// Whom the run under way — or the last one — ran as.
  String? get user => _user;
  String? _user;

  /// Runs [scenario] as a user nobody has used before, and clears what the
  /// run left on the server afterwards. A scenario that throws fails, with
  /// the error.
  Future<ScenarioOutcome> run(Scenario scenario) async {
    final user = _user = 'scenario-${_uuid.v4().substring(0, 6)}';
    String? token;
    try {
      token = await _auth.login(user);
      await wipe(db);
      return legible(
        await scenario.run(
          ScenarioContext(
            db: db,
            backendUrl: backendUrl,
            user: user,
            token: token,
            client: client,
            openDatabase: _openDatabase,
          ),
        ),
      );
    } catch (error) {
      return legible(ScenarioOutcome.fail('Scenario crashed: $error'));
    } finally {
      if (token != null) await _cleanUp(token);
    }
  }

  /// [outcome], unless its evidence names something by a name the release
  /// build does not keep — a type's (`minified:a3o`), an object's without
  /// words of its own (`Instance of '…'`): then it fails, and says so. The
  /// evidence is what a reader of the list reads, in the release build
  /// (QA round 4, N28: SR-1 named the failure it saw by its type).
  static ScenarioOutcome legible(ScenarioOutcome outcome) {
    final unread = _unread.firstMatch(outcome.details);
    if (unread == null) return outcome;
    return ScenarioOutcome.fail(
      'The evidence names something as the release build cannot say it '
      '(“${unread[0]}”) — a type or an object, not in words: '
      '${outcome.details}',
    );
  }

  static final _unread = RegExp(r"minified:[\w$]+|Instance of '[^']*'");

  /// The run's records, attachments and armed hooks go, and its token with
  /// them. A scenario may have signed the token out already, and then the
  /// records stay — as unreachable as they would be anyway.
  Future<void> _cleanUp(String token) async {
    try {
      final reset = Uri.parse('$backendUrl/reset');
      final headers = {'Authorization': 'Bearer $token'};
      await (client?.post(reset, headers: headers) ??
          http.post(reset, headers: headers));
      await _auth.logout(token);
    } on Object {
      // Unreachable now: it all goes with the server's memory.
    }
  }

  void close() {
    if (_ownsAuth) _auth.close();
  }
}

/// Empties the scratch database before a run, and the extra device databases
/// the probes open: every table the sync list's scenarios and probes write
/// — todos, notes, tags, quotes, readings — and the sync tables. Tags, quotes
/// and readings were left out of the sync list's wipe, which only a database
/// that outlives a run showed: in a browser the scratch database persists,
/// and P38, which pulls 1,200 tags and counts the table whole, found 2,425
/// rows on the second run and 3,650 on the third (the web lab run of
/// 2026-10-03). The Dart VM's tests and a freshly installed device never
/// run twice on one database.
Future<void> wipeScratchDatabase(AppDatabase db) async {
  await db.delete(db.todos).go();
  await db.delete(db.notes).go();
  await db.delete(db.tags).go();
  await db.delete(db.quotes).go();
  await db.delete(db.readings).go();
  await db.customStatement('DELETE FROM sync_outbox');
  await db.customStatement('DELETE FROM sync_outbox_meta');
  await db.customStatement('DELETE FROM sync_cursors');
}
