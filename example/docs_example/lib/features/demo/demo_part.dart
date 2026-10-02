/// The demo app — everything under `/app` — as one library: the routes the
/// site's router binds its URLs to, and what the site asks of the demo.
///
/// `config/router/module.dart` imports it `deferred as demo_part`, and
/// nothing else in the main bundle imports it or anything only it uses. On
/// the web dart2js puts it in a part of its own — the demo's screens, its
/// session and user databases, the sync packages
/// (`offline_first_sync_drift`, its REST transport, the socket wake
/// listener) — which the browser downloads the first time a URL of `/app`
/// is opened; the landing page and the docs never do. On Android and iOS it
/// is in the binary like everything else, and the app loads it before its
/// first frame.
library;

import 'dart:async';

import 'package:docs_example/config/di.dart';
import 'package:docs_example/config/router/app_route.dart';
import 'package:docs_example/config/router/coordinator.dart';
import 'package:docs_example/config/router/rules/sign_in_required_rule.dart';
import 'package:docs_example/config/router/tabs_path.dart';
import 'package:docs_example/features/demo/demo_host.dart';
import 'package:docs_example/features/demo/demo_windows.dart';
import 'package:docs_example/features/demo/views/demo_tabs_view.dart';
import 'package:docs_example/features/demo/views/demo_view.dart';
import 'package:docs_example/features/lab/views/lab_view.dart';
import 'package:docs_example/features/notes/views/notes_view.dart';
import 'package:docs_example/features/search/views/search_tab_view.dart';
import 'package:docs_example/features/session/cubit/session_cubit.dart';
import 'package:docs_example/features/session/views/sign_in_view.dart';
import 'package:docs_example/features/sync_log/views/sync_log_view.dart';
import 'package:docs_example/features/tables/views/tables_view.dart';
import 'package:docs_example/features/todos/views/todos_view.dart';
import 'package:flutter/widgets.dart';
import 'package:zenrouter/zenrouter.dart';

export 'package:docs_example/features/cases/views/case_preferences_sheet_view.dart'
    show CasePreferencesSheetRoute;
export 'package:docs_example/features/cases/views/cases_lab_view.dart'
    show CasesLabRoute;
export 'package:docs_example/features/demo/views/close_device_dialog_view.dart'
    show CloseDeviceDialogRoute;
export 'package:docs_example/features/demo/views/close_tab_dialog_view.dart'
    show CloseTabDialogRoute;
export 'package:docs_example/features/demo/views/devices_sheet_view.dart'
    show DevicesSheetRoute;
export 'package:docs_example/features/demo/views/look_inside_sheet_view.dart'
    show LookInsideSheetRoute;
export 'package:docs_example/features/demo/views/new_sheet_view.dart'
    show NewSheetRoute;
export 'package:docs_example/features/lab/views/lab_new_item_sheet_view.dart'
    show LabNewItemSheetRoute;
export 'package:docs_example/features/lab/views/lab_view.dart' show LabTab;
export 'package:docs_example/features/lab/views/scenario_reset_dialog_view.dart'
    show ScenarioList, ScenarioResetDialogRoute;
export 'package:docs_example/features/lab/views/search_lab_view.dart'
    show SearchLabRoute;
export 'package:docs_example/features/lab/views/sync_lab_view.dart'
    show SyncLabRoute;
export 'package:docs_example/features/lab/views/users_lab_view.dart'
    show UsersLabRoute;
export 'package:docs_example/features/notes/views/note_delete_dialog_view.dart'
    show NoteDeleteDialogRoute;
export 'package:docs_example/features/notes/views/note_detail_view.dart'
    show NoteDetailRoute;
export 'package:docs_example/features/notes/views/note_edit_sheet_view.dart'
    show NoteEditSheetRoute;
export 'package:docs_example/features/notes/views/note_new_sheet_view.dart'
    show NoteNewSheetRoute;
export 'package:docs_example/features/notes/views/notes_view.dart'
    show NotesTab;
export 'package:docs_example/features/search/views/search_item_sheet_view.dart'
    show SearchItemSheetRoute;
export 'package:docs_example/features/search/views/search_tab_view.dart'
    show SearchTab;
export 'package:docs_example/features/session/views/another_user_sheet_view.dart'
    show AnotherUserSheetRoute;
export 'package:docs_example/features/session/views/forget_user_dialog_view.dart'
    show ForgetUserDialogRoute;
export 'package:docs_example/features/session/views/sign_in_view.dart'
    show SignInRoute;
export 'package:docs_example/features/session/views/user_sheet_view.dart'
    show UserSheetRoute;
export 'package:docs_example/features/sync/views/item_sync_sheet_view.dart'
    show ItemSyncSheetRoute;
export 'package:docs_example/features/sync/views/sync_discard_dialog_view.dart'
    show SyncDiscardDialogRoute;
export 'package:docs_example/features/sync/views/sync_panel_sheet_view.dart'
    show SyncPanelSheetRoute;
export 'package:docs_example/features/sync_log/views/sync_log_view.dart'
    show SyncLogTab;
export 'package:docs_example/features/sync_log/views/sync_run_sheet_view.dart'
    show SyncRunSheetRoute;
export 'package:docs_example/features/tables/views/tables_purge_dialog_view.dart'
    show TablesPurgeDialogRoute;
export 'package:docs_example/features/tables/views/tables_view.dart'
    show TablesTab;
export 'package:docs_example/features/todos/views/todo_conflict_dialog_view.dart'
    show TodoConflictDialogRoute;
export 'package:docs_example/features/todos/views/todo_delete_dialog_view.dart'
    show TodoDeleteDialogRoute;
export 'package:docs_example/features/todos/views/todo_detail_view.dart'
    show TodoDetailRoute;
export 'package:docs_example/features/todos/views/todo_edit_sheet_view.dart'
    show TodoEditSheetRoute;
export 'package:docs_example/features/todos/views/todo_new_sheet_view.dart'
    show TodoNewSheetRoute;
export 'package:docs_example/features/todos/views/todos_view.dart'
    show TodosTab;

/// What the demo does for the site ([DemoEntry]): the route module hands it
/// to the site's `DemoHost` once this part is loaded.
const DemoEntry entry = _Demo();

final class const _Demo() implements DemoEntry {
  /// The demo's sections, pinned in its window's tab strip in this order —
  /// closing the only item tab goes back to its section.
  @override
  void pin(TabsPath<AppRoute> tabs) => tabs.pin(
    [TodosTab(), NotesTab(), SearchTab(), LabTab(), SyncLogTab(), TablesTab()],
    fallback: (closed) => switch (closed) {
      final DemoTab tab => tabs.pinned.cast<DemoTab>().firstWhere(
        (pinned) => pinned.section == tab.section,
      ),
      _ => null,
    },
  );

  /// What keeps [window]'s screens and its device's session in step
  /// ([DemoView]).
  @override
  Widget follower(DemoWindow window) =>
      DemoView(key: ObjectKey(window), window: window);

  /// The demo's window [window] around [tabs] ([DemoTabsView]).
  @override
  Widget window(DemoWindow window, Widget tabs) =>
      DemoTabsView(window: window, tabs: tabs);

  /// On to [route] when somebody is signed in on the device of the window
  /// the router drives, else to the sign-in with the way back — once
  /// whoever was signed in there last is signed in again.
  @override
  Future<RedirectResult<AppRoute>> signInRequired(AppRoute route) async {
    final session = DI.session;
    if (!session.isReady) await session.ready;
    if (session.value.signedIn) return const RedirectResult.continueRedirect();
    return RedirectResult.redirectTo(
      SignInRoute(next: SignInRequiredRule.nextOf(route)),
    );
  }

  /// Where the sign-in leads, when somebody is signed in.
  @override
  Future<RedirectResult<AppRoute>> alreadySignedIn(
    AppCoordinator coordinator,
    AppRoute route,
  ) async {
    if (route is! SignInRoute) return const RedirectResult.continueRedirect();
    final session = DI.session;
    if (!session.isReady) await session.ready;
    if (!session.value.signedIn) return const RedirectResult.continueRedirect();
    return RedirectResult.redirectTo(await route.destination(coordinator));
  }

  /// [window] was closed: its device's session and its databases close;
  /// whoever was signed in there stays remembered.
  @override
  Future<void> closeWindow(DemoWindow window) => DI.sessions.close(window);

  /// An item tab of [window] goes back to its section, the tab kept open —
  /// what its head's arrow does once nothing is left to pop.
  @override
  Future<bool> back(DemoWindow window) async {
    if (window.tabs.activeRoute case final DemoItemTab tab) {
      await DemoTabs.open(DemoTabs.pinnedOf(tab.section, window: window));
      return true;
    }
    return false;
  }

  /// Ends every device's session and forgets them. Nothing to end when
  /// nobody asked for one.
  @override
  Future<void> close() async {
    if (DI.isRegistered<DeviceSessions>()) {
      await DI<DeviceSessions>().closeAll();
      await DI.unregister<DeviceSessions>();
    }
    if (!DI.isRegistered<SessionCubit>()) return;
    await DI<SessionCubit>().close();
    await DI.unregister<SessionCubit>();
  }
}
