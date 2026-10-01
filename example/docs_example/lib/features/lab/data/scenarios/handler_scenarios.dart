import 'dart:async';
import 'dart:convert';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:docs_example/core/app_away.dart';
import 'package:docs_example/core/demo_connectivity.dart';
import 'package:docs_example/database/database.dart';
import 'package:docs_example/design/design.dart' show counted;
import 'package:docs_example/features/lab/data/lab_actions.dart';
import 'package:docs_example/features/lab/data/scenarios/scenario.dart';
import 'package:docs_example/features/lab/data/scenarios/user_lab.dart';
import 'package:docs_example/features/session/data/auth_client.dart';
import 'package:docs_example/features/session/data/user_credentials.dart';
import 'package:docs_example/features/sync/cubit/network_switch.dart';
import 'package:docs_example/features/sync/cubit/sync_service.dart';
import 'package:docs_example/features/sync/data/session_sync.dart';
import 'package:docs_example/features/sync/model/auto_sync.dart';
import 'package:docs_example/features/sync_log/model/run_story.dart';
import 'package:docs_example/features/sync_log/model/sync_run.dart';
import 'package:sync_socket_wake_listener/sync_socket_wake_listener.dart'
    show WakeLinkState;
import 'package:uuid/uuid.dart';

const _uuid = Uuid();

/// The wake listener through the demo's own sync — cases L4 and L5 of
/// `docs/cases.md` (its two handlers) and L6 (its socket.io channel), in
/// the Sync lab's list.
///
/// Each runs a session's sync as `Session.open` builds it (`SessionSync`):
/// the run's made-up user on the list's scratch database, device
/// `SCENARIO`, `/ws` off — so what brings another device's change is the
/// catch-up alone, or socket.io — and nothing remembered. The app's own
/// sessions hear the same binding and the same network, and catch up as
/// well.
final List<Scenario> wakeListenerScenarios = [
  const Scenario(
    id: 'L4',
    title: 'Back on screen, the app catches up',
    expectation:
        'Taken off screen through the binding (inactive, hidden), the '
        "session's automatic sync waits; another device writes a todo "
        'meanwhile; back on screen (inactive, resumed), one sync named "Back '
        'on screen" brings it — at least 1 received, the row in the table — '
        'and the automatic sync starts again. A glance away (inactive, and '
        'back) syncs nothing.',
    run: _backOnScreen,
  ),
  const Scenario(
    id: 'L5',
    title: 'The network is back, the app catches up',
    expectation:
        "The demo's network says it dropped; another device writes a todo "
        'meanwhile; back, one sync named "The network is back" brings it — at '
        'least 1 received, the row in the table. A change of network with no '
        'loss before it (Wi-Fi to mobile data, and back) syncs nothing.',
    run: _networkBack,
  ),
  const Scenario(
    id: 'L6',
    title: 'The readings, woken over socket.io',
    expectation:
        "The session follows the backend's socket.io feed for the readings, "
        "/ws off. Its first sign-in is refused (/simulate/refuse_feed, as an "
        'expired one is): it signs in again and is connected at once — one '
        'refusal, one renewal. Then another device writes a reading: one pull '
        'named "Live update (socket.io)" brings it — at least 1 received, the '
        'row in the table.',
    run: _overSocketIo,
  ),
];

/// How long a scenario waits to see that nothing started.
const _settle = Duration(milliseconds: 300);

// ---------------------------------------------------------------------------
// L4
// ---------------------------------------------------------------------------

Future<ScenarioOutcome> _backOnScreen(ScenarioContext ctx) async {
  final session = await _ScratchSession.open(ctx, followLifecycle: true);
  try {
    final service = session.sync.service;
    await service.setAutoSync(
      const AutoSyncSettings(enabled: true, interval: Duration(minutes: 1)),
    );
    final timer = service.value.autoSyncStartedAt;

    await glanceAway();
    await Future<void>.delayed(_settle);
    final glance = session.calls.length;
    final timerKept = service.value.autoSyncStartedAt == timer;

    final id = 'L4-${_uuid.v4()}';
    DateTime? countdownWhileAway;
    await whileAway(() async {
      countdownWhileAway = service.value.autoSyncStartedAt;
      await _writeElsewhere(ctx, id, 'Written while the app was away');
    });
    final run = await session.runOf(SyncService.backOnScreenRun);
    final restarted = await _eventually(
      () => service.value.autoSyncStartedAt != null,
    );
    final row = await _todo(ctx, id);

    final evidence =
        'A glance away (inactive, and back): ${counted(glance, 'sync')}, the '
        "automatic sync's timer ${timerKept ? 'kept' : 'not kept'}. Away "
        '(inactive, hidden) another device wrote a todo, and the automatic '
        'sync ${countdownWhileAway == null ? 'waited' : 'still counted down'}. '
        'Back (inactive, resumed): ${_describe(run, SyncService.backOnScreenRun)}; '
        'the todo is ${row == null ? 'not here' : 'here'}; the automatic sync '
        '${restarted ? 'started again' : 'did not start again'}.';
    final passed =
        glance == 0 &&
        timerKept &&
        countdownWhileAway == null &&
        _caughtUp(run) &&
        row != null &&
        restarted;
    return passed
        ? ScenarioOutcome.pass(evidence)
        : ScenarioOutcome.fail(
            'Back on screen did not catch up as the handler says, or a glance '
            'away cost a sync. $evidence',
          );
  } finally {
    await session.close();
  }
}

// ---------------------------------------------------------------------------
// L5
// ---------------------------------------------------------------------------

Future<ScenarioOutcome> _networkBack(ScenarioContext ctx) async {
  final network = DemoConnectivity.installed;
  if (network == null) {
    return const ScenarioOutcome.fail(
      "The demo's network is not installed: bootstrap installs it over the "
      "platform's (DemoConnectivity.install), a test over a platform of its "
      'own — without it nothing could say the network dropped.',
    );
  }
  final now = await network.checkConnectivity();
  if (!now.any((result) => result != ConnectivityResult.none)) {
    return const ScenarioOutcome.fail(
      'The platform says there is no network: the network cannot come back '
      'while it is not there.',
    );
  }
  final session = await _ScratchSession.open(ctx, followNetwork: true);
  try {
    network.pretend(const [ConnectivityResult.mobile]);
    await Future<void>.delayed(_settle);
    await network.pretendBack();
    await Future<void>.delayed(_settle);
    final noLoss = session.calls.length;

    final id = 'L5-${_uuid.v4()}';
    await network.whileOffline(
      () => _writeElsewhere(ctx, id, 'Written while the network was down'),
    );
    final run = await session.runOf(SyncService.networkBackRun);
    final row = await _todo(ctx, id);

    final evidence =
        'A change of network with no loss before it (Wi-Fi to mobile data, '
        'and back): ${counted(noLoss, 'sync')}. Dropped (none), another device '
        'wrote a todo; back (${[for (final result in now) result.name].join(', ')}): '
        '${_describe(run, SyncService.networkBackRun)}; the todo is '
        '${row == null ? 'not here' : 'here'}.';
    final passed = noLoss == 0 && _caughtUp(run) && row != null;
    return passed
        ? ScenarioOutcome.pass(evidence)
        : ScenarioOutcome.fail(
            'The network back did not catch up as the handler says, or a '
            'change without a loss cost a sync. $evidence',
          );
  } finally {
    await session.close();
  }
}

// ---------------------------------------------------------------------------
// L6
// ---------------------------------------------------------------------------

Future<ScenarioOutcome> _overSocketIo(ScenarioContext ctx) async {
  // The feed's first sign-in is refused, as an expired one is (P28's shape).
  final armed = await ctx.post(
    Uri.parse('${ctx.backendUrl}/simulate/refuse_feed'),
    headers: {...ctx.authorization, 'Content-Type': 'application/json'},
    body: jsonEncode({'handshakes': 1}),
  );
  if (armed.statusCode >= 300) {
    throw StateError(
      '/simulate/refuse_feed failed: ${armed.statusCode} ${armed.body}',
    );
  }
  final session = await _ScratchSession.open(ctx, socketIo: true);
  final id = 'L6-${_uuid.v4()}';
  try {
    final service = session.sync.service;
    final feed = service.socketIo!;
    // Connected — after the refusal — and caught up: the catch-up after
    // connecting is one pull over socket.io of its own.
    final connected = await _eventually(
      () =>
          feed.link.value.state == WakeLinkState.connected &&
          service.value.lastSync?.what == SyncService.socketIoCatchUpRun &&
          !service.value.isSyncing,
    );
    final lines = [for (final entry in session.sync.log.value) entry.message];
    final refusals = lines.where(
      (line) => line.startsWith(
        'Live updates (socket.io): the server refused the sign-in',
      ),
    );
    final renewals = lines.where(
      (line) => line.startsWith(
        'Live updates (socket.io): the sign-in expired — signing in again',
      ),
    );
    final renewed =
        session.credentials.token != null &&
        session.credentials.token != ctx.token;

    await _readingElsewhere(ctx, id);
    final run = await session.runOf(SyncService.socketIoUpdateRun);
    final row = await (ctx.db.select(
      ctx.db.readings,
    )..where((r) => r.id.equals(id))).getSingleOrNull();

    final evidence =
        'The first sign-in over socket.io: refused ${counted(refusals.length, 'time')}, '
        'signed in again ${counted(renewals.length, 'time')}'
        '${renewed ? ' (a new token)' : ''}, '
        '${connected ? 'connected and caught up' : 'not connected and caught up in time'}. '
        'Another device wrote a reading, /ws off: '
        '${_describe(run, SyncService.socketIoUpdateRun)}; the reading is '
        '${row == null ? 'not here' : 'here, from ${row.deviceId}'}.';
    final passed =
        connected &&
        refusals.length == 1 &&
        renewals.length == 1 &&
        renewed &&
        _caughtUp(run) &&
        row != null;
    return passed
        ? ScenarioOutcome.pass(evidence)
        : ScenarioOutcome.fail(
            'The readings were not woken over socket.io as the listener '
            'says, or its refused sign-in was not renewed once. $evidence',
          );
  } finally {
    await session.close();
    await (ctx.db.delete(ctx.db.readings)..where((r) => r.id.equals(id))).go();
  }
}

// ---------------------------------------------------------------------------
// Helpers
// ---------------------------------------------------------------------------

/// Whether [run] is a catch-up that ended well and brought something.
bool _caughtUp(SyncRun? run) =>
    run != null && !run.failed && run.counts.news >= 1;

/// [run] in the sync log's words: `"Back on screen" — 0 sent · 1 received …`.
String _describe(SyncRun? run, String what) => run == null
    ? 'no run named "$what"'
    : '"${runTitle(run)}" — ${runCounts(run)}'
          '${run.failed ? ', failed: ${run.error}' : ''}';

/// Another device of the run's user — the Lab's, `LAB` — writes a todo
/// [id] on the server.
Future<void> _writeElsewhere(
  ScenarioContext ctx,
  String id,
  String title,
) async {
  final response = await ctx.put(
    Uri.parse('${ctx.backendUrl}/todos/$id'),
    headers: {
      ...ctx.authorization,
      'Content-Type': 'application/json',
      'X-Device-Id': LabActions.device,
    },
    body: jsonEncode({
      'id': id,
      'title': title,
      'completed': false,
      'priority': 3,
    }),
  );
  if (response.statusCode >= 300) {
    throw StateError(
      'PUT /todos/$id failed: ${response.statusCode} ${response.body}',
    );
  }
}

/// Another device of the run's user — the Lab's, `LAB` — writes a reading
/// [id] on the server.
Future<void> _readingElsewhere(ScenarioContext ctx, String id) async {
  final response = await ctx.put(
    Uri.parse('${ctx.backendUrl}/readings/$id'),
    headers: {
      ...ctx.authorization,
      'Content-Type': 'application/json',
      'X-Device-Id': LabActions.device,
    },
    body: jsonEncode({
      'id': id,
      'sensor': 'thermometer',
      'value': 21.5,
      'taken_at': DateTime.now().toUtc().toIso8601String(),
    }),
  );
  if (response.statusCode >= 300) {
    throw StateError(
      'PUT /readings/$id failed: ${response.statusCode} ${response.body}',
    );
  }
}

/// The todo [id] on the scratch database, or `null`.
Future<Todo?> _todo(ScenarioContext ctx, String id) => (ctx.db.select(
  ctx.db.todos,
)..where((t) => t.id.equals(id))).getSingleOrNull();

/// Whether [condition] holds within [timeout], looked at every 20 ms.
Future<bool> _eventually(
  bool Function() condition, {
  Duration timeout = const Duration(seconds: 20),
}) async {
  final deadline = DateTime.now().add(timeout);
  while (!condition()) {
    if (DateTime.now().isAfter(deadline)) return false;
    await Future<void>.delayed(const Duration(milliseconds: 20));
  }
  return true;
}

/// The scenario's session: the sync `Session.open` builds — `SessionSync` —
/// of the run's user on the list's scratch database, device `SCENARIO`,
/// `/ws` off, nothing remembered, following the app's lifecycle, the
/// network or the backend's socket.io feed as asked; started after the
/// first sync of the database (a full resync), with the runs an earlier run
/// left forgotten.
final class _ScratchSession {
  new _(this.sync, this.credentials, this._runToken, this._network, this._auth);

  static Future<_ScratchSession> open(
    ScenarioContext ctx, {
    bool followLifecycle = false,
    bool followNetwork = false,
    bool socketIo = false,
  }) async {
    final backendUrl = Uri.parse(ctx.backendUrl);
    final auth = AuthClient(backendUrl: backendUrl, client: ctx.client);
    final network = NetworkSwitch();
    final credentials = UserCredentials(
      userId: ctx.user,
      auth: auth,
      token: ctx.token,
    );
    final sync = SessionSync(
      db: ctx.db,
      backendUrl: backendUrl,
      credentials: credentials,
      userId: ctx.user,
      network: network,
      client: ctx.client,
      liveUpdates: false,
      device: UserLab.deviceId,
      followLifecycle: followLifecycle,
      connectivity: followNetwork ? Connectivity() : null,
      socketIoUpdates: socketIo,
    );
    final session = _ScratchSession._(
      sync,
      credentials,
      ctx.token,
      network,
      auth,
    );
    try {
      await sync.start();
      await sync.service.sync(announce: false);
      await sync.runs.load();
      await sync.runs.clear();
    } on Object {
      await session.close();
      rethrow;
    }
    session._following = sync.service.calls.listen((note) {
      if (!note.ended) session.calls.add(note.what);
    });
    return session;
  }

  final SessionSync sync;

  /// The session's sign-in: the run's token, or one it was renewed with.
  final UserCredentials credentials;
  final String _runToken;
  final NetworkSwitch _network;
  final AuthClient _auth;
  StreamSubscription<SyncCallNote>? _following;

  /// The service's calls since the session was opened, by name, as they
  /// started.
  final List<String> calls = [];

  /// The finished run of the sync log named [what], once there is one;
  /// `null` when none came in time.
  Future<SyncRun?> runOf(String what) async {
    SyncRun? found;
    await _eventually(() {
      sync.runs.flush();
      found = sync.runs.value.runs
          .where((run) => run.what == what && !run.running)
          .firstOrNull;
      return found != null;
    });
    return found;
  }

  /// Closes the sync — the runs it left on the scratch database go — and
  /// what it was opened with. A token the session was renewed with is
  /// signed out: the run's own goes with the run.
  Future<void> close() async {
    await _following?.cancel();
    try {
      await sync.runs.clear();
    } finally {
      await sync.close();
      if (credentials.token != _runToken) {
        try {
          await credentials.signOut();
        } on Object {
          // Gone with the server's memory.
        }
      }
      await _network.close();
      _auth.close();
    }
  }
}
