import 'dart:async';

import 'package:docs_example/config/router/app_route.dart';
import 'package:docs_example/config/router/module.dart';
import 'package:docs_example/core/deferred_part.dart';
import 'package:docs_example/features/cases/views/case_preferences_sheet_view.dart';
import 'package:docs_example/features/cases/views/cases_lab_view.dart';
import 'package:docs_example/features/demo/views/close_device_dialog_view.dart';
import 'package:docs_example/features/demo/views/close_tab_dialog_view.dart';
import 'package:docs_example/features/demo/views/devices_sheet_view.dart';
import 'package:docs_example/features/demo/views/look_inside_sheet_view.dart';
import 'package:docs_example/features/demo/views/new_sheet_view.dart';
import 'package:docs_example/features/design/views/design_discard_dialog_view.dart';
import 'package:docs_example/features/design/views/design_sheet_view.dart';
import 'package:docs_example/features/design/views/design_sort_sheet_view.dart';
import 'package:docs_example/features/design/views/design_view.dart';
import 'package:docs_example/features/docs/views/docs_page_view.dart';
import 'package:docs_example/features/lab/views/lab_new_item_sheet_view.dart';
import 'package:docs_example/features/lab/views/lab_view.dart';
import 'package:docs_example/features/lab/views/scenario_reset_dialog_view.dart';
import 'package:docs_example/features/lab/views/search_lab_view.dart';
import 'package:docs_example/features/lab/views/sync_lab_view.dart';
import 'package:docs_example/features/lab/views/users_lab_view.dart';
import 'package:docs_example/features/logs/views/clear_logs_dialog_view.dart';
import 'package:docs_example/features/logs/views/log_entry_sheet_view.dart';
import 'package:docs_example/features/logs/views/logs_download_sheet_view.dart';
import 'package:docs_example/features/logs/views/logs_filters_sheet_view.dart';
import 'package:docs_example/features/logs/views/logs_view.dart';
import 'package:docs_example/features/notes/views/note_delete_dialog_view.dart';
import 'package:docs_example/features/notes/views/note_detail_view.dart';
import 'package:docs_example/features/notes/views/note_edit_sheet_view.dart';
import 'package:docs_example/features/notes/views/note_new_sheet_view.dart';
import 'package:docs_example/features/notes/views/notes_view.dart';
import 'package:docs_example/features/search/views/search_item_sheet_view.dart';
import 'package:docs_example/features/search/views/search_tab_view.dart';
import 'package:docs_example/features/session/views/another_user_sheet_view.dart';
import 'package:docs_example/features/session/views/forget_user_dialog_view.dart';
import 'package:docs_example/features/session/views/sign_in_view.dart';
import 'package:docs_example/features/session/views/user_sheet_view.dart';
import 'package:docs_example/features/sync/views/item_sync_sheet_view.dart';
import 'package:docs_example/features/sync/views/sync_discard_dialog_view.dart';
import 'package:docs_example/features/sync/views/sync_panel_sheet_view.dart';
import 'package:docs_example/features/sync_log/views/sync_log_view.dart';
import 'package:docs_example/features/sync_log/views/sync_run_sheet_view.dart';
import 'package:docs_example/features/tables/views/tables_purge_dialog_view.dart';
import 'package:docs_example/features/tables/views/tables_view.dart';
import 'package:docs_example/features/todos/views/todo_conflict_dialog_view.dart';
import 'package:docs_example/features/todos/views/todo_delete_dialog_view.dart';
import 'package:docs_example/features/todos/views/todo_detail_view.dart';
import 'package:docs_example/features/todos/views/todo_edit_sheet_view.dart';
import 'package:docs_example/features/todos/views/todo_new_sheet_view.dart';
import 'package:docs_example/features/todos/views/todos_view.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

import 'docs_bundle.dart';
import 'test_app.dart';

/// Every part of the app that the web build downloads on demand, and that
/// goes through a [DeferredPart]: the three of the site's routes and the
/// docs' renderer. (The code blocks' highlighter is the design's own, see
/// `AppCodeBlock.loadHighlighter`.)
List<DeferredPart> get everyPart => [
  ...AppRouteModule.parts,
  DocsPageView.renderer,
];

/// A loader that downloads what it is asked for, and remembers what that
/// was.
final class SpyLoader extends Mock implements PartLoader {
  new() {
    registerFallbackValue(_fallback);
    when(() => load(any())).thenAnswer(
      (call) => const PartLoader().load(
        call.positionalArguments.single as DeferredPart,
      ),
    );
  }

  static final _fallback = DeferredPart('nothing', () async {});
}

/// A loader that waits for [gate] before it downloads.
final class GatedLoader extends PartLoader {
  new(this.gate);

  final Future<void> gate;

  @override
  Future<void> load(DeferredPart part) async {
    await gate;
    return super.load(part);
  }
}

/// A loader whose downloads fail, as they do offline.
final class FailingLoader extends PartLoader {
  const new();

  @override
  Future<void> load(DeferredPart part) async =>
      throw DeferredLoadException('Loading ${part.label} failed: offline');
}

/// Makes the test a first visit to the site: every part forgotten — its
/// code stays loaded, the test config loaded it — so that what the test
/// opens downloads it again, through [loader]. Both are put back when the
/// test ends.
void firstVisit(PartLoader loader) {
  for (final part in everyPart) {
    part.debugForget();
  }
  DeferredPart.loader = loader;
  addTearDown(() {
    DeferredPart.loader = const PartLoader();
    for (final part in everyPart) {
      part.debugRestore();
    }
  });
}

/// A URL of a route of a part, the route its binding makes, and whether
/// the app is opened with somebody signed in — every screen of the demo
/// needs somebody, and the sign-in nobody.
typedef PartRoute = ({String url, AppRoute route, bool signedIn});

/// One of each route of the demo's part, by id.
final demoPartRoutes = <RouteId, PartRoute>{
  DemoRouteId.signIn: (
    url: '/app/sign-in?next=%2Fapp%2Fnotes',
    route: SignInRoute(next: '/app/notes'),
    signedIn: false,
  ),
  DemoRouteId.user: (url: '/app/user', route: UserSheetRoute(), signedIn: true),
  DemoRouteId.anotherUser: (
    url: '/app/users/new',
    route: AnotherUserSheetRoute(),
    signedIn: true,
  ),
  DemoRouteId.forgetUser: (
    url: '/app/users/alice/forget',
    route: ForgetUserDialogRoute(userId: 'alice'),
    signedIn: true,
  ),
  DemoRouteId.todos: (url: '/app/todos', route: TodosTab(), signedIn: true),
  DemoRouteId.todo: (
    url: '/app/todos/42',
    route: TodoDetailRoute(id: '42'),
    signedIn: true,
  ),
  DemoRouteId.todoNew: (
    url: '/app/todos/new',
    route: TodoNewSheetRoute(),
    signedIn: true,
  ),
  DemoRouteId.todoEdit: (
    url: '/app/todos/42/edit',
    route: TodoEditSheetRoute(id: '42'),
    signedIn: true,
  ),
  DemoRouteId.todoConflict: (
    url: '/app/todos/42/conflict',
    route: TodoConflictDialogRoute(id: '42'),
    signedIn: true,
  ),
  DemoRouteId.todoSync: (
    url: '/app/todos/42/sync',
    route: ItemSyncSheetRoute(kind: 'todos', id: '42'),
    signedIn: true,
  ),
  DemoRouteId.todoDelete: (
    url: '/app/todos/42/delete',
    route: TodoDeleteDialogRoute(id: '42'),
    signedIn: true,
  ),
  DemoRouteId.todoClose: (
    url: '/app/todos/42/close',
    route: CloseTabDialogRoute(tab: TodoDetailRoute(id: '42')),
    signedIn: true,
  ),
  DemoRouteId.syncPanel: (
    url: '/app/sync',
    route: SyncPanelSheetRoute(),
    signedIn: true,
  ),
  DemoRouteId.syncDiscard: (
    url: '/app/sync/discard',
    route: SyncDiscardDialogRoute(),
    signedIn: true,
  ),
  DemoRouteId.notes: (url: '/app/notes', route: NotesTab(), signedIn: true),
  DemoRouteId.note: (
    url: '/app/notes/7',
    route: NoteDetailRoute(id: '7'),
    signedIn: true,
  ),
  DemoRouteId.noteNew: (
    url: '/app/notes/new',
    route: NoteNewSheetRoute(),
    signedIn: true,
  ),
  DemoRouteId.noteEdit: (
    url: '/app/notes/7/edit',
    route: NoteEditSheetRoute(id: '7'),
    signedIn: true,
  ),
  DemoRouteId.noteDelete: (
    url: '/app/notes/7/delete',
    route: NoteDeleteDialogRoute(id: '7'),
    signedIn: true,
  ),
  DemoRouteId.noteSync: (
    url: '/app/notes/7/sync',
    route: ItemSyncSheetRoute(kind: 'notes', id: '7'),
    signedIn: true,
  ),
  DemoRouteId.noteClose: (
    url: '/app/notes/7/close',
    route: CloseTabDialogRoute(tab: NoteDetailRoute(id: '7')),
    signedIn: true,
  ),
  DemoRouteId.search: (
    url: '/app/search?q=harbour',
    route: SearchTab(queries: const {'q': 'harbour'}),
    signedIn: true,
  ),
  DemoRouteId.searchItem: (
    url: '/app/search/items/quotes/q1',
    route: SearchItemSheetRoute(kind: 'quotes', id: 'q1'),
    signedIn: true,
  ),
  DemoRouteId.lab: (url: '/app/lab', route: LabTab(), signedIn: true),
  DemoRouteId.syncLab: (
    url: '/app/lab/sync',
    route: SyncLabRoute(),
    signedIn: true,
  ),
  DemoRouteId.searchLab: (
    url: '/app/lab/search',
    route: SearchLabRoute(),
    signedIn: true,
  ),
  DemoRouteId.labNewItem: (
    url: '/app/lab/search/new',
    route: LabNewItemSheetRoute(),
    signedIn: true,
  ),
  DemoRouteId.usersLab: (
    url: '/app/lab/users',
    route: UsersLabRoute(),
    signedIn: true,
  ),
  DemoRouteId.syncLog: (
    url: '/app/sync-log',
    route: SyncLogTab(),
    signedIn: true,
  ),
  DemoRouteId.casesLab: (
    url: '/app/lab/cases',
    route: CasesLabRoute(),
    signedIn: true,
  ),
  DemoRouteId.casePreferences: (
    url: '/app/lab/cases/preferences',
    route: CasePreferencesSheetRoute(),
    signedIn: true,
  ),
  DemoRouteId.devices: (
    url: '/app/devices',
    route: DevicesSheetRoute(),
    signedIn: true,
  ),
  DemoRouteId.tables: (
    url: '/app/tables?table=tags',
    route: TablesTab(queries: const {'table': 'tags'}),
    signedIn: true,
  ),
  DemoRouteId.tablesPurge: (
    url: '/app/tables/purge',
    route: TablesPurgeDialogRoute(),
    signedIn: true,
  ),
  DemoRouteId.syncLabReset: (
    url: '/app/lab/sync/reset',
    route: ScenarioResetDialogRoute(list: ScenarioList.sync),
    signedIn: true,
  ),
  DemoRouteId.searchLabReset: (
    url: '/app/lab/search/reset',
    route: ScenarioResetDialogRoute(list: ScenarioList.search),
    signedIn: true,
  ),
  DemoRouteId.usersLabReset: (
    url: '/app/lab/users/reset',
    route: ScenarioResetDialogRoute(list: ScenarioList.users),
    signedIn: true,
  ),
  DemoRouteId.tablesReset: (
    url: '/app/tables/reset',
    route: ScenarioResetDialogRoute(list: ScenarioList.tables),
    signedIn: true,
  ),
  DemoRouteId.newItem: (
    url: '/app/new',
    route: NewSheetRoute(),
    signedIn: true,
  ),
  DemoRouteId.lookInside: (
    url: '/app/inside',
    route: LookInsideSheetRoute(),
    signedIn: true,
  ),
  DemoRouteId.deviceClose: (
    url: '/app/devices/B/close',
    route: CloseDeviceDialogRoute(deviceId: 'B'),
    signedIn: true,
  ),
  DemoRouteId.syncRun: (
    url: '/app/sync-log/0192f0c4-7b1e-7cc3-9a52-1c2d3e4f5a6b',
    route: SyncRunSheetRoute(runId: '0192f0c4-7b1e-7cc3-9a52-1c2d3e4f5a6b'),
    signedIn: true,
  ),
};

/// One of each route of the log's part, by id.
final logsPartRoutes = <RouteId, PartRoute>{
  LogsRouteId.logs: (url: '/logs', route: LogsRoute(), signedIn: false),
  LogsRouteId.entry: (
    url: '/logs/0192f0c4-7b1e-7cc3-9a52-1c2d3e4f5a6b',
    route: LogEntrySheetRoute(id: '0192f0c4-7b1e-7cc3-9a52-1c2d3e4f5a6b'),
    signedIn: false,
  ),
  LogsRouteId.clear: (
    url: '/logs/clear',
    route: ClearLogsDialogRoute(),
    signedIn: false,
  ),
  LogsRouteId.filters: (
    url: '/logs/filters?levels=error',
    route: LogsFiltersSheetRoute(queries: const {'levels': 'error'}),
    signedIn: false,
  ),
  LogsRouteId.download: (
    url: '/logs/download',
    route: LogsDownloadSheetRoute(),
    signedIn: false,
  ),
};

/// One of each route of the design gallery's part, by id.
final designPartRoutes = <RouteId, PartRoute>{
  DesignRouteId.gallery: (
    url: '/design',
    route: DesignRoute(),
    signedIn: false,
  ),
  DesignRouteId.sheet: (
    url: '/design/sheet',
    route: DesignSheetRoute(),
    signedIn: false,
  ),
  DesignRouteId.sort: (
    url: '/design/sort',
    route: DesignSortSheetRoute(),
    signedIn: false,
  ),
  DesignRouteId.discard: (
    url: '/design/discard',
    route: DesignDiscardDialogRoute(),
    signedIn: false,
  ),
};

/// The test of the deferred binding of [id]: the app opened at its URL on a
/// first visit downloads the route's part — that one, once, and no other —
/// before the binding makes the route, then shows it.
void testDeferredBinding(
  RouteId id,
  PartRoute sample,
  DocsTestBundle Function() bundle,
) {
  testWidgets('${sample.url}: its part downloads first, then its route is '
      'made and shown', (tester) async {
    final spy = SpyLoader();
    firstVisit(spy);
    final app = TestApp(
      bundle: bundle(),
      signedIn: sample.signedIn ? 'alice' : null,
    );
    await app.pump(tester, location: sample.url);

    expect(tester.takeException(), isNull);
    final part = app.coordinator.module.routeParts[id]!;
    verify(() => spy.load(part)).called(1);
    verifyNoMoreInteractions(spy);
    expect(part.isLoaded, isTrue);
    expect([
      for (final path in app.coordinator.paths) ...path.stack,
    ], contains(sample.route));

    await app.close(tester);
  });
}
