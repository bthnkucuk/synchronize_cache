import 'dart:async';

import 'package:docs_example/design/design.dart';
import 'package:docs_example/features/demo/views/demo_tabs_view.dart';
import 'package:docs_example/features/shell/site_navigation.dart';
import 'package:docs_example/features/sync/cubit/conflict_handler.dart';
import 'package:docs_example/features/sync/views/sync_panel_sheet_view.dart';
import 'package:docs_example/features/todos/views/todo_conflict_dialog_view.dart';
import 'package:docs_example/features/todos/views/todo_new_sheet_view.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:offline_first_sync_drift/offline_first_sync_drift.dart';

import '../../helpers/demo_window.dart';
import '../../helpers/docs_bundle.dart';
import '../../helpers/stacking.dart';
import '../../helpers/test_app.dart';

/// A todo that changed here and on another device: the window asks about
/// it as soon as it may, with a dialog route no tap outside closes, and the
/// answer reaches the waiting sync. Ported from the earlier demo's conflict
/// dialog tests.
void main() {
  late DocsTestBundle bundle;
  setUpAll(() => bundle = DocsTestBundle.load());

  Conflict conflict({
    String id = 'test-id',
    String localTitle = 'Local Title',
    String serverTitle = 'Server Title',
    Object? localDescription,
    Object? serverDescription,
    bool delete = false,
    bool deletedThere = false,
  }) {
    final now = DateTime.now().toUtc();
    Map<String, Object?> todo(
      String title,
      Object? description, {
      bool done = false,
      int priority = 3,
    }) => {
      'id': id,
      'title': title,
      'description': description,
      'completed': done,
      'priority': priority,
      'updated_at': now.toIso8601String(),
    };
    return Conflict(
      kind: 'todos',
      entityId: id,
      opId: 'op-$id',
      localData: delete ? const {} : todo(localTitle, localDescription),
      serverData: {
        ...todo(serverTitle, serverDescription, done: true, priority: 1),
        if (deletedThere) 'deleted_at': now.toIso8601String(),
      },
      localTimestamp: now,
      serverTimestamp: now,
      operationType: delete ? OpType.delete : OpType.upsert,
    );
  }

  Future<(TestApp, ConflictHandler)> open(WidgetTester tester) async {
    final app = TestApp(bundle: bundle, signedIn: 'alice');
    await app.pump(tester, location: '/app/todos');
    return (app, app.session.value.session!.sync.conflicts);
  }

  Finder inDialog(Finder finder) =>
      find.descendant(of: find.byType(AlertDialog), matching: finder);

  testWidgets('a conflict opens its dialog over the window, with both '
      'versions side by side and the changed fields stamped', (tester) async {
    final (app, conflicts) = await open(tester);

    final answer = conflicts.resolve(conflict());
    await app.settle(tester);

    expect(app.location.path, '/app/todos/test-id/conflict');
    expect(app.coordinator.module.demoPath.stack, [
      isA<DemoTabsLayout>(),
      TodoConflictDialogRoute(id: 'test-id'),
    ]);
    expect(inDialog(find.text('Changed here and elsewhere')), findsOneWidget);
    expect(inDialog(find.text('Local Title')), findsWidgets);
    expect(inDialog(find.text('Server Title')), findsWidgets);
    // Title, done and priority differ; description and due date do not.
    expect(inDialog(find.text('CHANGED')), findsNWidgets(3));
    for (final label in ['Use server', 'Merge', 'Use local']) {
      expect(inDialog(find.text(label)), findsOneWidget, reason: label);
    }

    await tester.tap(find.text('Use local'));
    await app.settle(tester);
    expect(await TestApp.drive(tester, answer), isA<AcceptClient>());
    expect(conflicts.hasConflicts, isFalse);
    expect(app.location.path, '/app/todos');
    expect(
      find.descendant(
        of: DemoWindowFinder.window,
        matching: find.text('Settled: “Local Title”'),
      ),
      findsOneWidget,
    );

    await TestApp.letToastsGo(tester);
    await app.close(tester);
  });

  testWidgets('no tap outside and no back closes it: only an answer does', (
    tester,
  ) async {
    final (app, conflicts) = await open(tester);
    final answer = conflicts.resolve(conflict());
    await app.settle(tester);

    await tester.tapAt(const Offset(5, 5));
    await app.settle(tester);
    await TestApp.drive(tester, app.coordinator.tryPop());
    await app.settle(tester);
    expect(find.byType(AlertDialog), findsOneWidget);
    expect(app.location.path, '/app/todos/test-id/conflict');

    await tester.tap(find.text('Use server'));
    await app.settle(tester);
    expect(await TestApp.drive(tester, answer), isA<AcceptServer>());

    await TestApp.letToastsGo(tester);
    await app.close(tester);
  });

  testWidgets('the merge editor picks a value per field — the empty '
      'description too — and Apply merge sends exactly that', (tester) async {
    final (app, conflicts) = await open(tester);
    ConflictResolution? decided;
    unawaited(
      conflicts
          .resolve(
            conflict(
              localTitle: 'Call Ann',
              serverTitle: 'Call Ann',
              serverDescription: 'About the lease',
            ),
          )
          .then((resolution) => decided = resolution),
    );
    await app.settle(tester);

    await tester.tap(find.text('Merge'));
    await app.settle(tester);
    Finder choice(String field, String side) =>
        find.byKey(ValueKey('$field:$side'));
    expect(choice('Description', 'Local'), findsOneWidget);

    // The other device's description first, then back to none.
    for (final side in ['Server', 'Local']) {
      await tester.ensureVisible(choice('Description', side));
      await tester.tap(choice('Description', side));
      await tester.pump();
    }
    expect(
      tester.widget<AppChoiceCard>(choice('Description', 'Local')).selected,
      isTrue,
    );
    await tester.tap(find.text('Apply merge'));
    await app.settle(tester);

    expect(decided, isA<AcceptMerged>());
    final merged = (decided! as AcceptMerged).mergedData;
    expect(merged.containsKey('description'), isTrue);
    expect(merged['description'], isNull);

    await TestApp.letToastsGo(tester);
    await app.close(tester);
  });

  testWidgets('a delete made here that another device outran asks one '
      'question: delete anyway, or keep their version', (tester) async {
    final (app, conflicts) = await open(tester);
    final answer = conflicts.resolve(conflict(delete: true));
    await app.settle(tester);

    expect(
      inDialog(find.text('Deleted here, changed elsewhere')),
      findsOneWidget,
    );
    expect(inDialog(find.text('Merge')), findsNothing);

    await tester.tap(find.text('Delete anyway'));
    await app.settle(tester);
    expect(await TestApp.drive(tester, answer), isA<AcceptClient>());

    await TestApp.letToastsGo(tester);
    await app.close(tester);
  });

  // App review 2026-09-28 #3: an edit that met a deletion on the other
  // device was asked as "Changed here and elsewhere", and "Use server" said
  // "The other device's version was kept" of a todo that then vanished.
  testWidgets('an edit here that another device deleted asks whether it '
      'comes back — with this device\'s version or a merge — or goes', (
    tester,
  ) async {
    final (app, conflicts) = await open(tester);
    final answer = conflicts.resolve(conflict(deletedThere: true));
    await app.settle(tester);

    expect(
      inDialog(find.text('Edited here, deleted elsewhere')),
      findsOneWidget,
    );
    expect(
      inDialog(find.textContaining('Another device deleted it')),
      findsOneWidget,
    );
    expect(inDialog(find.text('Changed here and elsewhere')), findsNothing);
    for (final label in ['Let it go', 'Merge', 'Bring it back']) {
      expect(inDialog(find.text(label)), findsOneWidget, reason: label);
    }

    await tester.tap(find.text('Bring it back'));
    await app.settle(tester);
    expect(await TestApp.drive(tester, answer), isA<AcceptClient>());
    expect(
      find.descendant(
        of: DemoWindowFinder.window,
        matching: find.text('It comes back with your version at this sync.'),
      ),
      findsOneWidget,
    );

    await TestApp.letToastsGo(tester);
    await app.close(tester);
  });

  testWidgets('"Let it go" keeps the deletion, and says the change was '
      'dropped; a merge brings back what was picked', (tester) async {
    final (app, conflicts) = await open(tester);
    final gone = conflicts.resolve(conflict(id: 'a', deletedThere: true));
    await app.settle(tester);

    await tester.tap(find.text('Let it go'));
    await app.settle(tester);
    expect(await TestApp.drive(tester, gone), isA<AcceptServer>());
    expect(
      find.descendant(
        of: DemoWindowFinder.window,
        matching: find.text('It stays deleted; your change was dropped.'),
      ),
      findsOneWidget,
    );
    await TestApp.letToastsGo(tester);

    final merged = conflicts.resolve(conflict(id: 'b', deletedThere: true));
    await app.settle(tester);
    await tester.tap(find.text('Merge'));
    await app.settle(tester);
    await tester.tap(find.text('Bring back the merge'));
    await app.settle(tester);
    final decided = await TestApp.drive(tester, merged);
    expect(decided, isA<AcceptMerged>());
    expect((decided as AcceptMerged).mergedData['deleted_at'], isNull);

    await TestApp.letToastsGo(tester);
    await app.close(tester);
  });

  testWidgets('two conflicts are asked one after the other, each with a '
      'dialog of its own', (tester) async {
    final (app, conflicts) = await open(tester);
    final first = conflicts.resolve(conflict(id: 'a'));
    final second = conflicts.resolve(conflict(id: 'b'));
    await app.settle(tester);
    expect(app.location.path, '/app/todos/a/conflict');

    await tester.tap(find.text('Use server'));
    await app.settle(tester);
    expect(await TestApp.drive(tester, first), isA<AcceptServer>());
    expect(app.location.path, '/app/todos/b/conflict');
    expect(app.coordinator.module.demoPath.stack, [
      isA<DemoTabsLayout>(),
      TodoConflictDialogRoute(id: 'b'),
    ]);

    await tester.tap(find.text('Use local'));
    await app.settle(tester);
    expect(await TestApp.drive(tester, second), isA<AcceptClient>());
    expect(app.coordinator.module.demoPath.stack, [isA<DemoTabsLayout>()]);

    await TestApp.letToastsGo(tester);
    await app.close(tester);
  });

  testWidgets('found while the reader is in the docs, a conflict waits for '
      'them to come back to the demo', (tester) async {
    final (app, conflicts) = await open(tester);
    await TestApp.drive(tester, app.site.openSection(AppSection.docs));
    await app.settle(tester);

    final answer = conflicts.resolve(conflict());
    await app.settle(tester);
    expect(app.location.path, '/docs');
    expect(find.byType(AlertDialog), findsNothing);

    await TestApp.drive(tester, app.site.openSection(AppSection.demo));
    await app.settle(tester);
    expect(app.location.path, '/app/todos/test-id/conflict');

    await tester.tap(find.text('Use server'));
    await app.settle(tester);
    expect(await TestApp.drive(tester, answer), isA<AcceptServer>());

    await TestApp.letToastsGo(tester);
    await app.close(tester);
  });

  testWidgets('opened by its URL with nothing to decide, it says so and '
      'closes', (tester) async {
    final app = TestApp(bundle: bundle, signedIn: 'alice');
    await app.pump(tester, location: '/app/todos/42/conflict');

    expect(inDialog(find.text('Nothing to decide')), findsOneWidget);
    await tester.tap(find.text('Close'));
    await app.settle(tester);
    expect(app.location.path, '/app/todos/42');

    await app.close(tester);
  });

  // QA 2026-09-28 #6: the dialog opened over the sync panel, which stayed
  // under it — and came back after the answer, but not after a refresh. It
  // then took the panel's place, and the user saw the panel vanish at once
  // a moment after the dialog came in (2026-09-28): it opens over the panel
  // again, and the answer closes both.
  testWidgets('a conflict found while the sync panel is open asks over it: '
      'the panel stays under the question, and the answer closes both — '
      'the window, not the panel, comes back', (tester) async {
    final (app, conflicts) = await open(tester);
    await TestApp.drive(
      tester,
      app.coordinator.routerDelegate.setNewRoutePath(Uri.parse('/app/sync')),
    );
    await app.settle(tester);
    expect(app.coordinator.module.demoPath.stack, [
      isA<DemoTabsLayout>(),
      isA<SyncPanelSheetRoute>(),
    ]);

    final answer = conflicts.resolve(conflict());
    await expectStaysUnder(
      tester,
      below: find.byType(SyncPanelView),
      above: find.byType(AlertDialog),
    );

    expect(app.location.path, '/app/todos/test-id/conflict');
    expect(app.coordinator.module.demoPath.stack, [
      isA<DemoTabsLayout>(),
      isA<SyncPanelSheetRoute>(),
      TodoConflictDialogRoute(id: 'test-id'),
    ]);

    await tester.tap(find.text('Use server'));
    // The two go together, the panel never dropped under the closing
    // dialog.
    await expectStaysUnder(
      tester,
      below: find.byType(SyncPanelView),
      above: find.byType(AlertDialog),
      frames: 10,
    );
    await app.settle(tester);
    expect(await TestApp.drive(tester, answer), isA<AcceptServer>());
    expect(app.location.path, '/app/todos');
    expect(app.coordinator.module.demoPath.stack, [isA<DemoTabsLayout>()]);
    expect(find.byType(SyncPanelView), findsNothing);

    await TestApp.letToastsGo(tester);
    await app.close(tester);
  });

  testWidgets('a conflict found while another sheet is open waits for it to '
      'close, and then asks', (tester) async {
    final (app, conflicts) = await open(tester);
    await TestApp.drive(
      tester,
      app.coordinator.routerDelegate.setNewRoutePath(
        Uri.parse('/app/todos/new'),
      ),
    );
    await app.settle(tester);

    final answer = conflicts.resolve(conflict());
    await app.settle(tester);
    expect(app.location.path, '/app/todos/new');
    expect(app.coordinator.module.demoPath.stack, [
      isA<DemoTabsLayout>(),
      isA<TodoNewSheetRoute>(),
    ]);
    expect(find.byType(AlertDialog), findsNothing);

    await TestApp.drive(tester, app.coordinator.tryPop());
    await app.settle(tester);
    await tester.pump(const Duration(seconds: 1));
    expect(app.location.path, '/app/todos/test-id/conflict');
    expect(app.coordinator.module.demoPath.stack, [
      isA<DemoTabsLayout>(),
      TodoConflictDialogRoute(id: 'test-id'),
    ]);

    await tester.tap(find.text('Use local'));
    await app.settle(tester);
    expect(await TestApp.drive(tester, answer), isA<AcceptClient>());

    await TestApp.letToastsGo(tester);
    await app.close(tester);
  });
}
