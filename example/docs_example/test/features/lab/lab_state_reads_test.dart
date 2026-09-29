import 'dart:convert';

import 'package:docs_example/database/database.dart';
import 'package:docs_example/features/lab/cubit/lab_cubit.dart';
import 'package:docs_example/features/lab/data/lab_actions.dart';
import 'package:docs_example/features/notes/data/note_repository.dart';
import 'package:docs_example/features/todos/data/todo_repository.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

import '../../helpers/fake_backend.dart';
import '../../helpers/fake_feed_channel.dart';
import '../../helpers/sync_harness.dart';

/// QA round 3's N14: the Lab reads what the server has armed again after
/// every sync that finished — and read it nine times at once after a live
/// updates catch-up, one per kind (`GET /simulate/state` ×9). The catch-up
/// is one run now (N4); and syncs that finish in a burst are one read, and
/// at most one more after it, whatever their number.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late AppDatabase db;
  late FakeBackend backend;
  late TestSync harness;
  late LabCubit lab;
  late List<FakeFeedChannel> sockets;

  int stateReads() => backend.requests
      .where(
        (request) =>
            request.method == 'GET' && request.url.path == '/simulate/state',
      )
      .length;

  /// A few turns of the event loop: what a read the syncs asked for needs.
  Future<void> settle() async {
    for (var i = 0; i < 40; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
  }

  setUp(() async {
    db = AppDatabase(NativeDatabase.memory());
    backend = FakeBackend();
    final authorization = await signIn(backend, 'alice');
    sockets = [];
    harness = TestSync(
      db,
      backend,
      authorization: authorization,
      device: 'A',
      connectLiveFeed: (_) {
        final socket = FakeFeedChannel();
        sockets.add(socket);
        return socket;
      },
    );
    final sync = harness.sync;
    lab = LabCubit(
      actions: LabActions(
        backendUrl: backendUrl,
        user: 'alice',
        client: _Authorized(backend.client, authorization),
      ),
      sync: sync,
      network: sync.network,
      todos: TodoRepository(db, sync.todoTable, userId: 'alice'),
      notes: NoteRepository(db, sync.noteTable, userId: 'alice'),
    );
    // Not the first sync of the database, which is a full resync.
    await sync.sync();
    await sync.start();
    await settle();
  });

  tearDown(() async {
    await lab.close();
    await harness.close();
    await db.close();
  });

  Future<void> connect() async {
    sockets.single.emit(jsonEncode({'type': 'hello', 'clients': 1}));
    await until(
      () => harness.sync.value.lastSync?.what == 'Live updates connected',
    );
    await settle();
  }

  test('a live-updates catch-up is one read of what is armed', () async {
    backend.requests.clear();
    await connect();
    expect(stateReads(), 1);
  });

  test('syncs that finish in a burst — a live update of every kind at '
      'once — are one read, and at most one after it', () async {
    await connect();
    backend.requests.clear();
    for (final kind in harness.sync.kinds) {
      sockets.single.emit(
        jsonEncode({'type': 'changed', 'kind': kind, 'id': 'x-$kind'}),
      );
    }
    await until(
      () => harness.sync.kinds.every(
        (kind) => backend.requests.any(
          (request) => request.method == 'GET' && request.url.path == '/$kind',
        ),
      ),
    );
    await until(() => !harness.sync.value.isSyncing);
    await settle();
    expect(stateReads(), inInclusiveRange(1, 2));
  });
}

final class _Authorized extends http.BaseClient {
  new(this._inner, this._authorization);

  final http.Client _inner;
  final String _authorization;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) {
    request.headers['Authorization'] = _authorization;
    return _inner.send(request);
  }
}
