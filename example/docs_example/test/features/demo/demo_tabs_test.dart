import 'package:docs_example/config/di.dart';
import 'package:docs_example/config/router/app_route.dart';
import 'package:docs_example/config/router/coordinator.dart';
import 'package:docs_example/design/design.dart';
import 'package:docs_example/features/demo/cubit/demo_drafts.dart';
import 'package:docs_example/features/demo/views/close_tab_dialog_view.dart';
import 'package:docs_example/features/demo/views/demo_tabs_view.dart';
import 'package:docs_example/features/lab/views/search_lab_view.dart';
import 'package:docs_example/features/lab/views/sync_lab_view.dart';
import 'package:docs_example/features/lab/views/users_lab_view.dart';
import 'package:docs_example/features/notes/views/note_detail_view.dart';
import 'package:docs_example/features/notes/views/notes_view.dart';
import 'package:docs_example/features/session/views/another_user_sheet_view.dart';
import 'package:docs_example/features/session/views/forget_user_dialog_view.dart';
import 'package:docs_example/features/session/views/user_sheet_view.dart';
import 'package:docs_example/features/shell/views/site_shell_view.dart';
import 'package:docs_example/features/todos/views/todo_detail_view.dart';
import 'package:docs_example/features/todos/views/todos_view.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zenrouter/zenrouter.dart';

import '../../helpers/demo_window.dart';
import '../../helpers/docs_bundle.dart';
import '../../helpers/test_app.dart';

/// The demo is an app in a window inside the site: one window drawn by the
/// tabs' layout route, with the sections pinned in its tab strip, every
/// opened item in a closable tab of its own, and the active tab as the URL.
void main() {
  late DocsTestBundle bundle;
  setUpAll(() => bundle = DocsTestBundle.load());

  const pinnedIds = [
    '/app/todos',
    '/app/notes',
    '/app/search',
    '/app/lab',
    '/app/sync-log',
  ];

  Future<void> go(WidgetTester tester, TestApp app, String url) async {
    await TestApp.drive(
      tester,
      app.coordinator.routerDelegate.setNewRoutePath(Uri.parse(url)),
    );
    await app.settle(tester);
  }

  Future<void> open(WidgetTester tester, TestApp app, DemoTab tab) async {
    await TestApp.drive(tester, DemoTabs.open(tab));
    await app.settle(tester);
  }

  for (final screen in [TestScreen.phone, TestScreen.desktop]) {
    testWidgets('/app/todos opens the demo\'s window on a ${screen.name}: its '
        'title bar, its pinned sections, its navigation, inside the site\'s '
        'one frame', (tester) async {
      final app = TestApp(bundle: bundle, signedIn: 'alice');
      await app.pump(tester, location: '/app/todos', screen: screen);

      expect(tester.takeException(), isNull);
      expect(app.location.path, '/app/todos');
      expect(find.byType(SiteShellView), findsOneWidget);
      expect(find.byType(AppBar), findsOneWidget);
      expect(find.byType(Scaffold), findsOneWidget);
      expect(DemoWindowFinder.window, findsOneWidget);
      expect(find.text(DemoTabsView.title), findsOneWidget);
      expect(DemoWindowFinder.tabIds(tester), pinnedIds);
      expect(DemoWindowFinder.activeId(tester), '/app/todos');
      // The title bar carries the device, the user and the sync status.
      Finder inWindow(Finder finder) =>
          find.descendant(of: DemoWindowFinder.window, matching: finder);
      expect(inWindow(find.byType(AppStatusPill)), findsOneWidget);
      expect(inWindow(find.byTooltip('Signed in as alice')), findsOneWidget);
      expect(inWindow(find.text('DEVICE A')), findsOneWidget);
      expect(
        find.byType(AppWindowBottomBar),
        screen == TestScreen.phone ? findsOneWidget : findsNothing,
      );
      expect(
        find.byType(AppSidebar),
        screen == TestScreen.phone ? findsNothing : findsOneWidget,
      );
      expect(find.byType(TodosView, skipOffstage: false), findsOneWidget);

      await app.close(tester);
    });
  }

  // QA 2026-09-28, parity: on a phone the window's bar lay on the site's —
  // two bars, one on the other.
  testWidgets('on a 390 wide phone the window\'s bar is the only one while '
      'the window is on screen; the site\'s comes back with the site', (
    tester,
  ) async {
    final app = TestApp(bundle: bundle, signedIn: 'alice');
    await app.pump(tester, location: '/docs', screen: TestScreen.phone);
    expect(tester.view.physicalSize.width, 390);
    expect(find.byType(AppBottomBar), findsOneWidget);

    await TestApp.drive(tester, app.coordinator.openSection(AppSection.demo));
    await app.settle(tester);
    expect(app.location.path, '/app/todos');
    expect(find.byType(AppWindowBottomBar), findsOneWidget);
    expect(find.byType(AppBottomBar), findsNothing);
    // The site's masthead stays, and the window says how to go back.
    expect(find.byType(AppBar), findsOneWidget);
    expect(find.byTooltip('Back to the site'), findsOneWidget);
    expect(tester.takeException(), isNull);

    await tester.tap(find.byTooltip('Back to the site'));
    await app.settle(tester);
    expect(app.location.path, '/docs');
    expect(find.byType(AppBottomBar), findsOneWidget);
    expect(find.byType(AppWindowBottomBar), findsNothing);

    await app.close(tester);
  });

  testWidgets("on a phone the demo's sign-in, a page of the site, keeps the "
      "site's bar", (tester) async {
    final app = TestApp(bundle: bundle);
    await app.pump(tester, location: '/app/todos', screen: TestScreen.phone);
    expect(app.location.path, '/app/sign-in');
    expect(find.byType(AppBottomBar), findsOneWidget);
    expect(find.byType(AppWindowBottomBar), findsNothing);

    await app.close(tester);
  });

  testWidgets('a tab keeps its state while another is on screen, and the '
      'URL follows the tabs', (tester) async {
    final app = TestApp(bundle: bundle, signedIn: 'alice');
    await app.pump(tester, location: '/app/todos', screen: TestScreen.phone);
    ScrollableState todosList() => tester.state(
      find
          .descendant(
            of: find.byType(TodosView, skipOffstage: false),
            matching: find.byType(Scrollable),
            skipOffstage: false,
          )
          .first,
    );
    final before = todosList();

    await tester.tap(DemoWindowFinder.section('Notes'));
    await app.settle(tester);
    expect(app.location.path, '/app/notes');
    expect(app.coordinator.module.demoTabs.activeRoute, NotesTab());
    expect(DemoWindowFinder.activeId(tester), '/app/notes');

    await tester.tap(DemoWindowFinder.tab('/app/todos'));
    await app.settle(tester);
    expect(app.location.path, '/app/todos');
    expect(identical(todosList(), before), isTrue);
    expect(tester.takeException(), isNull);

    await app.close(tester);
  });

  testWidgets('every tab scrolls with a controller of its own: on a phone a '
      'list keeps its offset while another tab is on screen, and its '
      'scrollbar has one position to paint', (tester) async {
    final app = TestApp(bundle: bundle, signedIn: 'alice');
    await app.pump(tester, location: '/app/todos', screen: TestScreen.phone);
    final todos = app.session.value.session!.todos;
    Future<void> write() async {
      for (var i = 0; i < 30; i++) {
        await todos.create(title: 'Todo $i');
      }
    }

    await TestApp.drive(tester, write());
    await app.settle(tester);
    final list = find
        .descendant(
          of: find.byType(TodosView, skipOffstage: false),
          matching: find.byType(Scrollable, skipOffstage: false),
          skipOffstage: false,
        )
        .first;

    await tester.drag(list, const Offset(0, -600));
    await app.settle(tester);
    final offset = tester.state<ScrollableState>(list).position.pixels;
    expect(offset, greaterThan(0));
    expect(tester.takeException(), isNull);

    await tester.tap(DemoWindowFinder.section('Notes'));
    await app.settle(tester);
    await tester.tap(DemoWindowFinder.tab('/app/todos'));
    await app.settle(tester);
    expect(tester.state<ScrollableState>(list).position.pixels, offset);
    expect(tester.takeException(), isNull);

    await app.close(tester);
  });

  testWidgets('a todo opened by its URL opens in a tab of its own, after the '
      'pinned sections; the navigation selects its section, and its back '
      'goes there through the coordinator, the tab staying open', (
    tester,
  ) async {
    final app = TestApp(bundle: bundle, signedIn: 'alice');
    await app.pump(tester, location: '/app/todos/42', screen: TestScreen.phone);

    expect(tester.takeException(), isNull);
    expect(app.location.path, '/app/todos/42');
    expect(app.coordinator.module.demoPath.stack, [isA<DemoTabsLayout>()]);
    expect(app.coordinator.module.demoTabs.opened, [TodoDetailRoute(id: '42')]);
    expect(DemoWindowFinder.tabIds(tester), [...pinnedIds, '/app/todos/42']);
    expect(DemoWindowFinder.activeId(tester), '/app/todos/42');
    expect(
      tester
          .widget<AppWindowBottomBar>(find.byType(AppWindowBottomBar))
          .selectedId,
      'todos',
    );
    expect(find.byType(TodoDetailView, skipOffstage: false), findsOneWidget);
    expect(find.byType(AppBar), findsOneWidget);

    await tester.tap(find.byTooltip('Back to todos'));
    await app.settle(tester);
    expect(app.location.path, '/app/todos');
    expect(app.coordinator.module.demoTabs.opened, [TodoDetailRoute(id: '42')]);

    await app.close(tester);
  });

  testWidgets("another tab's URL — a link, the browser's back or forward — "
      "activates it; the todo's tab stays open, and its URL activates it "
      'again', (tester) async {
    final app = TestApp(bundle: bundle, signedIn: 'alice');
    await app.pump(tester, location: '/app/todos/42', screen: TestScreen.phone);

    await go(tester, app, '/app/notes');
    expect(app.location.path, '/app/notes');
    expect(app.coordinator.module.demoPath.stack, [isA<DemoTabsLayout>()]);
    expect(app.coordinator.module.demoTabs.activeRoute, NotesTab());
    expect(app.coordinator.module.demoTabs.opened, [TodoDetailRoute(id: '42')]);

    // The browser's back.
    await go(tester, app, '/app/todos/42');
    expect(app.location.path, '/app/todos/42');
    expect(
      app.coordinator.module.demoTabs.activeRoute,
      TodoDetailRoute(id: '42'),
    );
    expect(app.coordinator.module.demoTabs.opened, [TodoDetailRoute(id: '42')]);

    await app.close(tester);
  });

  testWidgets("the browser's back goes from tab to tab: from a todo opened in "
      'the app, back to the tab it was opened from, and forward again', (
    tester,
  ) async {
    final app = TestApp(bundle: bundle, signedIn: 'alice');
    await app.pump(tester, location: '/app/notes', screen: TestScreen.phone);

    await open(tester, app, TodoDetailRoute(id: '42'));
    expect(app.location.path, '/app/todos/42');
    expect(
      app.coordinator.lastNavigationCommit!.historyIntent,
      NavigationHistoryIntent.push,
    );

    await go(tester, app, '/app/notes');
    expect(app.coordinator.module.demoTabs.activeRoute, NotesTab());
    expect(
      find.byType(TodoDetailView, skipOffstage: false),
      findsOneWidget,
      reason: 'still open',
    );

    await go(tester, app, '/app/todos/42');
    expect(
      app.coordinator.module.demoTabs.activeRoute,
      TodoDetailRoute(id: '42'),
    );
    expect(tester.takeException(), isNull);

    await app.close(tester);
  });

  testWidgets('opened in the app, a todo opens in a new tab after the others; '
      'opening it again activates the same tab', (tester) async {
    final app = TestApp(bundle: bundle, signedIn: 'alice');
    await app.pump(tester, location: '/app/notes', screen: TestScreen.phone);

    await open(tester, app, TodoDetailRoute(id: '42'));
    await open(tester, app, NoteDetailRoute(id: '7'));
    await open(tester, app, TodoDetailRoute(id: '42'));

    expect(app.location.path, '/app/todos/42');
    expect(app.coordinator.module.demoPath.stack, [isA<DemoTabsLayout>()]);
    expect(DemoWindowFinder.tabIds(tester), [
      ...pinnedIds,
      '/app/todos/42',
      '/app/notes/7',
    ]);
    expect(DemoWindowFinder.activeId(tester), '/app/todos/42');

    await app.close(tester);
  });

  testWidgets("a second tap on the demo's destination shows its first tab; "
      'the tabs opened stay', (tester) async {
    final app = TestApp(bundle: bundle, signedIn: 'alice');
    await app.pump(tester, location: '/app/notes/7', screen: TestScreen.phone);
    expect(app.coordinator.section, AppSection.demo);

    await TestApp.drive(tester, app.coordinator.openSection(AppSection.demo));
    await app.settle(tester);
    expect(app.location.path, '/app/todos');
    expect(app.coordinator.module.demoPath.stack, [isA<DemoTabsLayout>()]);
    expect(app.coordinator.module.demoTabs.activeIndex, 0);
    expect(app.coordinator.module.demoTabs.opened, [NoteDetailRoute(id: '7')]);

    await app.close(tester);
  });

  testWidgets("the landing page's link opens the demo at its first tab; the "
      'tabs opened before stay', (tester) async {
    final app = TestApp(bundle: bundle, signedIn: 'alice');
    await app.pump(tester, location: '/app/notes/7', screen: TestScreen.phone);
    await TestApp.drive(tester, app.coordinator.openSection(AppSection.home));
    await app.settle(tester);
    expect(app.location.path, '/');

    await tester.tap(find.text('Try the demo'));
    await app.settle(tester);
    expect(app.location.path, '/app/todos');
    expect(app.coordinator.module.demoPath.stack, [isA<DemoTabsLayout>()]);
    expect(app.coordinator.module.demoTabs.activeIndex, 0);
    expect(app.coordinator.module.demoTabs.opened, [NoteDetailRoute(id: '7')]);

    await app.close(tester);
  });

  for (final (url, route, section) in <(String, AppRoute, String)>[
    ('/app/todos/42', TodoDetailRoute(id: '42'), 'todos'),
    ('/app/notes/7', NoteDetailRoute(id: '7'), 'notes'),
    ('/app/lab/sync', SyncLabRoute(), 'lab'),
    ('/app/lab/search', SearchLabRoute(), 'lab'),
    ('/app/lab/users', UsersLabRoute(), 'lab'),
  ]) {
    testWidgets('opened by its URL, $url opens in a tab of its own, its '
        'section selected', (tester) async {
      final app = TestApp(bundle: bundle, signedIn: 'alice');
      await app.pump(tester, location: url);

      expect(tester.takeException(), isNull);
      expect(app.location.path, url);
      expect(app.coordinator.module.demoPath.stack, [isA<DemoTabsLayout>()]);
      expect(app.coordinator.module.demoTabs.opened, [route]);
      expect(app.coordinator.module.demoTabs.activeRoute, route);
      expect(DemoWindowFinder.activeId(tester), url);
      expect(
        tester.widget<AppSidebar>(find.byType(AppSidebar)).selectedId,
        section,
      );

      await app.close(tester);
    });
  }

  for (final (url, route) in <(String, AppRoute)>[
    ('/app/user', UserSheetRoute()),
    ('/app/users/new', AnotherUserSheetRoute()),
    ('/app/users/alice/forget', ForgetUserDialogRoute(userId: 'alice')),
  ]) {
    testWidgets('opened by its URL, $url lies over the window, its first tab '
        'beneath it', (tester) async {
      final app = TestApp(bundle: bundle, signedIn: 'alice');
      await app.pump(tester, location: url, screen: TestScreen.phone);

      expect(tester.takeException(), isNull);
      expect(app.location.path, url);
      expect(app.coordinator.module.demoPath.stack, [
        isA<DemoTabsLayout>(),
        route,
      ]);
      expect(app.coordinator.module.demoTabs.activeIndex, 0);

      await app.close(tester);
    });
  }

  group('closing a tab', () {
    Future<TestApp> threeTabs(WidgetTester tester) async {
      final app = TestApp(bundle: bundle, signedIn: 'alice');
      await app.pump(tester, location: '/app/notes');
      for (final tab in [
        NoteDetailRoute(id: '7'),
        TodoDetailRoute(id: '42'),
        TodoDetailRoute(id: '43'),
      ]) {
        await open(tester, app, tab);
      }
      return app;
    }

    testWidgets('its × activates the right-hand neighbour, then the '
        'left-hand one, then its section; the URL follows, in the closed '
        "tab's place in the history", (tester) async {
      final app = await threeTabs(tester);
      await tester.tap(DemoWindowFinder.tab('/app/todos/42'));
      await app.settle(tester);

      await tester.tap(DemoWindowFinder.closeOf('/app/todos/42'));
      await app.settle(tester);
      expect(app.location.path, '/app/todos/43');
      expect(
        app.coordinator.lastNavigationCommit!.historyIntent,
        NavigationHistoryIntent.replace,
      );

      await tester.tap(DemoWindowFinder.closeOf('/app/todos/43'));
      await app.settle(tester);
      expect(app.location.path, '/app/notes/7');

      await tester.tap(DemoWindowFinder.closeOf('/app/notes/7'));
      await app.settle(tester);
      expect(app.location.path, '/app/notes');
      expect(DemoWindowFinder.tabIds(tester), pinnedIds);
      expect(tester.takeException(), isNull);

      await app.close(tester);
    });

    testWidgets('closing a tab that is not on screen keeps the one that is; '
        'a pinned tab has no ×', (tester) async {
      final app = await threeTabs(tester);

      await tester.tap(DemoWindowFinder.closeOf('/app/notes/7'));
      await app.settle(tester);
      expect(app.location.path, '/app/todos/43');
      expect(DemoWindowFinder.tabIds(tester), [
        ...pinnedIds,
        '/app/todos/42',
        '/app/todos/43',
      ]);
      expect(DemoWindowFinder.closeOf('/app/notes'), findsNothing);

      await app.close(tester);
    });

    testWidgets('Alt+W — the web\'s chord, which a browser leaves to the page '
        '— closes the active tab, and not a pinned one; the × says which '
        'chord closes it', (tester) async {
      final app = await threeTabs(tester);
      expect(DemoWindowFinder.closeOf('/app/todos/43'), findsOneWidget);
      expect(
        find.byTooltip('Close tab (${closeTabHint(TargetPlatform.android)})'),
        findsOneWidget,
      );

      Future<void> altW() async {
        await tester.sendKeyDownEvent(LogicalKeyboardKey.altLeft);
        await tester.sendKeyEvent(LogicalKeyboardKey.keyW);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.altLeft);
        await app.settle(tester);
      }

      await altW();
      expect(app.location.path, '/app/todos/42');
      expect(app.coordinator.module.demoTabs.opened, [
        NoteDetailRoute(id: '7'),
        TodoDetailRoute(id: '42'),
      ]);

      await tester.tap(DemoWindowFinder.section('Search'));
      await app.settle(tester);
      await altW();
      expect(app.location.path, '/app/search');
      expect(app.coordinator.module.demoTabs.opened, hasLength(2));

      await app.close(tester);
    });

    // QA 2026-09-28 #11: a todo opened from the search, closed through its
    // dialog, left the Todos tab on screen.
    testWidgets('a todo opened from the search tab, closed through its '
        'dialog, goes back to the search tab', (tester) async {
      final app = TestApp(bundle: bundle, signedIn: 'alice');
      await app.pump(tester, location: '/app/search');
      await open(tester, app, TodoDetailRoute(id: '42'));
      expect(app.location.path, '/app/todos/42');
      DI.drafts.put(
        '/app/todos/42',
        const DemoDraft(label: 'Buy oat milk', values: 'edited'),
      );
      await app.settle(tester);

      await tester.sendKeyDownEvent(LogicalKeyboardKey.altLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyW);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.altLeft);
      await app.settle(tester);
      expect(app.location.path, '/app/todos/42/close');

      await tester.tap(find.widgetWithText(FilledButton, 'Close tab'));
      await app.settle(tester);
      expect(app.location.path, '/app/search');
      expect(app.coordinator.module.demoTabs.opened, isEmpty);

      await app.close(tester);
    });

    testWidgets('a tab with unsaved edits is marked, and asks first with a '
        'dialog route: kept, it stays with its edits; closed, both go', (
      tester,
    ) async {
      final app = await threeTabs(tester);
      DI.drafts.put(
        '/app/todos/42',
        const DemoDraft(label: 'Buy oat milk', values: 'edited'),
      );
      await app.settle(tester);
      expect(DemoWindowFinder.appTab(tester, '/app/todos/42').dirty, isTrue);
      expect(
        DemoWindowFinder.appTab(tester, '/app/todos/42').label,
        'Buy oat milk',
      );
      await tester.tap(DemoWindowFinder.tab('/app/todos/42'));
      await app.settle(tester);

      await tester.tap(DemoWindowFinder.closeOf('/app/todos/42'));
      await app.settle(tester);
      expect(app.location.path, '/app/todos/42/close');
      expect(app.coordinator.module.demoPath.stack, [
        isA<DemoTabsLayout>(),
        CloseTabDialogRoute(tab: TodoDetailRoute(id: '42')),
      ]);
      expect(find.text('Close “Buy oat milk”?'), findsOneWidget);

      await tester.tap(find.text('Keep editing'));
      await app.settle(tester);
      expect(app.location.path, '/app/todos/42');
      expect(DI.drafts.isDirty('/app/todos/42'), isTrue);
      expect(
        app.coordinator.module.demoTabs.opened,
        contains(TodoDetailRoute(id: '42')),
      );

      await tester.tap(DemoWindowFinder.closeOf('/app/todos/42'));
      await app.settle(tester);
      await tester.tap(find.widgetWithText(FilledButton, 'Close tab'));
      await app.settle(tester);
      expect(app.location.path, '/app/todos/43');
      expect(DI.drafts.isDirty('/app/todos/42'), isFalse);
      expect(app.coordinator.module.demoPath.stack, [isA<DemoTabsLayout>()]);
      expect(app.coordinator.module.demoTabs.opened, [
        NoteDetailRoute(id: '7'),
        TodoDetailRoute(id: '43'),
      ]);
      expect(tester.takeException(), isNull);

      await app.close(tester);
    });

    testWidgets("the dialog's URL opened by a link asks over its tab", (
      tester,
    ) async {
      final app = TestApp(bundle: bundle, signedIn: 'alice');
      await app.pump(tester, location: '/app/notes/7/close');

      expect(app.location.path, '/app/notes/7/close');
      expect(app.coordinator.module.demoPath.stack, [
        isA<DemoTabsLayout>(),
        CloseTabDialogRoute(tab: NoteDetailRoute(id: '7')),
      ]);
      expect(
        app.coordinator.module.demoTabs.activeRoute,
        NoteDetailRoute(id: '7'),
      );
      expect(find.text('Close “this tab”?'), findsOneWidget);

      await app.close(tester);
    });
  });

  group('the window', () {
    testWidgets('maximized, it fills the viewport — the site\'s masthead and '
        'navigation step aside — and its state is the cubit\'s; restored, '
        'they come back', (tester) async {
      final app = TestApp(bundle: bundle, signedIn: 'alice');
      await app.pump(tester, location: '/app/todos');
      final viewport = TestScreen.desktop.size;

      await tester.tap(find.byTooltip('Maximize'));
      await app.settle(tester);
      expect(DI.demoWindow.value.maximized, isTrue);
      expect(find.byType(AppMasthead), findsNothing);
      expect(find.byType(AppNavRail), findsNothing);
      expect(
        tester.getSize(find.byKey(const ValueKey('app-window-frame'))),
        viewport,
      );
      expect(app.location.path, '/app/todos');

      await tester.tap(find.byTooltip('Restore'));
      await app.settle(tester);
      expect(DI.demoWindow.value.maximized, isFalse);
      expect(find.byType(AppMasthead), findsOneWidget);
      expect(find.byType(AppNavRail), findsOneWidget);
      expect(tester.takeException(), isNull);

      await app.close(tester);
    });

    testWidgets('its close button goes back to the page of the site the '
        'reader came from, and puts a maximized window back in the page', (
      tester,
    ) async {
      final app = TestApp(bundle: bundle, signedIn: 'alice');
      await app.pump(tester, location: '/docs/testing');
      await TestApp.drive(tester, app.coordinator.openSection(AppSection.demo));
      await app.settle(tester);
      expect(app.location.path, '/app/todos');
      DI.demoWindow.setMaximized(true);
      await app.settle(tester);

      await tester.tap(find.byTooltip('Back to the site'));
      await app.settle(tester);
      expect(app.location.path, '/docs/testing');
      expect(DI.demoWindow.value.maximized, isFalse);

      await app.close(tester);
    });

    testWidgets("the sidebar's fold is the reader's, kept by the window's "
        'cubit', (tester) async {
      final app = TestApp(bundle: bundle, signedIn: 'alice');
      await app.pump(tester, location: '/app/todos');
      expect(DemoWindowFinder.section('Notes'), findsOneWidget);

      await tester.tap(find.byTooltip('Collapse the sidebar'));
      await app.settle(tester);
      expect(DI.demoWindow.value.sidebarCollapsed, isTrue);
      expect(DemoWindowFinder.section('Notes'), findsNothing);

      await tester.tap(find.byTooltip('Open the sidebar'));
      await app.settle(tester);
      expect(DI.demoWindow.value.sidebarCollapsed, isFalse);

      await app.close(tester);
    });

    testWidgets('the navigation counts the changes waiting to be sent, by '
        'section', (tester) async {
      final app = TestApp(bundle: bundle, signedIn: 'alice');
      await app.pump(tester, location: '/app/todos');
      final session = app.session.value.session!;

      await TestApp.drive(tester, session.todos.create(title: 'One'));
      await TestApp.drive(tester, session.todos.create(title: 'Two'));
      await TestApp.drive(tester, session.notes.create(title: 'Three'));
      await app.settle(tester);

      expect(find.byTooltip('2 waiting to be sent'), findsOneWidget);
      expect(find.byTooltip('1 waiting to be sent'), findsOneWidget);

      await app.close(tester);
    });

    testWidgets('a switch of user closes the tabs of the last one, and '
        'their unsaved edits', (tester) async {
      final app = TestApp(bundle: bundle, signedIn: 'alice');
      await app.pump(tester, location: '/app/todos/42');
      DI.drafts.put('/app/todos/42', const DemoDraft(label: 'x', values: 'y'));

      await TestApp.drive(tester, app.session.signIn('bob'));
      await app.settle(tester);

      expect(app.session.value.userId, 'bob');
      expect(app.coordinator.module.demoTabs.opened, isEmpty);
      expect(DI.drafts.value, isEmpty);
      expect(app.location.path, '/app/todos');
      expect(DemoWindowFinder.tabIds(tester), pinnedIds);
      expect(tester.takeException(), isNull);

      await app.close(tester);
    });
  });

  test('the close chord is Alt+W on the web, where the browser keeps ⌘W and '
      'Ctrl+W; natively the platform\'s own', () {
    // Tests run natively: the platform's chord, bound next to Alt+W.
    expect(closeTabHint(TargetPlatform.macOS), '⌘W');
    expect(closeTabHint(TargetPlatform.windows), 'Ctrl+W');
  });

  test('a section and its pinned tab', () {
    expect(TodosTab().tabId, '/app/todos');
    expect(TodoDetailRoute(id: '42').tabId, '/app/todos/42');
  });
}
