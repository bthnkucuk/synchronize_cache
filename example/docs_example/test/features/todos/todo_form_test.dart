import 'package:bloc_signals_flutter/bloc_signals_flutter.dart';
import 'package:docs_example/config/di.dart';
import 'package:docs_example/database/database.dart';
import 'package:docs_example/design/design.dart';
import 'package:docs_example/features/demo/cubit/demo_drafts.dart';
import 'package:docs_example/features/todos/cubit/todo_form_cubit.dart';
import 'package:docs_example/features/todos/data/todo_repository.dart';
import 'package:docs_example/features/todos/data/todo_sync.dart';
import 'package:docs_example/features/todos/views/todo_detail_view.dart';
import 'package:docs_example/features/todos/widgets/todo_form.dart';
import 'package:drift/drift.dart' hide isNotNull, isNull;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../helpers/demo_window.dart';
import '../../helpers/docs_bundle.dart';
import '../../helpers/test_app.dart';

/// Writes fail, the way a full disk makes them fail.
final class _FullDisk extends QueryInterceptor {
  @override
  Future<int> runInsert(
    QueryExecutor executor,
    String statement,
    List<Object?> args,
  ) => Future.error(StateError('the disk is full'));
}

/// The todo form against what the local database can hold: a title stops
/// where the table stops it, a save that fails says so instead of spinning
/// for good, and an edit left unsaved stays with its tab.
void main() {
  late DocsTestBundle bundle;
  setUpAll(() => bundle = DocsTestBundle.load());

  group('the form on its own', () {
    late AppDatabase db;
    late TodoRepository todos;
    setUp(() {
      db = AppDatabase(NativeDatabase.memory());
      todos = TodoRepository(db, todoSyncTable(db));
    });
    tearDown(() => db.close());

    test('a new todo is saved with what the form holds, trimmed', () async {
      final form = TodoFormCubit(todos: todos);
      addTearDown(form.close);
      form
        ..title.text = '  Buy oat milk  '
        ..description.text = ' before six '
        ..setPriority(2)
        ..setDueDate(DateTime.utc(2026, 10, 1));

      expect(await form.save(), isTrue);
      final saved = (await todos.getAll()).single;
      expect(saved.title, 'Buy oat milk');
      expect(saved.description, 'before six');
      expect(saved.priority, 2);
      expect(saved.dueDate, DateTime.utc(2026, 10, 1));
    });

    test('a title that is empty, or longer than the table stores, is not '
        'saved, and the form says why', () async {
      final form = TodoFormCubit(todos: todos);
      addTearDown(form.close);

      expect(await form.save(), isFalse);
      expect(form.value.titleError, 'A todo needs a title');

      form.title.text = '😀' * 200;
      expect(await form.save(), isFalse);
      expect(form.value.titleError, startsWith('Too long to store'));
      expect(await todos.getAll(), isEmpty);

      form.title.text = 'Fine';
      expect(form.value.titleError, isNull, reason: 'typing clears it');
    });

    test('a title with a NUL in it is not saved, and the form says what the '
        'writer said; a byte order mark at its start is trimmed', () async {
      final form = TodoFormCubit(todos: todos);
      addTearDown(form.close);

      form.title.text = 'pasted\u0000title';
      expect(await form.save(), isFalse);
      expect(
        form.value.failure,
        startsWith(
          'Not saved: Invalid argument(s) (title): has a NUL (U+0000) at '
          'index 6 of 12.',
        ),
      );
      expect(await todos.getAll(), isEmpty);

      form.title.text = '\uFEFFfrom a file';
      expect(await form.save(), isTrue);
      expect((await todos.getAll()).single.title, 'from a file');
    });

    test('an edit keeps a draft for its tab while it differs from the todo; '
        'saved or cancelled, the draft goes', () async {
      final drafts = DemoDrafts();
      addTearDown(drafts.close);
      final todo = await todos.create(title: 'Call Ann');
      final tabId = TodoDetailRoute(id: todo.id).tabId;
      var form = TodoFormCubit(
        todos: todos,
        todo: todo,
        drafts: drafts,
        tabId: tabId,
      );

      form.title.text = 'Call Ann back';
      expect(drafts.of(tabId)?.label, 'Call Ann back');
      form.title.text = 'Call Ann';
      expect(drafts.isDirty(tabId), isFalse, reason: 'the same as the todo');

      form.setPriority(1);
      expect(drafts.isDirty(tabId), isTrue);
      await form.close();

      // Opened again, the form finds the draft.
      form = TodoFormCubit(
        todos: todos,
        todo: todo,
        drafts: drafts,
        tabId: tabId,
      );
      expect(form.value.values.priority, 1);
      expect(await form.save(), isTrue);
      expect(drafts.isDirty(tabId), isFalse);
      expect((await todos.getById(todo.id))!.priority, 1);

      form.setPriority(5);
      expect(drafts.isDirty(tabId), isTrue);
      form.cancel();
      expect(drafts.isDirty(tabId), isFalse);
      await form.close();
    });
  });

  testWidgets('a todo that cannot be saved says why, and the form can be used '
      'again', (tester) async {
    final db = AppDatabase(NativeDatabase.memory().interceptWith(_FullDisk()));
    final form = TodoFormCubit(todos: TodoRepository(db, todoSyncTable(db)));
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light(),
        home: Scaffold(
          body: BlocSignalProvider<TodoFormCubit>.value(
            value: form,
            child: const TodoFormSheet(),
          ),
        ),
      ),
    );

    await tester.enterText(
      find.widgetWithText(TextField, 'Title'),
      'Groceries',
    );
    await TestApp.drive(tester, form.save());
    await tester.pump();

    expect(find.text('Not saved: Bad state: the disk is full'), findsOneWidget);
    // The form is still there, and Save is a button again, not a spinner.
    expect(find.text('New todo'), findsOneWidget);
    expect(
      tester
          .widget<FilledButton>(find.widgetWithText(FilledButton, 'Save'))
          .onPressed,
      isNotNull,
    );

    await tester.pumpWidget(const SizedBox());
    await TestApp.drive(tester, form.close());
    await TestApp.drive(tester, db.close());
  });

  testWidgets('a title stops at what the table stores, and the todo is saved', (
    tester,
  ) async {
    final app = TestApp(bundle: bundle, signedIn: 'alice');
    await app.pump(tester, location: '/app/todos/new');

    await tester.enterText(find.widgetWithText(TextField, 'Title'), 'x' * 300);
    await tester.pump();
    // Typing stopped at the limit, and the counter says where it is.
    expect(find.text('255/255'), findsOneWidget);

    await tester.tap(find.widgetWithText(FilledButton, 'Save'));
    await app.settle(tester);
    await tester.pump(const Duration(seconds: 1));

    final saved = await TestApp.drive(
      tester,
      app.session.value.session!.todos.getAll(),
    );
    expect(saved.single.title, 'x' * 255);
    expect(app.location.path, '/app/todos');

    await app.close(tester);
  });

  testWidgets('an edit closed without saving stays with its tab — marked, '
      'and found again by the sheet — until it is saved', (tester) async {
    final app = TestApp(bundle: bundle, signedIn: 'alice');
    await app.pump(tester, location: '/app/todos');
    final todos = app.session.value.session!.todos;
    final todo = await TestApp.drive(tester, todos.create(title: 'Call Ann'));
    final tabId = '/app/todos/${todo.id}';

    await TestApp.drive(
      tester,
      app.coordinator.routerDelegate.setNewRoutePath(Uri.parse('$tabId/edit')),
    );
    await app.settle(tester);
    await tester.enterText(
      find.widgetWithText(TextField, 'Title'),
      'Call Ann about the lease',
    );
    await tester.pump();

    // The browser's back: the sheet goes, the edit stays.
    await TestApp.drive(
      tester,
      app.coordinator.routerDelegate.setNewRoutePath(Uri.parse(tabId)),
    );
    await app.settle(tester);
    await tester.pump(const Duration(seconds: 1));
    expect(app.location.path, tabId);
    expect(find.byType(TodoFormSheet), findsNothing);
    expect(DI.drafts.isDirty(tabId), isTrue);
    expect(DemoWindowFinder.appTab(tester, tabId).dirty, isTrue);
    expect(
      DemoWindowFinder.appTab(tester, tabId).label,
      'Call Ann about the lease',
    );

    await tester.tap(find.byTooltip('Edit'));
    await app.settle(tester);
    expect(
      find.descendant(
        of: find.byType(TodoFormSheet),
        matching: find.text('Call Ann about the lease'),
      ),
      findsOneWidget,
    );

    await tester.tap(find.widgetWithText(FilledButton, 'Save'));
    await app.settle(tester);
    await tester.pump(const Duration(seconds: 1));
    expect(DI.drafts.isDirty(tabId), isFalse);
    expect(DemoWindowFinder.appTab(tester, tabId).dirty, isFalse);
    expect(
      (await TestApp.drive(tester, todos.getById(todo.id)))!.title,
      'Call Ann about the lease',
    );

    await app.close(tester);
  });
}
