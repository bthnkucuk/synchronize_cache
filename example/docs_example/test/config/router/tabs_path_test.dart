import 'package:docs_example/config/router/app_route.dart';
import 'package:docs_example/config/router/coordinator.dart';
import 'package:docs_example/config/router/module.dart';
import 'package:docs_example/config/router/tabs_path.dart';
import 'package:docs_example/features/demo/views/demo_layout.dart';
import 'package:docs_example/features/demo/views/demo_tabs_view.dart';
import 'package:docs_example/features/lab/views/lab_view.dart';
import 'package:docs_example/features/lab/views/sync_lab_view.dart';
import 'package:docs_example/features/notes/views/note_detail_view.dart';
import 'package:docs_example/features/notes/views/notes_view.dart';
import 'package:docs_example/features/search/views/search_tab_view.dart';
import 'package:docs_example/features/sync_log/views/sync_log_view.dart';
import 'package:docs_example/features/tables/views/tables_view.dart';
import 'package:docs_example/features/todos/views/todo_detail_view.dart';
import 'package:docs_example/features/todos/views/todo_edit_sheet_view.dart';
import 'package:docs_example/features/todos/views/todos_view.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zenrouter/zenrouter.dart';

import '../../helpers/demo_window.dart';

/// The decision behind the demo's tabs, proven: a manifest layout declared
/// `.stack()` is bound at run time to a path of the app's own kind — a
/// [TabsPath] — which zenrouter's coordinator, builder table, devtools and
/// restoration all take; and its semantics are a browser's tabs, not a
/// navigation stack's.
///
/// The sections are the demo's routes, in the demo's part: they are pinned
/// when the demo starts, which every test here does first — as the app
/// does before a route of the demo is shown.
void main() {
  late AppCoordinator coordinator;
  late TabsPath<AppRoute> tabs;
  setUp(() async {
    coordinator = AppCoordinator();
    tabs = coordinator.module.demoTabs;
    await coordinator.module.demo.start();
  });
  tearDown(() => coordinator.dispose());

  final pinned = [
    TodosTab(),
    NotesTab(),
    SearchTab(),
    LabTab(),
    SyncLogTab(),
    TablesTab(),
  ];

  test('the window has no tab until the demo starts; the demo pins its '
      'sections, before any tab that is open already', () async {
    final fresh = AppCoordinator();
    addTearDown(fresh.dispose);
    final window = fresh.module.demoTabs;
    expect(window.stack, isEmpty);
    expect(window.activeRoute, isNull);
    expect(fresh.module.demo.started, isFalse);

    // A restored tab may be there first: the sections go before it, and it
    // stays the active one.
    await window.navigate(TodoDetailRoute(id: '42'));
    await fresh.module.demo.start();
    expect(fresh.module.demo.started, isTrue);
    expect(window.pinned, pinned);
    expect(window.opened, [TodoDetailRoute(id: '42')]);
    expect(window.activeRoute, TodoDetailRoute(id: '42'));
  });

  group('a .stack() layout, bound at run time to a TabsPath', () {
    test('the manifest declares the window\'s tabs as a stack layout of '
        'unbounded children: the sections and every item tab', () {
      final layout = AppRouteModule.manifest[DemoRouteId.tabs]!;
      expect(layout, isA<RouteManifestLayout<RouteId>>());
      expect(
        (layout as RouteManifestLayout<RouteId>).kind,
        isA<RouteManifestStackKind<RouteId>>(),
      );
      final children = {
        for (final route in AppRouteModule.manifest.routes)
          if (route.parentId == DemoRouteId.tabs) route.id,
      };
      expect(children, {
        ...demoTabIds,
        DemoRouteId.todo,
        DemoRouteId.note,
        DemoRouteId.syncLab,
        DemoRouteId.searchLab,
        DemoRouteId.usersLab,
        DemoRouteId.casesLab,
        DemoRouteId.tables,
      });
    });

    test('the layout resolves to a TabsPath — not a navigation path — that '
        'the coordinator follows and has a builder for', () {
      expect(tabs, isA<TabsPath<AppRoute>>());
      expect(tabs, isNot(isA<NavigationPath<AppRoute>>()));
      expect(tabs, isNot(isA<StackMutatable<AppRoute>>()));
      expect(tabs.pathKey, TabsPath.key);
      expect(identical(DemoTabsLayout().resolvePath(coordinator), tabs), true);
      // The coordinator listens to every path it lists: a tab opened is a
      // navigation it publishes, and a URL the address bar gets.
      expect(coordinator.paths, contains(tabs));
      expect(coordinator.getLayoutBuilder(TabsPath.key), isNotNull);
      expect(tabs.debugLabel, 'demo-tabs');
    });

    test('an item tab and its section live on it; its URL reads back to '
        'the same tab', () async {
      for (final tab in [
        TodoDetailRoute(id: '42'),
        NoteDetailRoute(id: '7'),
        SyncLabRoute(),
      ]) {
        expect(tab.layout, DemoTabsLayout, reason: '$tab');
        expect(await coordinator.parseRouteFromUri(tab.toUri()), tab);
      }
    });
  });

  group('tabs like a browser\'s', () {
    test('the sections are pinned, first, the first one active', () {
      expect(tabs.stack, pinned);
      expect(tabs.pinned, pinned);
      expect(tabs.opened, isEmpty);
      expect(tabs.activeRoute, TodosTab());
    });

    test('opening a tab adds it once and activates it; opening it again '
        'only activates it', () async {
      await tabs.activateRoute(TodoDetailRoute(id: '42'));
      await tabs.navigate(NotesTab());
      await tabs.navigate(TodoDetailRoute(id: '42'));

      expect(tabs.opened, [TodoDetailRoute(id: '42')]);
      expect(tabs.activeRoute, TodoDetailRoute(id: '42'));
    });

    test('going to a section closes no opened tab — a navigation stack would '
        'pop every route above it', () async {
      await tabs.navigate(TodoDetailRoute(id: '42'));
      await tabs.navigate(TodoDetailRoute(id: '43'));
      await tabs.navigate(TodosTab());

      expect(tabs.opened, [
        TodoDetailRoute(id: '42'),
        TodoDetailRoute(id: '43'),
      ]);
      expect(tabs.activeIndex, 0);
    });

    test('closing the active tab activates its right-hand neighbour, else '
        'its left-hand one, else the tab it was opened from', () async {
      await tabs.navigate(NotesTab());
      await tabs.navigate(NoteDetailRoute(id: '7'));
      await tabs.navigate(TodoDetailRoute(id: '42'));
      await tabs.navigate(TodoDetailRoute(id: '43'));

      // In the middle: the right-hand neighbour.
      await tabs.navigate(TodoDetailRoute(id: '42'));
      expect(tabs.close(TodoDetailRoute(id: '42')), isTrue);
      expect(tabs.activeRoute, TodoDetailRoute(id: '43'));

      // The last: the left-hand one.
      expect(tabs.close(TodoDetailRoute(id: '43')), isTrue);
      expect(tabs.activeRoute, NoteDetailRoute(id: '7'));

      // The only item tab: where it was opened, not the pinned tab next to
      // it.
      expect(tabs.close(NoteDetailRoute(id: '7')), isTrue);
      expect(tabs.activeRoute, NotesTab());
      expect(tabs.opened, isEmpty);
    });

    // QA 2026-09-28 #11: a todo opened from the search tab, closed, went to
    // the Todos tab.
    test('an item opened from the search tab goes back to it when it is '
        'closed; one whose opener is gone, or that was opened by its URL '
        'alone, goes to its section', () async {
      await tabs.navigate(SearchTab());
      await tabs.navigate(TodoDetailRoute(id: '42'));
      expect(tabs.close(TodoDetailRoute(id: '42')), isTrue);
      expect(tabs.activeRoute, SearchTab());

      // Opened from a tab that closed before it.
      await tabs.navigate(TodoDetailRoute(id: '1'));
      await tabs.navigate(TodoDetailRoute(id: '2'));
      expect(tabs.close(TodoDetailRoute(id: '1')), isTrue);
      expect(tabs.close(TodoDetailRoute(id: '2')), isTrue);
      expect(tabs.activeRoute, TodosTab());

      // Restored, with no tab it was opened from.
      final fresh = AppCoordinator();
      addTearDown(fresh.dispose);
      final window = fresh.module.demoTabs;
      await window.navigate(NoteDetailRoute(id: '9'));
      await fresh.module.demo.start();
      await window.navigate(LabTab());
      await window.navigate(NoteDetailRoute(id: '9'));
      expect(window.close(NoteDetailRoute(id: '9')), isTrue);
      expect(window.activeRoute, NotesTab());
    });

    test('closing another tab keeps the active one; a pinned tab, or one '
        'that is not open, is not closed', () async {
      await tabs.navigate(TodoDetailRoute(id: '42'));
      await tabs.navigate(TodoDetailRoute(id: '43'));

      expect(tabs.close(TodoDetailRoute(id: '42')), isTrue);
      expect(tabs.activeRoute, TodoDetailRoute(id: '43'));
      expect(tabs.close(NotesTab()), isFalse);
      expect(tabs.close(TodoDetailRoute(id: '1')), isFalse);
      expect(tabs.stack, [...pinned, TodoDetailRoute(id: '43')]);
    });

    test('a switch of user closes the opened tabs and keeps a section on '
        'screen; zenrouter\'s reset goes back to the first', () async {
      await tabs.navigate(TodoDetailRoute(id: '42'));
      await tabs.navigate(SearchTab());
      tabs.closeOpened();
      expect(tabs.stack, pinned);
      expect(tabs.activeRoute, SearchTab());

      await tabs.navigate(TodoDetailRoute(id: '42'));
      tabs.closeOpened();
      expect(tabs.activeRoute, TodosTab());

      await tabs.navigate(NotesTab());
      tabs.reset();
      expect(tabs.activeRoute, TodosTab());
    });

    test('it tells its listeners — the coordinator — only when something '
        'changed', () async {
      var told = 0;
      tabs.addListener(() => told++);
      await tabs.navigate(TodosTab());
      expect(told, 0);
      await tabs.navigate(TodoDetailRoute(id: '42'));
      await tabs.navigate(TodoDetailRoute(id: '42'));
      expect(told, 1);
    });
  });

  group('restoration', () {
    test('the opened tabs and the active one go through primitives and come '
        'back in another coordinator', () async {
      await tabs.navigate(TodoDetailRoute(id: '42'));
      await tabs.navigate(SyncLabRoute());
      await tabs.navigate(NotesTab());

      final saved = tabs.serialize();
      expect(saved, {
        'opened': ['/app/todos/42', '/app/lab/sync'],
        'active': 1,
      });

      final other = AppCoordinator();
      addTearDown(other.dispose);
      await other.module.demo.start();
      final restored = other.module.demoTabs;
      restored.restore(restored.deserialize(saved));
      expect(restored.stack, tabs.stack);
      expect(restored.activeRoute, NotesTab());
    });

    testWidgets('Flutter\'s restoration keeps the tabs through a restart, '
        'into a new coordinator', (tester) async {
      var current = coordinator;
      await tester.pumpWidget(
        RootRestorationScope(
          restorationId: 'root',
          child: StatefulBuilder(
            builder: (context, _) => CoordinatorRestorable(
              restorationId: 'coordinator',
              coordinator: current,
              child: const SizedBox(),
            ),
          ),
        ),
      );
      await current.module.demoTabs.navigate(TodoDetailRoute(id: '42'));
      // Restoration data is written at the end of a frame; in the app the
      // navigation schedules one, here nothing is on screen to rebuild.
      tester.binding.scheduleFrame();
      await tester.pump();

      // A native build — the one that restores — starts the demo before
      // its first frame.
      final next = AppCoordinator();
      addTearDown(next.dispose);
      await next.module.demo.start();
      current = next;
      await tester.restartAndRestore();

      expect(next.module.demoTabs.opened, [TodoDetailRoute(id: '42')]);
      expect(next.module.demoTabs.activeRoute, TodoDetailRoute(id: '42'));
    });

    // QA 2026-09-28, unverified: a reload of a sheet over an item tab.
    testWidgets("Flutter's restoration keeps a sheet over an item tab through "
        'a restart: the tabs, the active one, and the sheet over it', (
      tester,
    ) async {
      var current = coordinator;
      await tester.pumpWidget(
        RootRestorationScope(
          restorationId: 'root',
          child: StatefulBuilder(
            builder: (context, _) => CoordinatorRestorable(
              restorationId: 'coordinator',
              coordinator: current,
              child: const SizedBox(),
            ),
          ),
        ),
      );
      await current.module.demoTabs.navigate(TodoDetailRoute(id: '42'));
      await current.module.demoTabs.navigate(NotesTab());
      await current.module.demoTabs.navigate(TodoDetailRoute(id: '43'));
      // The window, and the sheet over it, on the demo's stack — as the app
      // puts them there once its sign-in rule let them through, which this
      // harness has no session for.
      final demo = current.module.demoPath;
      for (final route in [DemoTabsLayout(), TodoEditSheetRoute(id: '43')]) {
        // ignore: invalid_use_of_internal_member
        demo.commitResolvedRoute(route);
      }
      tester.binding.scheduleFrame();
      await tester.pump();

      final next = AppCoordinator();
      addTearDown(next.dispose);
      await next.module.demo.start();
      current = next;
      await tester.restartAndRestore();

      expect(next.module.demoTabs.opened, [
        TodoDetailRoute(id: '42'),
        TodoDetailRoute(id: '43'),
      ]);
      expect(next.module.demoTabs.activeRoute, TodoDetailRoute(id: '43'));
      expect(next.module.demoPath.stack.last, TodoEditSheetRoute(id: '43'));
    });
  });
}
