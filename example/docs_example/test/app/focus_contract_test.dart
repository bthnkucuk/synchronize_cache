import 'dart:async';
import 'dart:ui';

import 'package:docs_example/config/router/app_route.dart';
import 'package:docs_example/config/router/coordinator.dart';
import 'package:docs_example/config/router/module.dart';
import 'package:docs_example/config/router/stacked_route.dart';
import 'package:docs_example/core/lost_focus_keys.dart';
import 'package:docs_example/database/tables/notes.drift.dart';
import 'package:docs_example/database/tables/todos.drift.dart';
import 'package:docs_example/design/design.dart';
import 'package:docs_example/features/design/views/design_view.dart';
import 'package:docs_example/features/docs/views/docs_page_view.dart';
import 'package:docs_example/features/logs/views/logs_view.dart';
import 'package:docs_example/features/notes/model/note.dart';
import 'package:docs_example/features/search/views/search_view.dart';
import 'package:docs_example/features/session/data/session.dart';
import 'package:docs_example/features/sync/views/sync_panel_sheet_view.dart';
import 'package:docs_example/features/sync_log/data/sync_run_store.dart';
import 'package:docs_example/features/sync_log/model/sync_run.dart';
import 'package:docs_example/features/todos/model/todo.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:offline_first_sync_drift/offline_first_sync_drift.dart'
    show SyncTrigger;

import '../helpers/docs_bundle.dart';
import '../helpers/test_app.dart';
import '../helpers/web_a11y.dart';

/// The focus contract of every sheet and dialog route (QA 2026-09-28 UI-2:
/// F6, F22, F23), for every one the manifest has, opened both ways — by a
/// tap on the page beneath (what every opener does: `coordinator.push`) and
/// by its URL (a link, a refresh):
///
/// - the focus is in the route once it has opened;
/// - Tab and Shift+Tab go round inside it — a closed loop, also where a
///   route would let them leave the page (the web);
/// - Esc closes it (the conflict dialog, which only an answer closes,
///   stays);
/// - once it is gone — the element with the browser's focus went with it —
///   the focus is back: on the control that opened it, or in the page;
///   the demo's close chord hears the keys again, and ⌘K opens the search.
///
/// Every route twice more with the accessibility tree on (QA round 3, N13,
/// N18, N19 — the app's tests had the tree off), driven the way a browser
/// drives the app then ([WebA11y]): the opener has the browser's focus, the
/// element with it goes when the route covers it or closes, and the view
/// loses the focus with it — or moves, when something shows over the page
/// and the tree is rebuilt around it; opened by a tap, the pointer rests on
/// the opener, and its tooltip shows once the route is gone (QA round 5,
/// N18, N34).
void main() {
  late DocsTestBundle bundle;
  setUpAll(() => bundle = DocsTestBundle.load());

  const todo = 'focus-todo';
  const note = 'focus-note';
  const run = '0192f0c4-7b1e-7cc3-9a52-1c2d3e4f5a6b';
  const line = '0192f0c4-7b1e-7cc3-9a52-000000000001';

  /// One URL of every sheet and dialog route of the manifest, and the URL
  /// of the page it is opened over.
  const routes = <RouteId, (String, String)>{
    DesignRouteId.sheet: ('/design/sheet', '/design'),
    DesignRouteId.sort: ('/design/sort', '/design'),
    DesignRouteId.discard: ('/design/discard', '/design'),
    DocsRouteId.contents: ('/docs/quick-start/contents', '/docs/quick-start'),
    DemoRouteId.user: ('/app/user', '/app/todos'),
    DemoRouteId.anotherUser: ('/app/users/new', '/app/todos'),
    DemoRouteId.forgetUser: ('/app/users/alice/forget', '/app/todos'),
    DemoRouteId.todoNew: ('/app/todos/new', '/app/todos'),
    DemoRouteId.todoEdit: ('/app/todos/$todo/edit', '/app/todos/$todo'),
    DemoRouteId.todoConflict: ('/app/todos/$todo/conflict', '/app/todos/$todo'),
    DemoRouteId.todoSync: ('/app/todos/$todo/sync', '/app/todos/$todo'),
    DemoRouteId.todoDelete: ('/app/todos/$todo/delete', '/app/todos/$todo'),
    DemoRouteId.todoClose: ('/app/todos/$todo/close', '/app/todos/$todo'),
    DemoRouteId.syncPanel: ('/app/sync', '/app/todos'),
    DemoRouteId.syncDiscard: ('/app/sync/discard', '/app/sync'),
    DemoRouteId.noteNew: ('/app/notes/new', '/app/notes'),
    DemoRouteId.noteEdit: ('/app/notes/$note/edit', '/app/notes/$note'),
    DemoRouteId.noteDelete: ('/app/notes/$note/delete', '/app/notes/$note'),
    DemoRouteId.noteSync: ('/app/notes/$note/sync', '/app/notes/$note'),
    DemoRouteId.noteClose: ('/app/notes/$note/close', '/app/notes/$note'),
    DemoRouteId.searchItem: ('/app/search/items/todos/$todo', '/app/search'),
    DemoRouteId.labNewItem: ('/app/lab/search/new', '/app/lab/search'),
    DemoRouteId.syncRun: ('/app/sync-log/$run', '/app/sync-log'),
    DemoRouteId.casePreferences: (
      '/app/lab/cases/preferences',
      '/app/lab/cases',
    ),
    DemoRouteId.tablesPurge: ('/app/tables/purge', '/app/tables'),
    DemoRouteId.syncLabReset: ('/app/lab/sync/reset', '/app/lab/sync'),
    DemoRouteId.searchLabReset: ('/app/lab/search/reset', '/app/lab/search'),
    DemoRouteId.usersLabReset: ('/app/lab/users/reset', '/app/lab/users'),
    DemoRouteId.tablesReset: ('/app/tables/reset', '/app/tables'),
    DemoRouteId.devices: ('/app/devices', '/app/todos'),
    DemoRouteId.newItem: ('/app/new', '/app/todos'),
    DemoRouteId.lookInside: ('/app/inside', '/app/lab'),
    DemoRouteId.deviceClose: ('/app/devices/A/close', '/app/todos'),
    LogsRouteId.entry: ('/logs/$line', '/logs'),
    LogsRouteId.clear: ('/logs/clear', '/logs'),
    LogsRouteId.filters: ('/logs/filters', '/logs'),
    LogsRouteId.download: ('/logs/download', '/logs'),
  };

  /// What a refresh finds on the device: a todo, a note and a run of the
  /// sync log for the routes that name one.
  Future<void> seed(Session session) async {
    final db = session.db;
    final now = DateTime.utc(2026, 9, 29, 10);
    await db
        .into(db.todos)
        .insert(
          Todo(
            id: todo,
            userId: 'alice',
            title: 'Keys',
            updatedAt: now,
          ).toInsertable(),
        );
    await db
        .into(db.notes)
        .insert(
          Note(
            id: note,
            userId: 'alice',
            title: 'Keys too',
            updatedAt: now,
          ).toInsertable(),
        );
    await SyncRunStore(db).save(
      SyncRun(
        id: run,
        trigger: SyncTrigger.manual,
        kinds: const {'todos'},
        push: true,
        pull: true,
        startedAt: now,
        endedAt: now.add(const Duration(milliseconds: 40)),
        device: 'A',
      ),
      keep: 50,
    );
  }

  /// The name the route's page goes by: its sheet's or its dialog's.
  String nameOf(AppRoute route) => switch (route) {
    final RouteSheet sheet => sheet.sheetName,
    final RouteDialog dialog => dialog.dialogName,
    _ => throw ArgumentError('$route is no sheet or dialog'),
  };

  bool dismissibleOf(AppRoute route) => switch (route) {
    final RouteSheet sheet => sheet.dismissible,
    final RouteDialog dialog => dialog.dismissible,
    _ => true,
  };

  /// Whether the keyboard's focus is in the route whose page is [name].
  bool focusIn(String name) {
    final context = FocusManager.instance.primaryFocus?.context;
    return context != null && ModalRoute.of(context)?.settings.name == name;
  }

  Finder trapOf(String name) => find.byWidgetPredicate(
    (widget) => widget is AppRouteFocusTrap && widget.debugLabel == name,
  );

  /// The semantics nodes of what [finder] finds — the elements of the page
  /// it is, with the tree on (a node merged into another is that one's).
  Set<int> nodesOf(WidgetTester tester, Finder finder) {
    final ids = <int>{};
    void visit(Element element) {
      if (element is RenderObjectElement) {
        var node = element.renderObject.debugSemantics;
        while (node != null && node.isMergedIntoParent) {
          node = node.parent;
        }
        if (node != null) ids.add(node.id);
      }
      element.visitChildren(visit);
    }

    visit(tester.element(finder));
    return ids;
  }

  /// The page beneath a route opened by a tap over [parent]: where its
  /// opener is.
  Finder pageAt(String parent) => switch (parent) {
    '/app/sync' => find.byType(SyncPanelView),
    _ when parent.startsWith('/app') => find.byType(AppTabStrip),
    '/design' => find.byType(DesignView),
    _ when parent.startsWith('/docs') => find.byType(DocsPageView),
    _ when parent.startsWith('/logs') => find.byType(LogsView),
    _ => throw ArgumentError('no page known at $parent'),
  };

  /// A control of [page] the keyboard can reach and the reader sees,
  /// focused: the opener.
  ///
  /// Only one on the screen: a lazy list builds a few items past its end
  /// and drops them a frame or a few later — the docs page's footer card
  /// came and went that way, and a test that took it for the opener found
  /// it gone when the route closed, as timing had it.
  Future<FocusNode> focusOpenerIn(WidgetTester tester, Finder page) async {
    final pageElement = tester.element(page.first);
    final screen =
        Offset.zero & tester.view.physicalSize / tester.view.devicePixelRatio;
    for (final node in FocusManager.instance.rootScope.traversalDescendants) {
      final context = node.context;
      if (context == null || node is FocusScopeNode) continue;
      if (!screen.overlaps(node.rect)) continue;
      var inside = false;
      context.visitAncestorElements((element) {
        inside = identical(element, pageElement);
        return !inside;
      });
      if (!inside) continue;
      node.requestFocus();
      await tester.pump();
      if (node.hasPrimaryFocus) return node;
    }
    throw StateError('nothing the keyboard reaches in $page');
  }

  /// What the browser does when the element with its focus goes with the
  /// route: the page has no focus any more.
  void pageLosesFocus(WidgetTester tester) =>
      tester.binding.handleViewFocusChanged(
        ViewFocusEvent(
          viewId: tester.view.viewId,
          state: ViewFocusState.unfocused,
          direction: ViewFocusDirection.undefined,
        ),
      );

  /// The browser with the accessibility tree on, while a test of the tree
  /// on runs.
  WebA11y? web;

  Future<void> press(
    WidgetTester tester,
    LogicalKeyboardKey key, {
    LogicalKeyboardKey? holding,
  }) async {
    if (holding != null) await tester.sendKeyDownEvent(holding);
    await tester.sendKeyEvent(key);
    if (holding != null) await tester.sendKeyUpEvent(holding);
    await tester.pump();
    web?.follow();
    await tester.pump();
  }

  /// Lets [app] settle — and, with the tree on, the browser follow it
  /// frame by frame, as it does.
  Future<void> settle(WidgetTester tester, TestApp app) async {
    final browser = web;
    if (browser == null) {
      await app.settle(tester);
      await tester.pump(const Duration(seconds: 1));
      return;
    }
    await browser.settle(frames: 10, step: const Duration(milliseconds: 50));
    await browser.settle(frames: 2, step: const Duration(milliseconds: 500));
  }

  /// The contract, from the moment [name] is open until it is gone.
  Future<void> expectContract(
    WidgetTester tester,
    TestApp app, {
    required String name,
    required bool dismissible,
    FocusNode? opener,
  }) async {
    expect(focusIn(name), isTrue, reason: 'opened, the focus is in $name');
    expect(trapOf(name), findsOneWidget, reason: '$name keeps the keyboard');
    // The browser's focus too, before the first Tab (QA round 4, N31): a
    // screen reader is in the route.
    final browser = web;
    if (browser != null) {
      expect(
        nodesOf(tester, trapOf(name)),
        contains(browser.domFocus),
        reason:
            'the browser\'s focus is in $name, not on '
            '${browser.domFocusLabel ?? browser.domFocus ?? 'the body'}',
      );
    }

    // A closed loop: Tab and Shift+Tab never leave it.
    final focus = FocusManager.instance.primaryFocus!;
    final scope = focus is FocusScopeNode ? focus : focus.enclosingScope!;
    expect(scope.traversalEdgeBehavior, TraversalEdgeBehavior.closedLoop);
    for (var i = 0; i < 12; i++) {
      await press(tester, LogicalKeyboardKey.tab);
      expect(focusIn(name), isTrue, reason: 'Tab ${i + 1} stays in $name');
    }
    for (var i = 0; i < 4; i++) {
      await press(
        tester,
        LogicalKeyboardKey.tab,
        holding: LogicalKeyboardKey.shiftLeft,
      );
      expect(focusIn(name), isTrue, reason: 'Shift+Tab stays in $name');
    }

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump();
    if (!dismissible) {
      await settle(tester, app);
      expect(trapOf(name), findsOneWidget, reason: 'only an answer closes it');
      expect(focusIn(name), isTrue);
      unawaited(app.coordinator.pop());
      await tester.pump();
    }
    // With the tree off the element with the browser's focus is the page's
    // own, and goes with the route; with it on, the browser model says so.
    if (web == null) pageLosesFocus(tester);
    await settle(tester, app);
    expect(trapOf(name), findsNothing, reason: 'Esc closed $name');

    // The focus is back — where a key is heard.
    expect(LostFocusKeys.focusLost, isFalse, reason: 'the focus is back');
    if (opener != null && dismissible) {
      expect(opener.hasPrimaryFocus, isTrue, reason: 'back on its opener');
      // And the browser's (QA round 4, N18): on the opener's element.
      if (browser != null) {
        final element = opener.context!;
        expect(
          browser.domFocus,
          tester.getSemantics(find.byElementPredicate((e) => e == element)).id,
          reason:
              'the browser\'s focus is back on the opener, not on '
              '${browser.domFocusLabel ?? browser.domFocus ?? 'the body'}',
        );
      }
    }
    final context = FocusManager.instance.primaryFocus!.context!;
    if (context.findAncestorWidgetOfExactType<AppTabStrip>() != null ||
        context.findAncestorWidgetOfExactType<AppWindow>() != null) {
      expect(
        context.findAncestorWidgetOfExactType<CallbackShortcuts>(),
        isNotNull,
        reason: "in the window: its close chord hears the keys",
      );
    }
    await press(
      tester,
      LogicalKeyboardKey.keyK,
      holding: LogicalKeyboardKey.metaLeft,
    );
    await settle(tester, app);
    expect(app.coordinator.root.activeRoute, isA<SearchRoute>());
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await settle(tester, app);
    expect(app.coordinator.root.activeRoute, isNot(isA<SearchRoute>()));
  }

  test('every sheet and dialog route of the manifest is here', () async {
    // A coordinator parses without being on screen.
    final coordinator = AppCoordinator();
    addTearDown(coordinator.dispose);
    final wrong = <String>[];
    for (final route in AppRouteModule.manifest.routes) {
      final url =
          routes[route.id]?.$1 ??
          route.path.replaceAllMapped(RegExp(r':\w+'), (_) => 'x');
      final made = await coordinator.parseRouteFromUri(Uri.parse(url));
      final liesOver = made is RouteSheet || made is RouteDialog;
      if (liesOver != routes.containsKey(route.id)) wrong.add(url);
    }
    expect(wrong, isEmpty);
    expect(routes, hasLength(37));
  });

  for (final tree in [false, true]) {
    final on = tree ? ', the accessibility tree on' : '';
    for (final MapEntry(key: id, value: (url, parent)) in routes.entries) {
      testWidgets('$url by its URL$on', (tester) async {
        web = tree ? WebA11y(tester) : null;
        final app = TestApp(bundle: bundle, signedIn: 'alice');
        await app.pump(tester, location: url, seed: seed);
        await web?.settle(frames: 4);
        final route = (await app.coordinator.parseRouteFromUri(
          Uri.parse(url),
        ))!;

        await expectContract(
          tester,
          app,
          name: nameOf(route),
          dismissible: dismissibleOf(route),
        );
        expect(tester.takeException(), isNull, reason: '$id');

        await app.close(tester);
        web?.dispose();
        web = null;
      });

      testWidgets('$url by a tap on $parent$on', (tester) async {
        web = tree ? WebA11y(tester) : null;
        final app = TestApp(bundle: bundle, signedIn: 'alice');
        await app.pump(tester, location: parent, seed: seed);
        await web?.settle(frames: 4);
        final opener = await focusOpenerIn(tester, pageAt(parent));
        // With the tree on the opener's element has the browser's focus.
        web?.follow();
        if (tree) {
          // And a person's pointer rests where they clicked, on the opener:
          // what shows under it once the route is gone — the opener's
          // tooltip — must not take the browser's focus from it. A tooltip
          // that moved the page's elements did (QA round 5, N18 and N34;
          // UI-7: the model knows a DOM move).
          final mouse = await tester.createGesture(
            kind: PointerDeviceKind.mouse,
          );
          await mouse.addPointer(location: opener.rect.center);
          addTearDown(mouse.removePointer);
        }

        final route = (await app.coordinator.parseRouteFromUri(
          Uri.parse(url),
        ))!;
        // What the control that opens it does.
        unawaited(app.coordinator.push(route));
        await settle(tester, app);

        await expectContract(
          tester,
          app,
          name: nameOf(route),
          dismissible: dismissibleOf(route),
          opener: opener,
        );
        expect(tester.takeException(), isNull, reason: '$id');

        await app.close(tester);
        web?.dispose();
        web = null;
      });
    }
  }
}
