import 'package:docs_example/config/router/app_route.dart';
import 'package:docs_example/config/router/coordinator.dart';
import 'package:docs_example/config/router/rules/sign_in_required_rule.dart';
import 'package:docs_example/config/router/stacked_route.dart';
import 'package:docs_example/design/design.dart';
import 'package:docs_example/features/demo/views/close_tab_dialog_view.dart';
import 'package:docs_example/features/demo/views/demo_tabs_view.dart';
import 'package:docs_example/features/demo/views/demo_view.dart';
import 'package:docs_example/features/lab/views/lab_new_item_sheet_view.dart';
import 'package:docs_example/features/lab/views/search_lab_view.dart';
import 'package:docs_example/features/notes/views/note_delete_dialog_view.dart';
import 'package:docs_example/features/notes/views/note_detail_view.dart';
import 'package:docs_example/features/notes/views/note_edit_sheet_view.dart';
import 'package:docs_example/features/notes/views/note_new_sheet_view.dart';
import 'package:docs_example/features/notes/views/notes_view.dart';
import 'package:docs_example/features/search/views/search_item_sheet_view.dart';
import 'package:docs_example/features/search/views/search_tab_view.dart';
import 'package:docs_example/features/session/views/another_user_sheet_view.dart';
import 'package:docs_example/features/session/views/forget_user_dialog_view.dart';
import 'package:docs_example/features/session/views/user_sheet_view.dart';
import 'package:docs_example/features/sync/views/item_sync_sheet_view.dart';
import 'package:docs_example/features/sync/views/sync_discard_dialog_view.dart';
import 'package:docs_example/features/sync/views/sync_panel_sheet_view.dart';
import 'package:docs_example/features/todos/views/todo_conflict_dialog_view.dart';
import 'package:docs_example/features/todos/views/todo_delete_dialog_view.dart';
import 'package:docs_example/features/todos/views/todo_detail_view.dart';
import 'package:docs_example/features/todos/views/todo_edit_sheet_view.dart';
import 'package:docs_example/features/todos/views/todo_new_sheet_view.dart';
import 'package:docs_example/features/todos/views/todos_view.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zenrouter/zenrouter.dart';

import '../../helpers/docs_bundle.dart';
import '../../helpers/test_app.dart';
import '../../helpers/test_coordinator.dart';

/// Every sheet and dialog of the demo is a route over its window, and each
/// keeps the four contracts: its URL reads back to it; it lies on the
/// demo's stack over the window, named for the log, and closing it gives
/// its history entry back; pushed in the app it covers the tab on screen
/// and changes nothing below; opened by its URL — a link, a refresh — it
/// brings the tab it belongs to beneath it. And it needs somebody signed
/// in.
void main() {
  late DocsTestBundle bundle;
  setUpAll(() => bundle = DocsTestBundle.load());

  /// Each route, its URL, the route beneath it when opened from that URL,
  /// and whether it is a sheet (or a dialog) the reader may dismiss.
  final routes = <(AppRoute, String, AppRoute, bool)>[
    (UserSheetRoute(), '/app/user', TodosTab(), true),
    (AnotherUserSheetRoute(), '/app/users/new', TodosTab(), true),
    (
      ForgetUserDialogRoute(userId: 'alice'),
      '/app/users/alice/forget',
      TodosTab(),
      true,
    ),
    (TodoNewSheetRoute(), '/app/todos/new', TodosTab(), true),
    (
      TodoEditSheetRoute(id: '42'),
      '/app/todos/42/edit',
      TodoDetailRoute(id: '42'),
      true,
    ),
    (
      TodoConflictDialogRoute(id: '42'),
      '/app/todos/42/conflict',
      TodoDetailRoute(id: '42'),
      false,
    ),
    (
      ItemSyncSheetRoute(kind: 'todos', id: '42'),
      '/app/todos/42/sync',
      TodoDetailRoute(id: '42'),
      true,
    ),
    (
      TodoDeleteDialogRoute(id: '42'),
      '/app/todos/42/delete',
      TodoDetailRoute(id: '42'),
      true,
    ),
    (
      CloseTabDialogRoute(tab: TodoDetailRoute(id: '42')),
      '/app/todos/42/close',
      TodoDetailRoute(id: '42'),
      true,
    ),
    (NoteNewSheetRoute(), '/app/notes/new', NotesTab(), true),
    (
      NoteEditSheetRoute(id: '7'),
      '/app/notes/7/edit',
      NoteDetailRoute(id: '7'),
      true,
    ),
    (
      NoteDeleteDialogRoute(id: '7'),
      '/app/notes/7/delete',
      NoteDetailRoute(id: '7'),
      true,
    ),
    (
      CloseTabDialogRoute(tab: NoteDetailRoute(id: '7')),
      '/app/notes/7/close',
      NoteDetailRoute(id: '7'),
      true,
    ),
    (
      ItemSyncSheetRoute(kind: 'notes', id: '7'),
      '/app/notes/7/sync',
      NoteDetailRoute(id: '7'),
      true,
    ),
    (SyncPanelSheetRoute(), '/app/sync', TodosTab(), true),
    (
      SearchItemSheetRoute(kind: 'quotes', id: 'q1'),
      '/app/search/items/quotes/q1',
      SearchTab(),
      true,
    ),
    (LabNewItemSheetRoute(), '/app/lab/search/new', SearchLabRoute(), true),
    (
      SyncDiscardDialogRoute(),
      '/app/sync/discard',
      SyncPanelSheetRoute(),
      true,
    ),
  ];

  group('on their own', () {
    for (final (route, url, parent, dismissible) in routes) {
      test('$url reads back to its route, lies over the window, and needs '
          'somebody signed in', () async {
        final coordinator = AppCoordinator();
        addTearDown(coordinator.dispose);
        expect(route.toUri().toString(), url);
        final parsed = await coordinator.parseRouteFromUri(Uri.parse(url));
        expect(parsed, route);
        expect(parsed!.toUri().toString(), url);

        expect(route, isA<RequiresSignIn>());
        expect(route.layout, DemoLayout);
        final stacked = route as StackedRoute;
        expect(stacked.parent, parent);
        expect(stacked.deeplinkStrategy, DeeplinkStrategy.custom);
        switch (route) {
          case final RouteSheet sheet:
            expect(sheet.dismissible, dismissible);
          case final RouteDialog dialog:
            expect(dialog.dismissible, dismissible);
          case _:
            fail('$route is neither a sheet nor a dialog');
        }
      });

      testWidgets('$url is presented as the design\'s page, under its name', (
        tester,
      ) async {
        final coordinator = AppCoordinator();
        addTearDown(coordinator.dispose);
        late Page<void> page;
        await tester.pumpWidget(
          Builder(
            builder: (context) {
              page = (route as RouteTransition)
                  .transition<AppRoute>(coordinator)
                  .pageBuilder(context, ValueKey(route), const SizedBox());
              return const SizedBox();
            },
          ),
        );
        expect(
          page,
          route is RouteSheet
              ? isA<AppSheetPage<void>>()
              : isA<AppDialogPage<void>>(),
        );
        expect(page.name, switch (route) {
          final RouteSheet sheet => sheet.sheetName,
          final RouteDialog dialog => dialog.dialogName,
          _ => null,
        });
      });

      test('$url, closed, gives its history entry back', () {
        final coordinator = TestCoordinator();
        addTearDown(coordinator.dispose);
        route.onDidPop(null, coordinator);
        expect(
          coordinator.consumeHistoryIntent(),
          NavigationHistoryIntent.replace,
        );
      });
    }
  });

  group('in the app', () {
    for (final (route, url, parent, _) in routes) {
      testWidgets('pushed over another tab, $url covers it and changes '
          'nothing below', (tester) async {
        final app = TestApp(bundle: bundle, signedIn: 'alice');
        await app.pump(tester, location: '/app/notes');

        final pushed = route is SyncDiscardDialogRoute
            ? [SyncPanelSheetRoute(), route]
            : [route];
        for (final next in pushed) {
          await TestApp.drive(tester, app.coordinator.pushSilently(next));
          await app.settle(tester);
        }

        expect(tester.takeException(), isNull);
        expect(app.location.path, url);
        expect(app.coordinator.module.demoPath.stack, [
          isA<DemoTabsLayout>(),
          ...pushed,
        ]);
        expect(app.coordinator.module.demoTabs.activeRoute, NotesTab());
        expect(app.coordinator.module.demoTabs.opened, isEmpty);

        await app.close(tester);
      });

      testWidgets('opened by its URL, $url brings its tab beneath it', (
        tester,
      ) async {
        final app = TestApp(bundle: bundle, signedIn: 'alice');
        await app.pump(tester, location: url);

        expect(tester.takeException(), isNull);
        expect(app.location.path, url);
        final demo = app.coordinator.module.demoPath.stack;
        expect(demo.first, isA<DemoTabsLayout>());
        expect(demo.last, route);
        final tab = switch (parent) {
          final DemoTab tab => tab,
          _ => TodosTab(),
        };
        expect(app.coordinator.module.demoTabs.activeRoute, tab);

        await app.close(tester);
      });

      testWidgets('signed out, $url asks who is signing in, and knows the '
          'way back', (tester) async {
        final app = TestApp(bundle: bundle);
        await app.pump(tester, location: url);

        expect(app.location.path, '/app/sign-in');
        expect(app.location.queryParameters['next'], url);

        await app.close(tester);
      });
    }
  });
}
