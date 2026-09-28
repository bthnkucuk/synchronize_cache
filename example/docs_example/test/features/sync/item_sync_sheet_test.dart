import 'package:docs_example/features/demo/views/demo_tabs_view.dart';
import 'package:docs_example/features/sync/views/item_sync_sheet_view.dart';
import 'package:docs_example/features/todos/views/todos_view.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../helpers/docs_bundle.dart';
import '../../helpers/test_app.dart';

/// "What happens next?" — the sheet a row's chip opens over the window:
/// where the item stands, why, when it will be sent, and what is queued.
void main() {
  late DocsTestBundle bundle;
  setUpAll(() => bundle = DocsTestBundle.load());

  testWidgets('a never-sent todo\'s chip opens its story: only on this '
      'device, its queued create, and why it waits', (tester) async {
    final app = TestApp(bundle: bundle, signedIn: 'alice');
    await app.pump(tester, location: '/app/todos');
    final session = app.session.value.session!;
    final todo = await TestApp.drive(
      tester,
      session.todos.create(title: 'Never sent'),
    );
    await app.settle(tester);

    await tester.tap(
      find.descendant(
        of: find.byType(TodosView),
        matching: find.text('Only on this device'),
      ),
    );
    await app.settle(tester);

    expect(app.location.path, '/app/todos/${todo.id}/sync');
    expect(app.coordinator.module.demoPath.stack, [
      isA<DemoTabsLayout>(),
      ItemSyncSheetRoute(kind: 'todos', id: todo.id),
    ]);
    expect(find.text('What happens next?'), findsOneWidget);
    expect(find.text('Never sent · todo'), findsOneWidget);
    expect(find.textContaining('never reached the server'), findsOneWidget);
    expect(find.text('Create'), findsOneWidget);
    expect(find.text('attempts 0 of 5'), findsOneWidget);
    expect(
      find.textContaining('until you press Send now'),
      findsOneWidget,
      reason: 'automatic sync is off by default',
    );

    await app.close(tester);
  });

  testWidgets('once the todo is sent, the same sheet says nothing is '
      'waiting', (tester) async {
    final app = TestApp(bundle: bundle, signedIn: 'alice');
    await app.pump(tester, location: '/app/todos');
    final session = app.session.value.session!;
    final todo = await TestApp.drive(
      tester,
      session.todos.create(title: 'Sent'),
    );
    await TestApp.drive(
      tester,
      app.coordinator.routerDelegate.setNewRoutePath(
        Uri.parse('/app/todos/${todo.id}/sync'),
      ),
    );
    await app.settle(tester);
    expect(find.text('Create'), findsOneWidget);

    await TestApp.drive(tester, session.sync.service.sendNow());
    await app.settle(tester);

    expect(
      find.text('Nothing is waiting — it is already on the server.'),
      findsOneWidget,
    );
    expect(find.text('Create'), findsNothing);

    await TestApp.letToastsGo(tester);
    await app.close(tester);
  });

  // QA 2026-09-28 #1: the sheet said "about 250 ms after your last edit" and
  // "attempts 0 of 5" minutes later — the tick was never sent.
  testWidgets('with "send right after every change" on, a todo ticked off '
      'in the list goes out by itself, and its sheet follows', (tester) async {
    final app = TestApp(bundle: bundle, signedIn: 'alice');
    await app.pump(tester, location: '/app/todos');
    final sync = app.session.value.session!.sync.service;
    final todo = await TestApp.drive(
      tester,
      app.session.value.session!.todos.create(title: 'Tick me off'),
    );
    await TestApp.drive(tester, sync.sendNow());
    await TestApp.drive(tester, sync.setPushOnChange(enabled: true));
    await app.settle(tester);
    sync.clearMessage();
    app.backend.requests.clear();
    bool sent() => app.backend.requests.any(
      (request) =>
          request.method == 'PUT' && request.url.path == '/todos/${todo.id}',
    );

    await tester.tap(
      find.descendant(
        of: find.byType(TodosView),
        matching: find.byType(Checkbox),
      ),
    );
    // Well within the debounce: queued, and the sheet says when it leaves.
    await tester.pump(const Duration(milliseconds: 20));
    await TestApp.drive(
      tester,
      app.coordinator.routerDelegate.setNewRoutePath(
        Uri.parse('/app/todos/${todo.id}/sync'),
      ),
    );
    await tester.pump(const Duration(milliseconds: 20));
    expect(sent(), isFalse);
    expect(find.text('Edit'), findsOneWidget);
    expect(find.text('attempts 0 of 5'), findsOneWidget);
    expect(
      find.textContaining('goes out about 250 ms after your last edit'),
      findsOneWidget,
    );

    // The debounce, then the request.
    await tester.pump(const Duration(milliseconds: 300));
    await app.settleSync(tester);

    expect(sent(), isTrue);
    expect(app.backend.records['todos/${todo.id}']!['completed'], isTrue);
    expect(
      find.text('Nothing is waiting — it is already on the server.'),
      findsOneWidget,
    );
    expect(find.text('Edit'), findsNothing);

    await TestApp.letToastsGo(tester);
    await app.close(tester);
  });
}
