import 'dart:convert';

import 'package:docs_example/core/message/message.dart';
import 'package:docs_example/database/database.dart' show AppDatabase;
import 'package:docs_example/features/lab/cubit/lab_cubit.dart';
import 'package:docs_example/features/lab/data/lab_actions.dart';
import 'package:docs_example/features/notes/data/note_repository.dart';
import 'package:docs_example/features/todos/data/todo_repository.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

import '../../helpers/fake_backend.dart';
import '../../helpers/fake_feed_channel.dart';
import '../../helpers/sync_harness.dart';
import '../../helpers/test_database.dart';

/// The conflict experiments need live updates off: on, the other device's
/// change is pulled within a second, and the edit here meets no conflict —
/// a reader following the card saw nothing happen (QA 2026-09-28 F15). The
/// cards say so, and so does what a button says next.
void main() {
  // The feed follows the app lifecycle.
  TestWidgetsFlutterBinding.ensureInitialized();

  late FakeBackend backend;
  late AppDatabase db;
  late TestSync harness;
  late LabCubit lab;
  late TodoRepository todos;

  setUp(() async {
    backend = FakeBackend();
    db = createTestDatabase();
    final authorization = await signIn(backend, 'alice');
    final sockets = <FakeFeedChannel>[];
    harness = TestSync(
      db,
      backend,
      authorization: authorization,
      connectLiveFeed: (_) {
        final socket = FakeFeedChannel();
        sockets.add(socket);
        return socket;
      },
    );
    todos = TodoRepository(db, harness.sync.todoTable, userId: 'alice');
    lab = LabCubit(
      actions: LabActions(
        backendUrl: backendUrl,
        user: 'alice',
        client: _Authorized(backend.client, authorization),
      ),
      sync: harness.sync,
      network: harness.sync.network,
      todos: todos,
      notes: NoteRepository(db, harness.sync.noteTable, userId: 'alice'),
    );
    await harness.sync.start();
    sockets.single.emit(jsonEncode({'type': 'hello', 'clients': 1}));
    await todos.create(title: 'Contested', priority: 1);
    await harness.sync.sync();
  });

  tearDown(() async {
    await lab.close();
    await harness.close();
    await db.close();
  });

  String? detail() => switch (lab.value.message) {
    final HasToastDetail message => message.detail,
    _ => null,
  };

  test('with live updates on, a conflict experiment says to switch them off '
      'first; off, it says what to do next', () async {
    expect(harness.sync.live.enabled, isTrue);
    await lab.editFirstTodoElsewhere();
    expect(detail(), contains('Switch them off in the sync panel first'));

    await harness.sync.setLiveUpdates(enabled: false);
    await lab.differentFieldsOnTwoDevices();
    expect(detail(), 'Press Send now.');
  });
}

/// The lab's client, with alice's token.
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
