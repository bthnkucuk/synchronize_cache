@Tags(['widget'])
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:todo_advanced_frontend/database/database.dart';
import 'package:todo_advanced_frontend/repositories/note_repository.dart';
import 'package:todo_advanced_frontend/repositories/todo_repository.dart';
import 'package:todo_advanced_frontend/sync/note_sync.dart';
import 'package:todo_advanced_frontend/sync/todo_sync.dart';
import 'package:todo_advanced_frontend/ui/screens/note_edit_screen.dart';
import 'package:todo_advanced_frontend/ui/screens/todo_edit_screen.dart';

import '../helpers/test_database.dart';

/// The edit forms against what the local database can hold: a title stops
/// where the table stops it, and a save that fails says so instead of
/// spinning for good.
void main() {
  late AppDatabase db;
  late TodoRepository todos;
  late NoteRepository notes;

  setUp(() {
    db = createTestDatabase();
    todos = TodoRepository(db, todoSyncTable(db));
    notes = NoteRepository(db, noteSyncTable(db));
  });

  tearDown(() => db.close());

  /// [screen] pushed over a home page, the way the lists open it — a save
  /// pops back.
  Future<void> open(WidgetTester tester, Widget screen) async {
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          Provider<TodoRepository>.value(value: todos),
          Provider<NoteRepository>.value(value: notes),
        ],
        child: MaterialApp(
          home: Builder(
            builder: (context) => TextButton(
              onPressed: () => Navigator.push(
                context,
                MaterialPageRoute<void>(builder: (_) => screen),
              ),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
  }

  Finder titleField() => find.widgetWithText(TextFormField, 'Title');

  testWidgets('a todo title stops at what the table stores, and the todo is '
      'saved', (tester) async {
    await open(tester, const TodoEditScreen());

    await tester.enterText(titleField(), 'x' * 300);
    await tester.pump();
    // Typing stopped at the limit, and the counter says where it is.
    expect(find.text('255/255'), findsOneWidget);

    await tester.tap(find.byTooltip('Save'));
    await tester.pumpAndSettle();

    final saved = await todos.getAll();
    expect(saved.single.title, 'x' * 255);
    expect(find.textContaining('Error'), findsNothing);
  });

  testWidgets('a note title stops at what the table stores, and the note is '
      'saved', (tester) async {
    await open(tester, const NoteEditScreen());

    await tester.enterText(titleField(), 'x' * 300);
    await tester.pump();
    expect(find.text('255/255'), findsOneWidget);

    await tester.tap(find.byTooltip('Save'));
    await tester.pumpAndSettle();

    final saved = await notes.getAll();
    expect(saved.single.title, 'x' * 255);
  });

  testWidgets('a note that cannot be saved says why, and the form can be '
      'used again', (tester) async {
    notes = _RefusingNotes(db);
    await open(tester, const NoteEditScreen());

    await tester.enterText(titleField(), 'Groceries');
    await tester.tap(find.byTooltip('Save'));
    await tester.pumpAndSettle();

    expect(find.text('Not saved: Bad state: the disk is full'), findsOneWidget);
    // The form is still there, and Save is a button again, not a spinner.
    expect(find.text('New note'), findsOneWidget);
    expect(find.byTooltip('Save'), findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsNothing);
  });
}

/// A repository whose writes fail, the way a full disk makes them fail.
final class _RefusingNotes extends NoteRepository {
  _RefusingNotes(AppDatabase db) : super(db, noteSyncTable(db));

  @override
  Future<Note> create({
    required String title,
    String? body,
    bool pinned = false,
  }) => Future.error(StateError('the disk is full'));
}
