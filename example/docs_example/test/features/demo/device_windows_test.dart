import 'dart:async';

import 'package:docs_example/config/router/coordinator.dart';
import 'package:docs_example/core/device.dart';
import 'package:docs_example/core/message/message.dart';
import 'package:docs_example/core/message/message_sink.dart';
import 'package:docs_example/design/design.dart';
import 'package:docs_example/features/demo/cubit/demo_drafts.dart';
import 'package:docs_example/features/demo/demo_windows.dart';
import 'package:docs_example/features/demo/views/demo_layout.dart';
import 'package:docs_example/features/demo/views/demo_windows_view.dart';
import 'package:docs_example/features/notes/views/notes_view.dart';
import 'package:docs_example/features/session/views/sign_in_view.dart';
import 'package:docs_example/features/shell/site_navigation.dart';
import 'package:docs_example/features/sync/views/sync_panel_sheet_view.dart';
import 'package:docs_example/features/todos/views/todo_conflict_dialog_view.dart';
import 'package:docs_example/features/todos/views/todo_detail_view.dart';
import 'package:docs_example/features/todos/views/todos_view.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:offline_first_sync_drift/offline_first_sync_drift.dart';
import 'package:zenrouter/zenrouter.dart';

import '../../helpers/docs_bundle.dart';
import '../../helpers/test_app.dart';

/// Several windows of the demo on one page, one device each: a window per
/// device with a session of its own, opened by "New device" and by the URL,
/// closed by its button, the router driving the one the reader is in — and
/// the sync between them, watched.
void main() {
  late DocsTestBundle bundle;
  setUpAll(() => bundle = DocsTestBundle.load());

  Finder inWindow(String id, Finder finder) => find.descendant(
    of: find.byKey(ValueKey<String>('app-window-row:$id')),
    matching: finder,
  );

  DemoWindows windowsOf(TestApp app) => app.coordinator.module.windows;

  List<String> idsOf(TestApp app) => [
    for (final window in windowsOf(app).all) window.id,
  ];

  Future<void> openNext(WidgetTester tester, TestApp app) async {
    await TestApp.drive(tester, DemoWindowsView.openNext(app.coordinator));
    await app.settle(tester);
  }

  testWidgets('"New device" opens the next device\'s window beside this one, '
      'focused, at its own sign-in; signed in there, it is a device of its '
      'own', (tester) async {
    final app = TestApp(bundle: bundle, signedIn: 'alice');
    await app.pump(tester, location: '/app/todos');
    expect(find.byType(AppWindow), findsOneWidget);
    expect(find.byTooltip('Back to the site'), findsOneWidget);

    await tester.tap(find.byTooltip('New device — Device B'));
    await app.settle(tester);

    expect(idsOf(app), ['A', 'B']);
    expect(windowsOf(app).focused.id, 'B');
    // B's own sign-in, framed as B's window, beside A's window.
    expect(app.location.path, '/app/sign-in');
    expect(app.location.queryParameters, {
      'next': '/app/todos',
      'device': 'B',
      'devices': 'A',
    });
    expect(find.byType(AppWindow), findsNWidgets(2));
    expect(inWindow('B', find.byType(SignInView)), findsOneWidget);
    expect(inWindow('A', find.byType(SignInView)), findsNothing);
    expect(inWindow('A', find.byType(TodosView)), findsOneWidget);
    // Two windows: each one's close closes it.
    expect(find.byTooltip('Close Device A'), findsOneWidget);
    expect(find.byTooltip('Close Device B'), findsOneWidget);

    await tester.tap(inWindow('B', find.text('ALICE')));
    await app.settle(tester);

    final onB = app.sessionOf('B').value.session!;
    expect(onB.userId, 'alice');
    expect(onB.databaseName, 'docs_example_b_alice');
    expect(app.session.value.session!.databaseName, 'docs_example_a_alice');
    expect(app.location.toString(), '/app/todos?device=B&devices=A');
    expect(inWindow('B', find.byType(TodosView)), findsOneWidget);
    expect(tester.takeException(), isNull);

    await app.close(tester);
  });

  testWidgets('each window is a device: a todo made in A is in A\'s database '
      'alone until the sync takes it to B — whose sync panel says from '
      'where', (tester) async {
    final app = TestApp(
      bundle: bundle,
      signedIn: 'alice',
      signedInOn: const {'B': 'alice'},
    );
    await app.pump(tester, location: '/app/todos');
    await openNext(tester, app);
    expect(idsOf(app), ['A', 'B']);

    final onA = app.session.value.session!;
    final onB = app.sessionOf('B').value.session!;
    await TestApp.drive(tester, onA.todos.create(title: 'Written on A'));
    await app.settle(tester);
    expect(inWindow('A', find.text('Written on A')), findsOneWidget);
    expect(inWindow('B', find.text('Written on A')), findsNothing);
    expect(await TestApp.drive(tester, onB.todos.getAll()), isEmpty);

    // A sends it; B pulls it: through the backend, as two devices do.
    await TestApp.drive(tester, onA.sync.service.sendNow());
    await TestApp.drive(tester, onB.sync.service.getChanges());
    await app.settle(tester);
    expect(
      [
        for (final todo in await TestApp.drive(tester, onB.todos.getAll()))
          todo.title,
      ],
      ['Written on A'],
    );
    expect(inWindow('B', find.text('Written on A')), findsOneWidget);
    expect(onB.sync.remoteChanges.value?.device, 'A');

    // B's sync panel — over B's window — says where it came from.
    unawaited(app.coordinator.push(SyncPanelSheetRoute()));
    await app.settle(tester);
    final line = inWindow('B', find.byType(RemoteChangeLine));
    expect(line, findsOneWidget);
    expect(
      find.descendant(
        of: line,
        matching: find.textContaining('Last change from device A · '),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: line,
        matching: find.textContaining('“Written on A”'),
      ),
      findsOneWidget,
    );
    expect(inWindow('A', find.byType(RemoteChangeLine)), findsNothing);
    expect(tester.takeException(), isNull);

    await TestApp.letToastsGo(tester);
    await app.close(tester);
  });

  testWidgets('a refresh brings every window back: the one the URL names at '
      'its route, the others at their first tab — or their sign-in', (
    tester,
  ) async {
    final app = TestApp(
      bundle: bundle,
      device: const Device('B'),
      signedIn: 'alice',
      signedInOn: const {'A': 'bob'},
    );
    await app.pump(tester, location: '/app/notes?device=B&devices=A,C');

    expect(idsOf(app), ['A', 'B', 'C']);
    expect(windowsOf(app).focused.id, 'B');
    expect(app.location.toString(), '/app/notes?device=B&devices=A,C');
    final a = windowsOf(app).byId('A')!;
    final b = windowsOf(app).byId('B')!;
    final c = windowsOf(app).byId('C')!;
    expect(b.tabs.activeRoute, NotesTab());
    // A remembers bob: its first tab. C remembers nobody: its sign-in.
    expect(a.stack.stack, [isA<DemoTabsLayout>()]);
    expect(a.tabs.activeRoute, TodosTab());
    expect(app.sessionOf('A').value.userId, 'bob');
    expect(c.stack.stack, [isA<SignInRoute>()]);
    expect(inWindow('A', find.byType(TodosView)), findsOneWidget);
    expect(inWindow('B', find.byType(NotesView)), findsOneWidget);
    expect(inWindow('C', find.byType(SignInView)), findsOneWidget);
    expect(tester.takeException(), isNull);

    await app.close(tester);
  });

  testWidgets('the router drives the window the reader is in: a tap puts '
      'them in it — the address bar says so, in place — and a URL of the '
      'browser goes to the window it names', (tester) async {
    final app = TestApp(
      bundle: bundle,
      signedIn: 'alice',
      signedInOn: const {'B': 'bob'},
    );
    await app.pump(tester, location: '/app/todos');
    await openNext(tester, app);
    expect(app.location.toString(), '/app/todos?device=B&devices=A');

    // A tap in A's window: the reader is in A.
    await tester.tap(inWindow('A', find.text('No todos yet')));
    await app.settle(tester);
    expect(windowsOf(app).focused.id, 'A');
    expect(app.location.toString(), '/app/todos?device=A&devices=B');
    expect(
      app.coordinator.lastNavigationCommit!.historyIntent,
      NavigationHistoryIntent.replace,
    );

    // A link opens in the window the reader is in.
    await TestApp.drive(tester, app.site.openLink(NotesTab()));
    await app.settle(tester);
    final a = windowsOf(app).byId('A')!;
    final b = windowsOf(app).byId('B')!;
    expect(a.tabs.activeRoute, NotesTab());
    expect(b.tabs.activeRoute, TodosTab());
    expect(app.location.toString(), '/app/notes?device=A&devices=B');

    // The browser's back to an entry of B: B takes the focus and goes there.
    await TestApp.drive(
      tester,
      app.coordinator.routerDelegate.setNewRoutePath(
        Uri.parse('/app/lab?device=B&devices=A'),
      ),
    );
    await app.settle(tester);
    expect(windowsOf(app).focused.id, 'B');
    expect(b.tabs.activeRoute.runtimeType.toString(), 'LabTab');
    expect(a.tabs.activeRoute, NotesTab());
    expect(app.location.toString(), '/app/lab?device=B&devices=A');
    expect(tester.takeException(), isNull);

    await app.close(tester);
  });

  testWidgets('closing the focused window puts the reader in the next one; '
      'the last one\'s close goes back to the site', (tester) async {
    final app = TestApp(bundle: bundle, signedIn: 'alice');
    await app.pump(tester, location: '/docs/testing');
    await TestApp.drive(tester, app.site.openSection(AppSection.demo));
    await app.settle(tester);
    await openNext(tester, app);
    await openNext(tester, app);
    expect(idsOf(app), ['A', 'B', 'C']);
    await TestApp.drive(
      tester,
      windowsOf(app).focus(windowsOf(app).byId('B')!),
    );
    await app.settle(tester);
    expect(windowsOf(app).focused.id, 'B');

    await tester.tap(find.byTooltip('Close Device B'));
    await app.settle(tester);
    expect(idsOf(app), ['A', 'C']);
    expect(windowsOf(app).focused.id, 'C');
    expect(app.location.queryParameters['device'], 'C');
    expect(app.location.queryParameters['devices'], 'A');
    // A double click's while after a window went, the windows' buttons
    // take no tap (QA round 4, N23): the next close is a click of its own.
    await tester.pump(AppWindowRow.closeSettle);

    await tester.tap(find.byTooltip('Close Device C'));
    await app.settle(tester);
    expect(idsOf(app), ['A']);
    expect(windowsOf(app).focused.id, 'A');
    // The page's own device alone again: nothing in the URL says devices.
    expect(app.location.toString(), '/app/todos');
    await tester.pump(AppWindowRow.closeSettle);

    await tester.tap(find.byTooltip('Back to the site'));
    await app.settle(tester);
    expect(app.location.path, '/docs/testing');
    expect(idsOf(app), ['A']);
    expect(tester.takeException(), isNull);

    await app.close(tester);
  });

  testWidgets('one device, one window: a URL naming a device twice opens it '
      'once, "New device" takes a free id, and three is the most', (
    tester,
  ) async {
    final app = TestApp(bundle: bundle, signedIn: 'alice');
    await app.pump(tester, location: '/app/todos?device=A&devices=A,B,B');
    expect(idsOf(app), ['A', 'B']);
    expect(windowsOf(app).focused.id, 'A');

    await openNext(tester, app);
    expect(idsOf(app), ['A', 'B', 'C']);
    expect(windowsOf(app).full, isTrue);
    expect(windowsOf(app).nextDevice, isNull);
    expect(find.byTooltip(RegExp('^New device')), findsNothing);

    final none = await TestApp.drive(
      tester,
      windowsOf(app).openNext(DemoIndexRoute.new),
    );
    expect(none, isNull);
    expect(idsOf(app), ['A', 'B', 'C']);
    expect(windowsOf(app).open(const Device('D')), isNull);
    expect(tester.takeException(), isNull);

    await app.close(tester);
  });

  testWidgets('a phone shows one window, and the switcher the others', (
    tester,
  ) async {
    final app = TestApp(
      bundle: bundle,
      signedIn: 'alice',
      signedInOn: const {'B': 'bob'},
    );
    await app.pump(tester, location: '/app/todos', screen: TestScreen.phone);
    expect(find.byType(AppWindowSwitcher), findsNothing);

    await openNext(tester, app);
    expect(find.byType(AppWindow), findsOneWidget);
    expect(inWindow('B', find.byType(AppWindow)), findsOneWidget);
    final switcher = find.byType(AppWindowSwitcher);
    expect(switcher, findsOneWidget);

    await tester.tap(
      find.descendant(of: switcher, matching: find.text('Device A')),
    );
    await app.settle(tester);
    expect(windowsOf(app).focused.id, 'A');
    expect(find.byType(AppWindow), findsOneWidget);
    expect(inWindow('A', find.byType(AppWindow)), findsOneWidget);
    expect(app.location.toString(), '/app/todos?device=A&devices=B');
    expect(tester.takeException(), isNull);

    await app.close(tester);
  });

  testWidgets('a window the reader is not in changes in place: its sign-out '
      'shows its sign-in there, and the address bar stays where it was', (
    tester,
  ) async {
    final app = TestApp(
      bundle: bundle,
      signedIn: 'alice',
      signedInOn: const {'B': 'bob'},
    );
    await app.pump(tester, location: '/app/todos');
    await openNext(tester, app);
    await TestApp.drive(
      tester,
      windowsOf(app).focus(windowsOf(app).byId('A')!),
    );
    await app.settle(tester);
    final before = app.location;

    await TestApp.drive(tester, app.sessionOf('B').signOut());
    await app.settle(tester);
    expect(windowsOf(app).byId('B')!.stack.stack, [isA<SignInRoute>()]);
    expect(inWindow('B', find.byType(SignInView)), findsOneWidget);
    expect(windowsOf(app).focused.id, 'A');
    expect(app.location, before);
    expect(app.session.value.userId, 'alice');
    expect(tester.takeException(), isNull);

    await app.close(tester);
  });

  testWidgets("Flutter's restoration brings the windows back through a "
      'restart — which, the one the reader was in, and each one\'s tabs — '
      'into a new router', (tester) async {
    final first = AppCoordinator();
    addTearDown(first.dispose);
    await first.module.demo.start();
    var current = first;
    await tester.pumpWidget(
      RootRestorationScope(
        restorationId: 'root',
        child: StatefulBuilder(
          builder: (context, _) => DemoWindowsRestoration(
            windows: current.module.windows,
            child: CoordinatorRestorable(
              restorationId: 'coordinator',
              coordinator: current,
              child: const SizedBox(),
            ),
          ),
        ),
      ),
    );
    final b = first.module.windows.open(const Device('B'))!;
    await b.tabs.navigate(TodoDetailRoute(id: '42'));
    await first.module.windows.focus(b);
    tester.binding.scheduleFrame();
    await tester.pump();

    // A native build — the one that restores — starts the demo before its
    // first frame.
    final next = AppCoordinator();
    addTearDown(next.dispose);
    await next.module.demo.start();
    current = next;
    await tester.restartAndRestore();

    final windows = next.module.windows;
    expect([for (final window in windows.all) window.id], ['A', 'B']);
    expect(windows.focused.id, 'B');
    expect(windows.byId('B')!.tabs.opened, [TodoDetailRoute(id: '42')]);
    expect(windows.byId('B')!.tabs.activeRoute, TodoDetailRoute(id: '42'));
    expect(windows.byId('A')!.tabs.opened, isEmpty);
  });

  testWidgets('a conflict of a window the reader is not in waits for them — '
      'nothing opens over it — and is asked there when they come in; the '
      'answer settles that device\'s sync', (tester) async {
    final app = TestApp(
      bundle: bundle,
      signedIn: 'alice',
      signedInOn: const {'B': 'bob'},
    );
    await app.pump(tester, location: '/app/todos');
    await openNext(tester, app);
    await TestApp.drive(
      tester,
      windowsOf(app).focus(windowsOf(app).byId('A')!),
    );
    await app.settle(tester);
    final b = windowsOf(app).byId('B')!;
    final conflicts = app.sessionOf('B').value.session!.sync.conflicts;

    final now = DateTime.now().toUtc();
    Map<String, Object?> todo(String title) => {
      'id': 'todo-1',
      'title': title,
      'completed': false,
      'priority': 3,
      'updated_at': now.toIso8601String(),
    };
    final answer = conflicts.resolve(
      Conflict(
        kind: 'todos',
        entityId: 'todo-1',
        opId: 'op-1',
        localData: todo('Written on B'),
        serverData: todo('Written elsewhere'),
        localTimestamp: now,
        serverTimestamp: now,
        operationType: OpType.upsert,
      ),
    );
    await app.settle(tester);
    expect(find.byType(AlertDialog), findsNothing);
    expect(b.stack.stack, [isA<DemoTabsLayout>()]);
    expect(app.location.queryParameters['device'], 'A');

    await tester.tap(inWindow('B', find.text('No todos yet')));
    await app.settle(tester);
    expect(windowsOf(app).focused.id, 'B');
    expect(inWindow('B', find.byType(AlertDialog)), findsOneWidget);
    expect(b.stack.stack.last, TodoConflictDialogRoute(id: 'todo-1'));
    expect(app.location.path, '/app/todos/todo-1/conflict');

    await tester.tap(inWindow('B', find.text('Use server')));
    await app.settle(tester);
    expect(await TestApp.drive(tester, answer), isA<AcceptServer>());
    expect(conflicts.hasConflicts, isFalse);
    expect(b.stack.stack, [isA<DemoTabsLayout>()]);

    await TestApp.letToastsGo(tester);
    await app.close(tester);
  });

  // The multi-window round's leftover 5, decided with SD-1: a conflict of a
  // window out of sight waits — asked only in the window the reader is in —
  // and the switcher says so.
  testWidgets('on a phone a window out of sight that waits for an answer is '
      'marked "Needs you" on the switcher, until it is answered', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    final app = TestApp(
      bundle: bundle,
      signedIn: 'alice',
      signedInOn: const {'B': 'bob'},
    );
    await app.pump(tester, location: '/app/todos', screen: TestScreen.phone);
    await openNext(tester, app);
    await TestApp.drive(
      tester,
      windowsOf(app).focus(windowsOf(app).byId('A')!),
    );
    await app.settle(tester);
    final conflicts = app.sessionOf('B').value.session!.sync.conflicts;
    final attention = find.byKey(
      const ValueKey<String>('app-window-attention'),
    );
    expect(attention, findsNothing);

    final now = DateTime.now().toUtc();
    Map<String, Object?> todo(String title) => {
      'id': 'todo-1',
      'title': title,
      'completed': false,
      'priority': 3,
      'updated_at': now.toIso8601String(),
    };
    final answer = conflicts.resolve(
      Conflict(
        kind: 'todos',
        entityId: 'todo-1',
        opId: 'op-1',
        localData: todo('Written on B'),
        serverData: todo('Written elsewhere'),
        localTimestamp: now,
        serverTimestamp: now,
        operationType: OpType.upsert,
      ),
    );
    await app.settle(tester);
    expect(windowsOf(app).byId('B')!.needsYou.value, isTrue);
    expect(attention, findsOneWidget);
    expect(
      find.bySemanticsLabel('Device B, out of sight, needs you'),
      findsOneWidget,
    );

    conflicts.resolveWithServer();
    await TestApp.drive(tester, answer);
    await app.settle(tester);
    expect(windowsOf(app).byId('B')!.needsYou.value, isFalse);
    expect(attention, findsNothing);

    await app.close(tester);
    semantics.dispose();
  });

  // The multi-window round's leftover 1: a window's unsaved edits went with
  // it, and nothing asked.
  testWidgets('closing a window whose tabs hold unsaved edits asks first: '
      '"Keep it open" keeps it, "Close Device B" closes it — from its title '
      'bar and from the devices menu alike', (tester) async {
    final app = TestApp(
      bundle: bundle,
      signedIn: 'alice',
      signedInOn: const {'B': 'bob'},
    );
    await app.pump(tester, location: '/app/todos');
    await openNext(tester, app);
    final b = windowsOf(app).byId('B')!;
    b.drafts.put(
      '/app/todos/todo-9',
      const DemoDraft(label: 'r3 gamma', values: 'draft'),
    );
    await app.settle(tester);

    await tester.tap(inWindow('B', find.byTooltip('Close Device B')));
    await app.settle(tester);
    expect(find.text('Close Device B?'), findsOneWidget);
    expect(find.textContaining('“r3 gamma”'), findsOneWidget);
    expect(app.location.path, '/app/devices/B/close');
    await tester.tap(find.text('Keep it open'));
    await app.settle(tester);
    await tester.pump(const Duration(seconds: 1));
    expect(idsOf(app), ['A', 'B']);
    expect(b.drafts.isDirty('/app/todos/todo-9'), isTrue);

    // The devices menu asks the same.
    unawaited(DemoWindowsView.closeDevice(app.coordinator, b));
    await app.settle(tester);
    expect(find.text('Close Device B?'), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, 'Close Device B'));
    await app.settle(tester);
    await tester.pump(const Duration(seconds: 1));
    expect(idsOf(app), ['A']);

    await app.close(tester);
  });

  testWidgets('a window without unsaved edits closes at once', (tester) async {
    final app = TestApp(
      bundle: bundle,
      signedIn: 'alice',
      signedInOn: const {'B': 'bob'},
    );
    await app.pump(tester, location: '/app/todos');
    await openNext(tester, app);

    await tester.tap(inWindow('B', find.byTooltip('Close Device B')));
    await app.settle(tester);
    expect(find.text('Close Device B?'), findsNothing);
    expect(idsOf(app), ['A']);

    await app.close(tester);
  });

  // The multi-window round's leftover 3: back to an entry of a closed
  // device opened it again without a word.
  testWidgets("back to a page that had a closed device's window opens it "
      'again — an undo of the close — and says so', (tester) async {
    final app = TestApp(
      bundle: bundle,
      signedIn: 'alice',
      signedInOn: const {'B': 'bob'},
    );
    await app.pump(tester, location: '/app/todos');
    await openNext(tester, app);
    final entryWithB = app.location;
    expect(entryWithB.queryParameters['devices'], 'A');
    await TestApp.drive(
      tester,
      windowsOf(app).close(windowsOf(app).byId('B')!),
    );
    await app.settle(tester);
    expect(idsOf(app), ['A']);

    final said = <Message>[];
    final listening = MessageSink.stream.listen(said.add);
    addTearDown(listening.cancel);
    // The browser's back to the entry that had B.
    await TestApp.drive(
      tester,
      app.coordinator.routerDelegate.setNewRoutePath(entryWithB),
    );
    await app.settle(tester);

    expect(idsOf(app), ['A', 'B']);
    expect(said.whereType<WindowReopenedMessage>().map((m) => m.localized), [
      'Device B opened again',
    ]);

    // A device opened by hand is no surprise: nothing is said.
    said.clear();
    await TestApp.drive(
      tester,
      windowsOf(app).close(windowsOf(app).byId('B')!),
    );
    await openNext(tester, app);
    expect(said.whereType<WindowReopenedMessage>(), isEmpty);

    await TestApp.letToastsGo(tester);
    await app.close(tester);
  });

  testWidgets('after a refresh, a window the reader was not in comes back at '
      'the tab it was on — its first only when it had none', (tester) async {
    TestApp app() => TestApp(
      bundle: bundle,
      device: const Device('B'),
      signedIn: 'alice',
      signedInOn: const {'A': 'bob', 'C': 'carol'},
    );
    const url = '/app/todos?device=B&devices=A,C';
    final before = app();
    await before.pump(tester, location: url);
    // A goes to its notes, in place: the reader stays in B.
    await TestApp.drive(
      tester,
      windowsOf(before).byId('A')!.tabs.navigate(NotesTab()),
    );
    await before.settle(tester);
    expect(windowsOf(before).focused.id, 'B');
    await before.close(tester);

    // The refresh: the same URL, the page's memory of each window's tab.
    final after = app();
    await after.pump(tester, location: url);
    expect(windowsOf(after).focused.id, 'B');
    expect(windowsOf(after).byId('A')!.tabs.activeRoute, NotesTab());
    expect(inWindow('A', find.byType(NotesView)), findsOneWidget);
    expect(windowsOf(after).byId('C')!.tabs.activeRoute, TodosTab());
    expect(after.location.toString(), url);
    expect(tester.takeException(), isNull);

    await after.close(tester);
  });
}
