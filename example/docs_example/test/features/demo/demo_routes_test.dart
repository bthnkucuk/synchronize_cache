import 'package:docs_example/config/router/app_route.dart';
import 'package:docs_example/config/router/coordinator.dart';
import 'package:docs_example/config/router/module.dart';
import 'package:docs_example/config/router/rules/sign_in_required_rule.dart';
import 'package:docs_example/config/router/stacked_route.dart';
import 'package:docs_example/features/demo/model/demo_section.dart';
import 'package:docs_example/features/demo/views/close_tab_dialog_view.dart';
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
import 'package:docs_example/features/session/views/user_sheet_view.dart';
import 'package:docs_example/features/sync_log/views/sync_log_view.dart';
import 'package:docs_example/features/tables/views/tables_view.dart';
import 'package:docs_example/features/todos/views/todo_detail_view.dart';
import 'package:docs_example/features/todos/views/todos_view.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zenrouter/zenrouter.dart';

import '../../helpers/demo_window.dart';

/// The demo's routes on their own: the tabs of the tabs' layout, and the
/// pages, the sheet and the dialog over them — each with the tab it lies
/// over when it is opened from its URL.
void main() {
  late AppCoordinator coordinator;
  setUp(() async {
    coordinator = AppCoordinator();
    // The sections are pinned when the demo starts.
    await coordinator.module.demo.start();
  });
  tearDown(() => coordinator.dispose());

  test("the sections are the window's pinned tabs, in the manifest's order, "
      'and need somebody signed in', () {
    final tabs = coordinator.module.demoTabs.pinned;
    expect(tabs, [
      TodosTab(),
      NotesTab(),
      SearchTab(),
      LabTab(),
      SyncLogTab(),
      TablesTab(),
    ]);
    expect(tabs.map((tab) => tab.toUri().path), [
      for (final id in demoTabIds) appLocation(id).path,
    ]);
    for (final tab in tabs) {
      expect(tab.layout, DemoTabsLayout, reason: '$tab');
      expect(tab, isA<RequiresSignIn>(), reason: '$tab');
      // Opened from its URL, a tab closes what lies over the window.
      expect(tab, isA<DemoTab>(), reason: '$tab');
      expect(tab, isNot(isA<DemoItemTab>()), reason: '$tab');
      expect(
        (tab as DemoTab).deeplinkStrategy,
        DeeplinkStrategy.custom,
        reason: '$tab',
      );
    }
  });

  test('an item opens in a closable tab of its own: on the window, in its '
      'section, needing somebody signed in', () {
    final items = <AppRoute, DemoSection>{
      TodoDetailRoute(id: '1'): DemoSection.todos,
      NoteDetailRoute(id: '1'): DemoSection.notes,
      SyncLabRoute(): DemoSection.lab,
      SearchLabRoute(): DemoSection.lab,
      UsersLabRoute(): DemoSection.lab,
    };
    for (final MapEntry(key: route, value: section) in items.entries) {
      expect(route, isA<DemoItemTab>(), reason: '$route');
      expect((route as DemoItemTab).section, section, reason: '$route');
      expect(route.layout, DemoTabsLayout, reason: '$route');
      expect(route.deeplinkStrategy, DeeplinkStrategy.custom);
      expect(route, isA<RequiresSignIn>(), reason: '$route');
    }
    // Only a todo and a note hold unsaved edits, and ask before closing.
    expect(
      TodoDetailRoute(id: '1').closeLocation.toString(),
      '/app/todos/1/close',
    );
    expect(
      NoteDetailRoute(id: '1').closeLocation.toString(),
      '/app/notes/1/close',
    );
    expect(SyncLabRoute().closeLocation, isNull);
  });

  test('a sheet or a dialog over the window names its tab, lies on the '
      "demo's stack, and needs somebody signed in", () {
    final over = <AppRoute, AppRoute>{
      UserSheetRoute(): TodosTab(),
      AnotherUserSheetRoute(): TodosTab(),
      ForgetUserDialogRoute(userId: 'alice'): TodosTab(),
      CloseTabDialogRoute(tab: TodoDetailRoute(id: '1')): TodoDetailRoute(
        id: '1',
      ),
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

  test('the sheets and the dialogs read back from their URLs', () async {
    for (final route in [
      UserSheetRoute(),
      AnotherUserSheetRoute(),
      ForgetUserDialogRoute(userId: 'alice'),
      CloseTabDialogRoute(tab: NoteDetailRoute(id: '7')),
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
