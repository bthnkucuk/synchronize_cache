import 'package:docs_example/database/database.dart';
import 'package:docs_example/features/demo/views/demo_tabs_view.dart';
import 'package:docs_example/features/notes/views/note_delete_dialog_view.dart';
import 'package:docs_example/features/notes/views/note_detail_view.dart';
import 'package:docs_example/features/notes/views/note_edit_sheet_view.dart';
import 'package:docs_example/features/notes/views/note_new_sheet_view.dart';
import 'package:docs_example/features/notes/views/notes_view.dart';
import 'package:docs_example/features/notes/widgets/note_form.dart';
import 'package:docs_example/features/session/data/session.dart';
import 'package:docs_example/features/sync/widgets/sync_state_chip.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../helpers/demo_window.dart';
import '../../helpers/docs_bundle.dart';
import '../../helpers/test_app.dart';

/// The notes in the demo's window — the second synced kind: the list as it
/// changes, a note in a tab of its own with the text of its attachment,
/// and the sheets and the dialog over the window. Ported from
/// the earlier demo's note screens and their tests.
void main() {
  late DocsTestBundle bundle;
  setUpAll(() => bundle = DocsTestBundle.load());

  Future<(TestApp, Session)> open(
    WidgetTester tester, {
    String location = '/app/notes',
  }) async {
    final app = TestApp(bundle: bundle, signedIn: 'alice');
    await app.pump(tester, location: location);
    return (app, app.session.value.session!);
  }

  Future<T> write<T>(WidgetTester tester, TestApp app, Future<T> work) async {
    final value = await TestApp.drive(tester, work);
    await app.settle(tester);
    return value;
  }

  Finder inList(Finder finder) =>
      find.descendant(of: find.byType(NotesView), matching: finder);

  testWidgets('an empty list says so; a note written shows at once, with its '
      'chip, and pinned it comes first', (tester) async {
    final (app, session) = await open(tester);
    expect(inList(find.text('No notes yet')), findsOneWidget);

    final older = await write(
      tester,
      app,
      session.notes.create(title: 'Older', body: 'written first'),
    );
    await write(tester, app, session.notes.create(title: 'Newer'));
    expect(inList(find.text('written first')), findsOneWidget);
    expect(inList(find.byType(SyncStateChip)), findsNWidgets(2));
    expect(inList(find.text('Only on this device')), findsNWidgets(2));

    List<String?> order() => [
      for (final text in tester.widgetList<Text>(
        inList(find.textContaining(RegExp(r'^(Older|Newer)$'))),
      ))
        text.data,
    ];
    expect(order(), ['Newer', 'Older']);

    await tester.tap(inList(find.byTooltip('Pin')).last);
    await app.settle(tester);
    expect(order(), ['Older', 'Newer']);
    expect(inList(find.text('PINNED')), findsOneWidget);
    expect(
      (await TestApp.drive(tester, session.notes.getById(older.id)))!.pinned,
      isTrue,
    );

    await app.close(tester);
  });

  testWidgets('a row opens its note in a tab of its own; its attachment\'s '
      'text is downloaded there, with the user\'s token', (tester) async {
    final (app, session) = await open(tester);
    await write(
      tester,
      app,
      session.db
          .into(session.db.notes)
          .insert(
            Note(
              id: 'n1',
              title: 'Marble hearing',
              body: 'Minutes to follow.',
              attachmentUrl: 'http://backend.test/attachments/n1',
              updatedAt: DateTime.utc(2026, 4),
            ).toInsertable(),
          ),
    );
    expect(inList(find.text('ATTACHMENT')), findsOneWidget);

    await tester.tap(inList(find.text('Marble hearing')));
    await app.settle(tester);

    expect(app.location.path, '/app/notes/n1');
    expect(
      DemoWindowFinder.appTab(tester, '/app/notes/n1').label,
      'Marble hearing',
    );
    Finder inTab(Finder finder) =>
        find.descendant(of: find.byType(NoteDetailView), matching: finder);
    expect(inTab(find.text('Minutes to follow.')), findsOneWidget);
    expect(
      inTab(find.text('The transcript of n1 mentions kestanelik.')),
      findsOneWidget,
    );
    // The page and the search engine, which indexes the text, both
    // downloaded it — each with alice's token.
    expect(app.backend.callersOf('/attachments'), isNotEmpty);
    expect(app.backend.callersOf('/attachments'), everyElement('alice'));

    await app.close(tester);
  });

  testWidgets('an attachment that cannot be downloaded says why, and can be '
      'tried again', (tester) async {
    final (app, session) = await open(tester);
    await write(
      tester,
      app,
      session.db
          .into(session.db.notes)
          .insert(
            Note(
              id: 'n2',
              title: 'Offline note',
              attachmentUrl: 'http://backend.test/attachments/n2',
              updatedAt: DateTime.utc(2026, 4),
            ).toInsertable(),
          ),
    );
    app.backend.reachable = false;
    await TestApp.drive(tester, DemoTabs.open(NoteDetailRoute(id: 'n2')));
    await app.settle(tester);
    expect(find.text('The attachment could not be downloaded'), findsOneWidget);

    app.backend.reachable = true;
    await tester.tap(find.text('Download again'));
    await app.settle(tester);
    expect(
      find.text('The transcript of n2 mentions kestanelik.'),
      findsOneWidget,
    );

    await app.close(tester);
  });

  testWidgets('"New note" opens its sheet over the window; the title stops '
      'at what the table stores; saved, the note is on the list', (
    tester,
  ) async {
    final (app, session) = await open(tester);

    await tester.tap(find.byType(FloatingActionButton));
    await app.settle(tester);
    expect(app.location.path, '/app/notes/new');
    expect(app.coordinator.module.demoPath.stack, [
      isA<DemoTabsLayout>(),
      NoteNewSheetRoute(),
    ]);

    await tester.enterText(find.widgetWithText(TextField, 'Title'), 'x' * 300);
    await tester.pump();
    expect(find.text('255/255'), findsOneWidget);
    await tester.tap(find.text('Pinned'));
    await tester.tap(find.widgetWithText(FilledButton, 'Save'));
    await app.settle(tester);
    await tester.pump(const Duration(seconds: 1));

    final saved = (await TestApp.drive(tester, session.notes.getAll())).single;
    expect(saved.title, 'x' * 255);
    expect(saved.pinned, isTrue);
    expect(app.location.path, '/app/notes');

    await app.close(tester);
  });

  testWidgets('the edit sheet opens from the note\'s tab; an edit left '
      'unsaved stays with the tab; saved, the note changes', (tester) async {
    final (app, session) = await open(tester);
    final note = await write(tester, app, session.notes.create(title: 'Plan'));
    final tabId = '/app/notes/${note.id}';
    await TestApp.drive(tester, DemoTabs.open(NoteDetailRoute(id: note.id)));
    await app.settle(tester);

    await tester.tap(find.byTooltip('Edit'));
    await app.settle(tester);
    expect(app.coordinator.module.demoPath.stack, [
      isA<DemoTabsLayout>(),
      NoteEditSheetRoute(id: note.id),
    ]);
    await tester.enterText(find.widgetWithText(TextField, 'Body'), 'Step one');
    await tester.pump();
    expect(DemoWindowFinder.appTab(tester, tabId).dirty, isTrue);

    await tester.tap(find.widgetWithText(FilledButton, 'Save'));
    await app.settle(tester);
    await tester.pump(const Duration(seconds: 1));
    expect(DemoWindowFinder.appTab(tester, tabId).dirty, isFalse);
    expect(
      (await TestApp.drive(tester, session.notes.getById(note.id)))!.body,
      'Step one',
    );
    expect(find.byType(NoteFormSheet), findsNothing);

    await app.close(tester);
  });

  testWidgets('its bin asks first; deleting closes the note\'s tab', (
    tester,
  ) async {
    final (app, session) = await open(tester);
    final note = await write(tester, app, session.notes.create(title: 'Scrap'));
    await TestApp.drive(tester, DemoTabs.open(NoteDetailRoute(id: note.id)));
    await app.settle(tester);

    await tester.tap(find.byTooltip('Delete'));
    await app.settle(tester);
    expect(app.coordinator.module.demoPath.stack, [
      isA<DemoTabsLayout>(),
      NoteDeleteDialogRoute(id: note.id),
    ]);
    expect(find.text('Delete “Scrap”?'), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, 'Delete'));
    await app.settle(tester);

    expect(app.coordinator.module.demoTabs.opened, isEmpty);
    expect(app.location.path, '/app/notes');
    expect(inList(find.text('Scrap')), findsNothing);

    await TestApp.letToastsGo(tester);
    await app.close(tester);
  });
}
