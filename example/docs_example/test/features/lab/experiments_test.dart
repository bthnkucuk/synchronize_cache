import 'dart:async';

import 'package:docs_example/design/design.dart';
import 'package:docs_example/features/lab/cubit/lab_cubit.dart';
import 'package:docs_example/features/lab/failures/lab_message.dart';
import 'package:docs_example/features/notes/model/note.dart';
import 'package:docs_example/features/session/data/session.dart';
import 'package:docs_example/features/sync/views/item_sync_sheet_view.dart';
import 'package:docs_example/features/todos/model/todo.dart';
import 'package:docs_example/features/todos/views/todos_view.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../helpers/demo_window.dart';
import '../../helpers/docs_bundle.dart';
import '../../helpers/test_app.dart';

/// The lab's experiments 02 to 09, each done the way its card says — the
/// lab's own buttons ([LabCubit]) against the backend's `/simulate/*` hooks
/// (the backend in memory) — and checked against what its card says you
/// should see, and what must not happen. Experiment 01 is the connection
/// switch (`lab_view_test`), and 05's todo half is there too.
///
/// QA 2026-09-28 ran 05 only; these are the other eight.
void main() {
  late DocsTestBundle bundle;
  setUpAll(() => bundle = DocsTestBundle.load());

  /// The demo on its Todos tab, signed in, with the lab's buttons — the
  /// cubit the lab tab builds.
  Future<(TestApp, Session, LabCubit)> open(WidgetTester tester) async {
    final app = TestApp(bundle: bundle, signedIn: 'alice');
    await app.pump(tester, location: '/app/todos');
    final session = app.session.value.session!;
    final lab = LabCubit(
      actions: session.labActions,
      sync: session.sync.service,
      network: session.sync.network,
      todos: session.todos,
      notes: session.notes,
    );
    return (app, session, lab);
  }

  Future<void> close(WidgetTester tester, TestApp app, LabCubit lab) async {
    await TestApp.drive(tester, lab.close());
    await TestApp.letToastsGo(tester);
    await app.close(tester);
  }

  Future<T> drive<T>(WidgetTester tester, TestApp app, Future<T> work) async {
    final value = await TestApp.drive(tester, work);
    await app.settleSync(tester);
    return value;
  }

  /// Send now, as the sync panel's button does; how it went is the state's.
  Future<void> sendNow(WidgetTester tester, TestApp app, Session session) =>
      drive(tester, app, session.sync.service.sendNow());

  /// A todo that is on the server too, as this device has it now.
  Future<Todo> synced(
    WidgetTester tester,
    TestApp app,
    Session session,
    String title,
  ) async {
    final todo = await drive(tester, app, session.todos.create(title: title));
    await drive(tester, app, session.sync.service.sync());
    final row = await TestApp.drive<Todo?>(
      tester,
      session.todos.getById(todo.id),
    );
    return row!;
  }

  Future<Todo> edit(
    WidgetTester tester,
    TestApp app,
    Session session,
    String id, {
    required String title,
  }) async {
    final current = await TestApp.drive(tester, session.todos.getById(id));
    return drive(tester, app, session.todos.update(current!, title: title));
  }

  /// Whether the row of [title] in the list wears the chip [chip].
  bool chipped(WidgetTester tester, String title, String chip) => find
      .descendant(
        of: find
            .ancestor(
              of: find.descendant(
                of: find.byType(TodosView),
                matching: find.text(title),
              ),
              matching: find.byType(AppListRow),
            )
            .first,
        matching: find.text(chip),
      )
      .evaluate()
      .isNotEmpty;

  Map<String, Object?>? armed(TestApp app, String hook) =>
      app.backend.armed['alice']?[hook];

  /// "What happens next?" for the todo [id], over the list — as a tap on
  /// its chip opens it.
  Future<void> openStory(WidgetTester tester, TestApp app, String id) async {
    unawaited(app.coordinator.push(ItemSyncSheetRoute(kind: 'todos', id: id)));
    await app.settle(tester);
  }

  Future<void> closeStory(WidgetTester tester, TestApp app) async {
    await TestApp.drive(tester, app.coordinator.tryPop());
    await app.settle(tester);
    await tester.pump(const Duration(seconds: 1));
  }

  for (final (number, status, reason) in [
    ('02', 401, 'Your sign-in has expired'),
    ('03', 503, 'The server is having trouble (HTTP 503)'),
  ]) {
    testWidgets('$number — writes failing with $status: the change waits to '
        'retry and says why, its attempts stay at 0, it never gets stuck, '
        'and it goes once the server lets it', (tester) async {
      final (app, session, lab) = await open(tester);
      final todo = await synced(tester, app, session, 'Pay rent');

      await drive(tester, app, lab.failWrites(status));
      expect(armed(app, 'fail_writes'), {'status': status, 'requests': 6});

      await edit(tester, app, session, todo.id, title: 'Pay rent today');
      await sendNow(tester, app, session);
      expect(chipped(tester, 'Pay rent today', 'Waiting to retry'), isTrue);
      await openStory(tester, app, todo.id);
      expect(find.textContaining(reason), findsWidgets);
      expect(find.text('attempts 0 of 5'), findsOneWidget);
      await closeStory(tester, app);

      for (var i = 0; i < 6 && armed(app, 'fail_writes') != null; i++) {
        await sendNow(tester, app, session);
        expect(chipped(tester, 'Pay rent today', 'Stuck'), isFalse);
      }
      await sendNow(tester, app, session);
      expect(
        app.backend.records['todos/${todo.id}']!['title'],
        'Pay rent today',
      );
      expect(chipped(tester, 'Pay rent today', 'Synced'), isTrue);

      await close(tester, app, lab);
    });
  }

  // QA 2026-09-28 F4, made visible by QA round 3's N12: "Refuse the live
  // feed" arms the backend's refusal of the feed's next handshake (4401)
  // and drops the feed; the REST side is untouched — the same token sends.
  // The feed's half, end to end: `test/features/sync/refuse_feed_test.dart`.
  testWidgets('02 — "Refuse the live feed": the server refuses the feed\'s '
      'next handshake, and nothing else: the next send goes with the same '
      'token', (tester) async {
    final (app, session, lab) = await open(tester);
    final todo = await synced(tester, app, session, 'Pay rent');
    final before = {...app.backend.tokens.keys};

    await drive(tester, app, lab.refuseFeed());
    expect(armed(app, 'refuse_feed'), {'handshakes': 1});
    expect(lab.value.message?.localized, contains('refuses the live feed'));

    await edit(tester, app, session, todo.id, title: 'Pay rent today');
    await sendNow(tester, app, session);
    expect(app.backend.records['todos/${todo.id}']!['title'], 'Pay rent today');
    expect(chipped(tester, 'Pay rent today', 'Synced'), isTrue);
    expect(app.backend.tokens.keys.toSet(), before, reason: 'no new sign-in');

    await close(tester, app, lab);
  });

  testWidgets('04 — the server rejects one item (422): after five attempts '
      'only it is stuck, with the server\'s words; the other one syncs', (
    tester,
  ) async {
    final (app, session, lab) = await open(tester);
    final poisoned = await synced(tester, app, session, 'A poisoned');
    final healthy = await synced(tester, app, session, 'B healthy');

    await drive(tester, app, lab.poisonFirstTodo());
    expect(armed(app, 'fail_writes'), containsPair('id', poisoned.id));
    expect(armed(app, 'fail_writes'), containsPair('status', 422));

    await edit(tester, app, session, poisoned.id, title: 'A poisoned, edited');
    await edit(tester, app, session, healthy.id, title: 'B healthy, edited');
    for (var i = 0; i < 5; i++) {
      await sendNow(tester, app, session);
    }

    expect(chipped(tester, 'A poisoned, edited', 'Stuck'), isTrue);
    expect(chipped(tester, 'B healthy, edited', 'Synced'), isTrue);
    expect(
      app.backend.records['todos/${healthy.id}']!['title'],
      'B healthy, edited',
    );
    expect(app.backend.records['todos/${poisoned.id}']!['title'], 'A poisoned');
    await openStory(tester, app, poisoned.id);
    expect(find.textContaining('422'), findsWidgets);
    await closeStory(tester, app);

    await close(tester, app, lab);
  });

  testWidgets('05 — a note edited on another device merges by itself: no '
      'question, both edits kept, and the sync log says which field came '
      'from where', (tester) async {
    final (app, session, lab) = await open(tester);
    final created = await drive(
      tester,
      app,
      session.notes.create(title: 'Shopping', body: 'milk'),
    );
    await drive(tester, app, session.sync.service.sync());

    await drive(tester, app, lab.editFirstNoteElsewhere());
    final Note current = (await TestApp.drive(
      tester,
      session.notes.getById(created.id),
    ))!;
    await drive(
      tester,
      app,
      session.notes.update(current, title: 'Shopping list'),
    );
    await sendNow(tester, app, session);

    expect(find.byType(AlertDialog), findsNothing);
    final server = app.backend.records['notes/${created.id}']!;
    expect(server['title'], 'Shopping list');
    expect(server['body'], startsWith('Added by another device'));
    expect(
      session.sync.log.value.map((line) => line.message),
      contains(contains('merged automatically')),
    );

    await close(tester, app, lab);
  });

  // QA round 3's N27: a device that kept its rows from before the server
  // started again (a restarted dev backend forgets everything) holds a
  // first todo that looks synced and that the server does not have. The
  // other device's edit met `404 {"error":"Todo not found"}`, and the toast
  // was the raw "Bad state: /simulate/prioritize failed: 404 …".
  testWidgets('05 — a first todo the server does not have says so, and what '
      'to do — not a raw 404', (tester) async {
    final (app, session, lab) = await open(tester);
    final todo = await synced(tester, app, session, 'Kept from before');
    // The server started again, and forgot it.
    app.backend.records.remove('todos/${todo.id}');

    await drive(tester, app, lab.editFirstTodoElsewhere());
    final message = lab.value.message;
    expect(message, isA<LabNeedsMessage>());
    expect(message!.localized, 'The server does not have “Kept from before”');
    expect(message.toString(), isNot(contains('Bad state')));
    expect((message as LabNeedsMessage).detail, contains('Send now'));

    await close(tester, app, lab);
  });

  testWidgets('06 — deleted on another device: Get changes takes it off '
      'this device, and the next sync does not bring it back', (tester) async {
    final (app, session, lab) = await open(tester);
    final todo = await synced(tester, app, session, 'Doomed');
    expect(find.text('Doomed'), findsOneWidget);

    await drive(tester, app, lab.deleteFirstTodoElsewhere());
    expect(app.backend.records['todos/${todo.id}']!['deleted_at'], isNotNull);

    await drive(tester, app, session.sync.service.getChanges());
    expect(find.text('Doomed'), findsNothing);
    await drive(tester, app, session.sync.service.sync());
    expect(find.text('Doomed'), findsNothing);
    expect(await TestApp.drive(tester, session.todos.getAll()), isEmpty);

    await close(tester, app, lab);
  });

  // The outbox folds an edit into the one that waits: two quick edits are
  // one change, sent as one request carrying the second.
  testWidgets('07 — two quick edits before a sync: they go out as one '
      'request, the second one stays, and nothing conflicts with '
      'itself', (tester) async {
    final (app, session, lab) = await open(tester);
    final todo = await synced(tester, app, session, 'Twice');
    app.backend.requests.clear();

    await drive(tester, app, lab.twoQuickEdits());

    final puts = [
      for (final request in app.backend.requests)
        if (request.method == 'PUT') request,
    ];
    expect(puts, hasLength(1));
    expect(app.backend.records['todos/${todo.id}']!['title'], 'Twice (2)');
    expect(session.sync.conflicts.hasConflicts, isFalse);
    expect(find.byType(AlertDialog), findsNothing);
    expect(chipped(tester, 'Twice (2)', 'Synced'), isTrue);

    await close(tester, app, lab);
  });

  testWidgets('08 — a slow server: the app stays usable while the request '
      'waits, and the sync finishes — it does not hang', (tester) async {
    final (app, session, lab) = await open(tester);
    app.backend.delaysForReal = true;
    await drive(tester, app, lab.delayNextRequest());
    expect(armed(app, 'delay'), containsPair('milliseconds', 6000));

    final sync = session.sync.service;
    final run = sync.sync(announce: false);
    await tester.pump(const Duration(milliseconds: 100));
    expect(sync.value.isSyncing, isTrue);

    // Meanwhile: another tab.
    await tester.tap(DemoWindowFinder.section('Notes'));
    await app.settle(tester);
    expect(app.location.path, '/app/notes');
    expect(sync.value.isSyncing, isTrue);

    // The server answers after six seconds, and the run ends.
    for (var i = 0; i < 8; i++) {
      await tester.pump(const Duration(seconds: 1));
      await TestApp.realTurn(tester);
    }
    await TestApp.drive(tester, run);
    await app.settleSync(tester);
    expect(sync.value.isSyncing, isFalse);
    expect(armed(app, 'delay'), isNull);

    await close(tester, app, lab);
  });

  testWidgets('09 — deleted here after another device edited it: Send now '
      'asks, and "Keep their version" keeps it on both sides', (tester) async {
    final (app, session, lab) = await open(tester);
    final todo = await synced(tester, app, session, 'Contested');

    await drive(tester, app, lab.deleteWhatWasEdited());
    expect(find.text('Contested'), findsNothing);

    // The run waits for the answer.
    final run = session.sync.service.sendNow();
    for (
      var i = 0;
      i < 20 && find.byType(AlertDialog).evaluate().isEmpty;
      i++
    ) {
      await tester.pump(const Duration(milliseconds: 50));
      await TestApp.realTurn(tester);
    }
    await app.settle(tester);
    expect(app.location.path, '/app/todos/${todo.id}/conflict');
    expect(find.text('Deleted here, changed elsewhere'), findsOneWidget);
    expect(find.text('Delete anyway'), findsOneWidget);

    await tester.tap(find.text('Keep their version'));
    await app.settle(tester);
    await TestApp.drive(tester, run);
    await app.settleSync(tester);

    final server = app.backend.records['todos/${todo.id}']!;
    expect(server['deleted_at'], isNull);
    expect(server['priority'], 1);
    expect(find.text('Contested'), findsOneWidget);

    await close(tester, app, lab);
  });

  // App review 2026-09-28 #8: the edge cases no card let a reader try.
  group('the edge cases', () {
    List<String> requestsFor(TestApp app, String id) => [
      for (final request in app.backend.requests)
        if (request.url.path.endsWith('/$id')) request.method,
    ];

    testWidgets('10 — offline, one todo made, edited and deleted: two '
        'operations wait — the creation carrying the edit, and the delete — '
        'and Send now sends them in that order', (tester) async {
      final (app, session, lab) = await open(tester);

      final id = await drive(tester, app, lab.createEditDeleteOffline());
      expect(session.sync.network.online, isFalse);
      final queued = await TestApp.drive(
        tester,
        session.sync.service
            .watchOutboxEntries(kinds: {'todos'}, ids: {id!})
            .first,
      );
      expect([for (final op in queued) op.operationType], ['upsert', 'delete']);
      expect(queued.first.isCreate, isTrue);

      // QA 2026-09-28 F13: its sheet said "Create — based on nothing" and,
      // right under it, "Delete — based on the server version of …".
      await openStory(tester, app, id);
      expect(
        find.text('based on nothing — the server has never seen this row'),
        findsOneWidget,
      );
      expect(find.textContaining('based on the server version'), findsNothing);
      expect(
        find.textContaining('based on the version the creation above makes'),
        findsOneWidget,
      );
      await closeStory(tester, app);

      lab.setOnline(online: true);
      await sendNow(tester, app, session);
      expect(requestsFor(app, id), ['PUT', 'DELETE']);
      expect(app.backend.records['todos/$id']!['title'], endsWith(', edited'));
      expect(app.backend.records['todos/$id']!['deleted_at'], isNotNull);

      await close(tester, app, lab);
    });

    testWidgets('11 — an edit of a todo another device deleted: Send now '
        'asks whether it comes back; a note comes back by itself', (
      tester,
    ) async {
      final (app, session, lab) = await open(tester);
      final todo = await synced(tester, app, session, 'Gone there');

      await drive(tester, app, lab.editWhatWasDeletedElsewhere());
      expect(app.backend.records['todos/${todo.id}']!['deleted_at'], isNotNull);
      unawaited(session.sync.service.sendNow());
      await app.settleSync(tester);
      await app.settle(tester);
      expect(find.text('Edited here, deleted elsewhere'), findsOneWidget);
      await tester.tap(find.text('Bring it back'));
      await app.settleSync(tester);
      final server = app.backend.records['todos/${todo.id}']!;
      expect(server['deleted_at'], isNull);
      expect(server['title'], 'Gone there (edited here)');
      await TestApp.letToastsGo(tester);

      final note = await drive(
        tester,
        app,
        session.notes.create(title: 'Gone there too', body: ''),
      );
      await drive(tester, app, session.sync.service.sync());
      await drive(tester, app, lab.editNoteWhatWasDeletedElsewhere());
      await sendNow(tester, app, session);
      expect(find.byType(AlertDialog), findsNothing);
      expect(app.backend.records['notes/${note.id}']!['deleted_at'], isNull);
      expect(
        session.sync.log.value.map((line) => line.message),
        contains(contains('the edit wins and the note comes back')),
      );

      await close(tester, app, lab);
    });

    testWidgets('12 — two devices, two fields: the other device\'s priority '
        'and this one\'s title meet in the question', (tester) async {
      final (app, session, lab) = await open(tester);
      final todo = await synced(tester, app, session, 'Two fields');

      await drive(tester, app, lab.differentFieldsOnTwoDevices());
      unawaited(session.sync.service.sendNow());
      await app.settleSync(tester);
      await app.settle(tester);

      expect(find.text('Changed here and elsewhere'), findsOneWidget);
      expect(find.text('CHANGED'), findsNWidgets(2));
      await tester.tap(find.text('Use server'));
      await app.settleSync(tester);
      expect(app.backend.records['todos/${todo.id}']!['priority'], 1);

      await TestApp.letToastsGo(tester);
      await close(tester, app, lab);
    });

    // QA 2026-09-28 F14: the first todo is the top of the list — ordered by
    // priority — so usually P1, and "priority 1" elsewhere changed nothing:
    // the question showed no change of the other device's.
    testWidgets('12 — on a todo that is P1 already, the other device sets a '
        'priority it does not have, and the question shows both '
        'changes', (tester) async {
      final (app, session, lab) = await open(tester);
      final created = await drive(
        tester,
        app,
        session.todos.create(title: 'Urgent one', priority: 1),
      );
      await drive(tester, app, session.sync.service.sync());
      expect(LabCubit.otherPriority(created), 3);

      await drive(tester, app, lab.differentFieldsOnTwoDevices());
      expect(app.backend.records['todos/${created.id}']!['priority'], 3);
      unawaited(session.sync.service.sendNow());
      await app.settleSync(tester);
      await app.settle(tester);

      expect(find.text('Changed here and elsewhere'), findsOneWidget);
      expect(find.text('CHANGED'), findsNWidgets(2));
      await tester.tap(find.text('Use server'));
      await app.settleSync(tester);

      await TestApp.letToastsGo(tester);
      await close(tester, app, lab);
    });

    testWidgets('13 — a burst of edits with "send right after every change": '
        'one request, carrying the last', (tester) async {
      final (app, session, lab) = await open(tester);
      final todo = await synced(tester, app, session, 'Burst');
      app.backend.requests.clear();

      await drive(tester, app, lab.burstOfEdits());
      expect(session.sync.service.value.pushOnChange, isTrue);
      await tester.pump(const Duration(milliseconds: 400));
      await app.settleSync(tester);

      expect(requestsFor(app, todo.id), ['PUT']);
      expect(app.backend.records['todos/${todo.id}']!['title'], 'Burst 5');

      await TestApp.letToastsGo(tester);
      await close(tester, app, lab);
    });

    testWidgets('16 — many rows written elsewhere: Get changes pulls them in '
        'pages, and another device takes them away again', (tester) async {
      final (app, session, lab) = await open(tester);
      app.backend.requests.clear();

      await drive(tester, app, lab.writeManyElsewhere());
      app.backend.requests.clear();
      await drive(tester, app, session.sync.service.getChanges());

      final pages = [
        for (final request in app.backend.requests)
          if (request.method == 'GET' && request.url.path == '/todos') request,
      ];
      expect(pages.length, greaterThanOrEqualTo(3));
      expect(
        (await TestApp.drive(tester, session.todos.getAll())).length,
        LabCubit.manyRows,
      );
      expect(
        session.sync.log.value.map((line) => line.message),
        contains(startsWith('Pulled a page of 50 todos')),
      );

      await drive(tester, app, lab.deleteManyElsewhere());
      await drive(tester, app, session.sync.service.getChanges());
      expect(await TestApp.drive(tester, session.todos.getAll()), isEmpty);

      await close(tester, app, lab);
    });

    testWidgets('17 — this device\'s clock a week ahead: the next sync reads '
        'everything again', (tester) async {
      final (app, session, lab) = await open(tester);
      await drive(tester, app, session.sync.service.sync());
      session.sync.log.clear();

      lab.setClockAhead(ahead: true);
      await drive(tester, app, session.sync.service.sync());
      expect(
        session.sync.log.value.map((line) => line.message),
        contains(startsWith('Full resync: everything is read again')),
      );

      lab.setClockAhead(ahead: false);
      session.sync.log.clear();
      await drive(tester, app, session.sync.service.sync());
      expect(
        session.sync.log.value.map((line) => line.message),
        isNot(contains(startsWith('Full resync'))),
      );

      await close(tester, app, lab);
    });
  });
}
