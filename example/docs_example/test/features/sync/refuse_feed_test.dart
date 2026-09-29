import 'dart:async';
import 'dart:convert';

import 'package:docs_example/features/lab/data/lab_actions.dart';
import 'package:docs_example/features/session/data/auth_client.dart';
import 'package:docs_example/features/session/data/authorized_client.dart';
import 'package:docs_example/features/session/data/user_credentials.dart';
import 'package:docs_example/features/sync/cubit/live_updates.dart';
import 'package:docs_example/features/sync/cubit/network_switch.dart';
import 'package:docs_example/features/sync/data/session_sync.dart';
import 'package:docs_example/features/sync/data/sync_settings.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../helpers/fake_backend.dart';
import '../../helpers/fake_feed_channel.dart';
import '../../helpers/sync_harness.dart';
import '../../helpers/test_database.dart';

/// QA round 3's N12 — round 2's F4 made visible: the Lab's "Refuse the
/// live feed" (experiment 02) arms `POST /simulate/refuse_feed` and drops
/// the feed. The feed connects again, the server refuses the handshake
/// with `4401` — the token is still good for everything else, so nothing
/// but the feed's reading of the refusal can notice it — and the app signs
/// in again and connects at once, and the sync log says each step. The
/// session's own sync, credentials and feed, as `Session.open` builds them.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('refused, the feed signs in again and connects at once, with the '
      'renewed token; the sync log says so, step by step', () async {
    final backend = FakeBackend();
    final db = createTestDatabase();
    addTearDown(db.close);
    final auth = AuthClient(backendUrl: backendUrl, client: backend.client);
    final credentials = UserCredentials(userId: 'alice', auth: auth);
    expect(await credentials.renew(), isTrue);

    // The backend's `/ws`: a token it knows, unless the refusal is armed.
    final sockets = <FakeFeedChannel>[];
    final tokens = <String?>[];
    final opened = <DateTime>[];
    final sync = SessionSync(
      db: db,
      backendUrl: backendUrl,
      credentials: credentials,
      userId: 'alice',
      network: NetworkSwitch(),
      client: backend.client,
      settings: SyncSettings(db),
      device: 'A',
      connectLiveFeed: (url) {
        final token = url.queryParameters['token'];
        tokens.add(token);
        opened.add(DateTime.now());
        final socket = FakeFeedChannel();
        sockets.add(socket);
        final user = backend.tokens[token];
        scheduleMicrotask(() {
          if (user == null || backend.takeFeedRefusal(user)) {
            socket.refuse();
          } else {
            socket.emit(jsonEncode({'type': 'hello', 'clients': 1}));
          }
        });
        return socket;
      },
    );
    addTearDown(sync.close);
    await sync.start();
    await until(() => sync.live.value.state == LiveUpdatesState.connected);
    final lines = <String>[];
    final following = sync.log.state.subscribe((entries) {
      lines
        ..clear()
        ..addAll([for (final entry in entries) entry.message]);
    });
    addTearDown(following);

    // The Lab's button: the hook, through the session's own client, then
    // the feed dropped.
    final lab = LabActions(
      backendUrl: backendUrl,
      user: 'alice',
      client: AuthorizedClient(
        credentials,
        backendUrl: backendUrl,
        inner: backend.client,
      ),
    );
    await lab.refuseFeed();
    expect(backend.armed['alice']?['refuse_feed'], {'handshakes': 1});
    sync.live.dropConnection();

    await until(
      () =>
          sockets.length == 3 &&
          sync.live.value.state == LiveUpdatesState.connected,
      timeout: const Duration(seconds: 10),
    );
    expect(tokens[1], tokens[0], reason: 'the refused handshake: the token');
    expect(tokens[2], isNot(tokens[1]), reason: 'signed in again');
    expect(backend.tokens[tokens[2]], 'alice');
    expect(
      opened[2].difference(opened[1]),
      lessThan(const Duration(milliseconds: 500)),
      reason: 'at once, not after the backoff',
    );
    expect(backend.armed['alice']?['refuse_feed'], isNull, reason: 'used up');
    expect(
      lines,
      containsAllInOrder([
        startsWith('Live updates: the server refused the sign-in'),
        'Live updates: the sign-in expired — signing in again',
        'Live updates connected (1 app(s) online)',
      ]),
    );
  }, timeout: const Timeout(Duration(seconds: 30)));
}
