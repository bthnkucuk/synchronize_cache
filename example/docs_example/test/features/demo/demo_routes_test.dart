import 'package:docs_example/config/router/app_route.dart';
import 'package:docs_example/config/router/coordinator.dart';
import 'package:docs_example/config/router/module.dart';
import 'package:docs_example/config/router/rules/sign_in_required_rule.dart';
import 'package:docs_example/config/router/stacked_route.dart';
import 'package:docs_example/features/demo/views/demo_tabs_view.dart';
import 'package:docs_example/features/demo/views/demo_view.dart';
import 'package:docs_example/features/lab/views/lab_view.dart';
import 'package:docs_example/features/lab/views/search_lab_view.dart';
import 'package:docs_example/features/lab/views/sync_lab_view.dart';
import 'package:docs_example/features/lab/views/users_lab_view.dart';
import 'package:docs_example/features/notes/views/note_detail_view.dart';
import 'package:docs_example/features/notes/views/notes_view.dart';
import 'package:docs_example/features/search/views/search_tab_view.dart';
import 'package:docs_example/features/session/views/another_user_sheet_view.dart';
import 'package:docs_example/features/session/views/forget_user_dialog_view.dart';
import 'package:docs_example/features/sync_log/views/sync_log_view.dart';
import 'package:docs_example/features/todos/views/todo_detail_view.dart';
import 'package:docs_example/features/todos/views/todos_view.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zenrouter/zenrouter.dart';

/// The demo's routes on their own: the tabs of the tabs' layout, and the
/// pages, the sheet and the dialog over them — each with the tab it lies
/// over when it is opened from its URL.
void main() {
  late AppCoordinator coordinator;
  setUp(() => coordinator = AppCoordinator());
  tearDown(() => coordinator.dispose());

  test("the tabs are the tabs' layout's, in the manifest's order, and need "
      'somebody signed in', () {
    final tabs = coordinator.module.demoTabs.stack;
    expect(tabs, [TodosTab(), NotesTab(), SearchTab(), LabTab(), SyncLogTab()]);
    expect(tabs.map((tab) => tab.toUri().path), [
      for (final id in demoTabIds) appLocation(id).path,
    ]);
    for (final tab in tabs) {
      expect(tab.layout, DemoTabsLayout, reason: '$tab');
      expect(tab, isA<RequiresSignIn>(), reason: '$tab');
      // Opened from its URL, a tab closes what lies over the tabs.
      expect(tab, isA<DemoTab>(), reason: '$tab');
      expect(
        (tab as DemoTab).deeplinkStrategy,
        DeeplinkStrategy.custom,
        reason: '$tab',
      );
    }
  });

  test('a page, a sheet or a dialog over a tab names its tab, lies on the '
      "demo's stack, and needs somebody signed in", () {
    final over = <AppRoute, AppRoute>{
      TodoDetailRoute(id: '1'): TodosTab(),
      NoteDetailRoute(id: '1'): NotesTab(),
      SyncLabRoute(): LabTab(),
      SearchLabRoute(): LabTab(),
      UsersLabRoute(): LabTab(),
      AnotherUserSheetRoute(): TodosTab(),
      ForgetUserDialogRoute(userId: 'alice'): TodosTab(),
    };
    for (final MapEntry(key: route, value: tab) in over.entries) {
      final stacked = route as StackedRoute;
      expect(stacked.parent, tab, reason: '$route');
      // Opened from its URL, it brings its tab beneath it.
      expect(
        stacked.deeplinkStrategy,
        DeeplinkStrategy.custom,
        reason: '$route',
      );
      expect(route.layout, DemoLayout, reason: '$route');
      expect(route, isA<RequiresSignIn>(), reason: '$route');
    }
  });

  test('a detail is its id; a dialog about a user is that user', () {
    expect(TodoDetailRoute(id: '1'), TodoDetailRoute(id: '1'));
    expect(TodoDetailRoute(id: '1'), isNot(TodoDetailRoute(id: '2')));
    expect(NoteDetailRoute(id: '7').toUri().toString(), '/app/notes/7');
    expect(
      ForgetUserDialogRoute(userId: 'alice'),
      isNot(ForgetUserDialogRoute(userId: 'bob')),
    );
  });

  test('the sheet and the dialog read back from their URLs', () async {
    for (final route in [
      AnotherUserSheetRoute(),
      ForgetUserDialogRoute(userId: 'alice'),
    ]) {
      final parsed = await coordinator.parseRouteFromUri(route.toUri());
      expect(parsed, route);
      expect(parsed!.toUri(), route.toUri());
    }
    expect(
      ForgetUserDialogRoute(userId: 'alice').toUri().toString(),
      '/app/users/alice/forget',
    );
    expect(AnotherUserSheetRoute().toUri().toString(), '/app/users/new');
  });

  test('/app is a redirect, not a screen', () {
    expect(DemoIndexRoute().layout, DemoLayout);
    expect(DemoIndexRoute().toUri().toString(), '/app');
  });
}
