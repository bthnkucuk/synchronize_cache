import 'package:docs_example/config/di.dart';
import 'package:docs_example/design/design.dart';
import 'package:docs_example/features/demo/views/demo_tabs_view.dart';
import 'package:docs_example/features/session/data/session.dart';
import 'package:docs_example/features/sync/widgets/sync_state_chip.dart';
import 'package:docs_example/features/todos/views/todo_delete_dialog_view.dart';
import 'package:docs_example/features/todos/views/todo_detail_view.dart';
import 'package:docs_example/features/todos/views/todo_edit_sheet_view.dart';
import 'package:docs_example/features/todos/views/todo_new_sheet_view.dart';
import 'package:docs_example/features/todos/views/todos_view.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../helpers/demo_window.dart';
import '../../helpers/docs_bundle.dart';
import '../../helpers/test_app.dart';

/// The todo list in the demo's window, against the user's own database:
/// what is on it as it changes, the chip on every row, and what a row, its
/// checkbox and its bin do. Ported from the earlier demo's list tests.
void main() {
  late DocsTestBundle bundle;
  setUpAll(() => bundle = DocsTestBundle.load());

  Future<(TestApp, Session)> open(
    WidgetTester tester, {
    String location = '/app/todos',
    TestScreen screen = TestScreen.desktop,
  }) async {
    final app = TestApp(bundle: bundle, signedIn: 'alice');
    await app.pump(tester, location: location, screen: screen);
    return (app, app.session.value.session!);
  }

  Future<T> write<T>(WidgetTester tester, TestApp app, Future<T> work) async {
    final value = await TestApp.drive(tester, work);
    await app.settle(tester);
    return value;
  }

  Finder inList(Finder finder) =>
      find.descendant(of: find.byType(TodosView), matching: finder);

  testWidgets('an empty list says so, and offers the new todo', (tester) async {
    final (app, _) = await open(tester);

    expect(inList(find.text('No todos yet')), findsOneWidget);
    expect(inList(find.text('New todo')), findsNWidgets(2));
    expect(find.byType(FloatingActionButton), findsOneWidget);

    await app.close(tester);
  });

  testWidgets('a todo written to the database shows at once — and so do an '
      'edit and a delete — with its description, its priority and its chip', (
    tester,
  ) async {
    final (app, session) = await open(tester);

    final todo = await write(
      tester,
      app,
      session.todos.create(
        title: 'Widget Test Todo',
        description: 'This is a test description',
        priority: 1,
      ),
    );
    expect(inList(find.text('Widget Test Todo')), findsOneWidget);
    expect(inList(find.text('This is a test description')), findsOneWidget);
    expect(inList(find.text('P1')), findsOneWidget);
    expect(inList(find.byType(SyncStateChip)), findsOneWidget);
    // Never sent: the outbox holds its create.
    expect(inList(find.text('Only on this device')), findsOneWidget);
    expect(inList(find.text('No todos yet')), findsNothing);

    final updated = await write(
      tester,
      app,
      session.todos.update(todo, title: 'Updated Title'),
    );
    expect(inList(find.text('Widget Test Todo')), findsNothing);
    expect(inList(find.text('Updated Title')), findsOneWidget);

    await write(tester, app, session.todos.delete(updated));
    expect(inList(find.text('Updated Title')), findsNothing);
    expect(inList(find.text('No todos yet')), findsOneWidget);

    await app.close(tester);
  });

  testWidgets('its checkbox marks a todo done: struck through and muted', (
    tester,
  ) async {
    final (app, session) = await open(tester);
    await write(tester, app, session.todos.create(title: 'Complete Me'));

    final checkbox = inList(find.byType(Checkbox));
    expect(tester.widget<Checkbox>(checkbox).value, isFalse);
    await tester.tap(checkbox);
    await app.settle(tester);

    expect(tester.widget<Checkbox>(checkbox).value, isTrue);
    expect(
      tester.widget<Text>(inList(find.text('Complete Me'))).style?.decoration,
      TextDecoration.lineThrough,
    );
    expect(
      (await TestApp.drive(tester, session.todos.getAll())).single.completed,
      isTrue,
    );

    await app.close(tester);
  });

  testWidgets('every row tells the store its item is on screen, and many '
      'rows show in order of urgency', (tester) async {
    final (app, session) = await open(tester);
    for (final (title, priority) in [
      ('Todo 3', 3),
      ('Todo 1', 1),
      ('Todo 2', 2),
    ]) {
      await write(
        tester,
        app,
        session.todos.create(title: title, priority: priority),
      );
    }

    final titles = [
      for (final text in tester.widgetList<Text>(
        inList(find.textContaining(RegExp(r'^Todo \d$'))),
      ))
        text.data,
    ];
    expect(titles, ['Todo 1', 'Todo 2', 'Todo 3']);
    expect(inList(find.byTooltip('Delete')), findsNWidgets(3));
    final todos = await TestApp.drive(tester, session.todos.getAll());
    expect(session.sync.itemStates.trackedKeys, {
      for (final todo in todos) ('todos', todo.id),
    });

    await app.close(tester);
    expect(session.sync.itemStates.trackedKeys, isEmpty);
  });

  testWidgets('a row opens its todo in a tab of its own, named after it', (
    tester,
  ) async {
    final (app, session) = await open(tester);
    final todo = await write(
      tester,
      app,
      session.todos.create(title: 'Harbour inspection'),
    );

    await tester.tap(inList(find.text('Harbour inspection')));
    await app.settle(tester);

    expect(app.location.path, '/app/todos/${todo.id}');
    expect(
      DemoWindowFinder.appTab(tester, '/app/todos/${todo.id}').label,
      'Harbour inspection',
    );
    expect(find.byType(TodoDetailView), findsOneWidget);
    expect(
      find.descendant(
        of: find.byType(TodoDetailView),
        matching: find.text('Harbour inspection'),
      ),
      findsOneWidget,
    );

    // Renamed elsewhere — here by the repository — the tab follows.
    await write(
      tester,
      app,
      session.todos.update(todo, title: 'Harbour inspection, moved'),
    );
    expect(
      DemoWindowFinder.appTab(tester, '/app/todos/${todo.id}').label,
      'Harbour inspection, moved',
    );

    await app.close(tester);
  });

  testWidgets('its bin asks first, with a dialog route over the window; '
      'deleting closes the todo\'s tab and says so in the window', (
    tester,
  ) async {
    final (app, session) = await open(tester);
    final todo = await write(
      tester,
      app,
      session.todos.create(title: 'Delete Me'),
    );
    await TestApp.drive(tester, DemoTabs.open(TodoDetailRoute(id: todo.id)));
    await app.settle(tester);
    await tester.tap(DemoWindowFinder.tab('/app/todos'));
    await app.settle(tester);

    await tester.tap(inList(find.byTooltip('Delete')));
    await app.settle(tester);
    expect(app.location.path, '/app/todos/${todo.id}/delete');
    expect(app.coordinator.module.demoPath.stack, [
      isA<DemoTabsLayout>(),
      TodoDeleteDialogRoute(id: todo.id),
    ]);
    // The page below stays what it was.
    expect(app.coordinator.module.demoTabs.activeRoute, TodosTab());
    expect(find.text('Delete “Delete Me”?'), findsOneWidget);

    await tester.tap(find.widgetWithText(TextButton, 'Cancel'));
    await app.settle(tester);
    expect(app.location.path, '/app/todos');
    expect(inList(find.text('Delete Me')), findsOneWidget);

    await tester.tap(inList(find.byTooltip('Delete')));
    await app.settle(tester);
    await tester.tap(find.widgetWithText(FilledButton, 'Delete'));
    await app.settle(tester);
    expect(inList(find.text('Delete Me')), findsNothing);
    expect(app.coordinator.module.demoTabs.opened, isEmpty);
    expect(
      find.descendant(
        of: DemoWindowFinder.window,
        matching: find.text('Deleted “Delete Me” here'),
      ),
      findsOneWidget,
    );
    await TestApp.letToastsGo(tester);

    await app.close(tester);
  });

  testWidgets('"New todo" — the list\'s button and the strip\'s + menu — '
      'opens the new-todo sheet over the window; saved, the todo is on the '
      'list', (tester) async {
    final (app, session) = await open(tester);

    await tester.tap(find.byTooltip('New…'));
    await app.settle(tester);
    await tester.tap(
      find.descendant(
        of: find.byKey(AppMenu.surfaceKey),
        matching: find.text('New todo'),
      ),
    );
    await app.settle(tester);
    expect(app.location.path, '/app/todos/new');
    expect(app.coordinator.module.demoPath.stack, [
      isA<DemoTabsLayout>(),
      TodoNewSheetRoute(),
    ]);
    await tester.tap(find.byTooltip('Close'));
    await app.settle(tester);
    await tester.pump(const Duration(seconds: 1));

    await tester.tap(find.byType(FloatingActionButton));
    await app.settle(tester);
    expect(app.location.path, '/app/todos/new');
    await tester.enterText(
      find.widgetWithText(TextField, 'Title'),
      'Buy oat milk',
    );
    await tester.tap(find.text('3'));
    await tester.tap(find.widgetWithText(FilledButton, 'Save'));
    await app.settle(tester);
    await tester.pump(const Duration(seconds: 1));

    expect(app.location.path, '/app/todos');
    expect(inList(find.text('Buy oat milk')), findsOneWidget);
    final saved = await TestApp.drive(tester, session.todos.getAll());
    expect(saved.single.title, 'Buy oat milk');
    expect(saved.single.userId, 'alice');

    await app.close(tester);
  });

  testWidgets('the edit sheet opens from the todo\'s tab over the window; '
      'saved, the tab and the list show the change', (tester) async {
    final (app, session) = await open(tester);
    final todo = await write(
      tester,
      app,
      session.todos.create(title: 'Call Ann'),
    );
    await TestApp.drive(tester, DemoTabs.open(TodoDetailRoute(id: todo.id)));
    await app.settle(tester);

    await tester.tap(find.byTooltip('Edit'));
    await app.settle(tester);
    expect(app.location.path, '/app/todos/${todo.id}/edit');
    expect(app.coordinator.module.demoPath.stack, [
      isA<DemoTabsLayout>(),
      TodoEditSheetRoute(id: todo.id),
    ]);
    expect(find.text('Edit todo'), findsOneWidget);

    await tester.enterText(
      find.widgetWithText(TextField, 'Title'),
      'Call Ann about the lease',
    );
    await tester.tap(find.widgetWithText(FilledButton, 'Save'));
    await app.settle(tester);
    await tester.pump(const Duration(seconds: 1));

    expect(app.location.path, '/app/todos/${todo.id}');
    expect(
      (await TestApp.drive(tester, session.todos.getById(todo.id)))!.title,
      'Call Ann about the lease',
    );
    expect(DI.drafts.isDirty('/app/todos/${todo.id}'), isFalse);

    await app.close(tester);
  });

  testWidgets('a phone at 320 wide shows the list and the window without an '
      'overflow', (tester) async {
    final (app, session) = await open(tester, screen: TestScreen.narrow);
    await write(
      tester,
      app,
      session.todos.create(
        title: 'A todo with a long title that has to wrap on a phone',
        description: 'And a description, too.',
        priority: 2,
        dueDate: DateTime.utc(2026, 9, 28),
      ),
    );
    expect(tester.takeException(), isNull);
    expect(find.byType(AppWindowBottomBar), findsOneWidget);

    await app.close(tester);
  });
}
