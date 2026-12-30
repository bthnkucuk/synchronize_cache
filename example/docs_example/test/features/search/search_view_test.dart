import 'package:bloc_signals_flutter/bloc_signals_flutter.dart';
import 'package:docs_example/design/design.dart';
import 'package:docs_example/features/docs/views/docs_contents_sheet_view.dart';
import 'package:docs_example/features/docs/views/docs_page_view.dart';
import 'package:docs_example/features/home/views/landing_view.dart';
import 'package:docs_example/features/search/cubit/search_palette_cubit.dart';
import 'package:docs_example/features/search/views/search_view.dart';
import 'package:docs_example/features/shell/views/site_shell_view.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../helpers/docs_bundle.dart';
import '../../helpers/test_app.dart';

/// `/search`: the site's search as a palette over the page on screen — the
/// masthead's trigger and the keyboard open it, the URL is the search, Esc,
/// the scrim and the browser's back close it and leave the page as it was,
/// and a result opens its page at its section in the palette's place.
void main() {
  late DocsTestBundle bundle;
  setUpAll(() => bundle = DocsTestBundle.load());
  tearDown(SearchRoute.forgetLast);

  /// What the app told the browser: each new URL, and whether it replaced
  /// the current history entry.
  List<(String, bool)> reported(WidgetTester tester) {
    final reports = <(String, bool)>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.navigation,
      (call) async {
        if (call.method == 'routeInformationUpdated') {
          final arguments = call.arguments as Map<Object?, Object?>;
          reports.add((
            arguments['uri']! as String,
            arguments['replace'] as bool? ?? false,
          ));
        }
        return null;
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.navigation,
        null,
      ),
    );
    return reports;
  }

  /// An app whose docs are indexed, opened at [location].
  Future<TestApp> opened(
    WidgetTester tester, {
    String location = '/docs/sync-engine',
    TestScreen screen = TestScreen.desktop,
  }) async {
    final app = TestApp(bundle: bundle);
    await TestApp.drive(tester, app.docsIndex.start());
    await app.pump(tester, location: location, screen: screen);
    return app;
  }

  bool paletteOpen(TestApp app) =>
      app.coordinator.root.activeRoute is SearchRoute;

  Finder paletteField() => find.descendant(
    of: find.byType(AppPalette),
    matching: find.byType(TextField),
  );

  Future<void> type(WidgetTester tester, TestApp app, String text) async {
    await tester.enterText(paletteField(), text);
    // The palette waits for the typing to pause, then the search runs.
    await tester.pump(const Duration(milliseconds: 100));
    await app.settle(tester);
  }

  Future<void> press(
    WidgetTester tester,
    LogicalKeyboardKey key, {
    LogicalKeyboardKey? modifier,
    String? character,
  }) async {
    if (modifier != null) await tester.sendKeyDownEvent(modifier);
    await tester.sendKeyEvent(key, character: character);
    if (modifier != null) await tester.sendKeyUpEvent(modifier);
  }

  /// The rows the palette marks as the active one.
  List<AppListRow> activeRows(WidgetTester tester) => tester
      .widgetList<AppListRow>(
        find.descendant(
          of: find.byType(AppPalette),
          matching: find.byType(AppListRow),
        ),
      )
      .where((row) => row.selected)
      .toList();

  for (final (screen, location) in [
    (TestScreen.desktop, '/'),
    (TestScreen.desktop, '/logs'),
    (TestScreen.tablet, '/docs'),
    (TestScreen.phone, '/docs/sync-engine'),
    (TestScreen.phone, '/logs'),
  ]) {
    testWidgets('the masthead holds the search at $location on a '
        '${screen.name}: a field with its shortcut, the icon on a '
        'phone', (tester) async {
      final app = await opened(tester, location: location, screen: screen);
      final trigger = tester.widget<AppSearchTrigger>(
        find.byType(AppSearchTrigger),
      );
      expect(trigger.compact, screen == TestScreen.phone);
      if (screen != TestScreen.phone) {
        expect(find.text('Search the docs…'), findsOneWidget);
        expect(
          find.descendant(
            of: find.byType(AppSearchTrigger),
            matching: find.byType(AppKeyHint),
          ),
          findsOneWidget,
        );
      }
      await app.close(tester);
    });
  }

  testWidgets('the trigger opens the palette over the page, which stays '
      'mounted under it; the opening is one history entry', (tester) async {
    final app = await opened(tester);
    final article = tester.state(find.byType(DocArticle));
    final reports = reported(tester);

    await tester.tap(find.byType(AppSearchTrigger));
    await app.settle(tester);

    expect(paletteOpen(app), isTrue);
    expect(app.location.path, '/search');
    expect(find.byType(AppPalette), findsOneWidget);
    expect(identical(tester.state(find.byType(DocArticle)), article), isTrue);
    expect(app.coordinator.module.docsPath.stack, [
      DocsPageRoute(slug: 'sync-engine'),
    ]);
    expect(reports, [('/search', false)]);
    // The field has the focus: typing goes straight into it.
    expect(
      tester.widget<TextField>(paletteField()).focusNode!.hasFocus,
      isTrue,
    );

    await app.close(tester);
  });

  for (final (name, key, modifier, character)
      in <(String, LogicalKeyboardKey, LogicalKeyboardKey?, String?)>[
        ('⌘K', LogicalKeyboardKey.keyK, LogicalKeyboardKey.metaLeft, null),
        (
          'Ctrl+K',
          LogicalKeyboardKey.keyK,
          LogicalKeyboardKey.controlLeft,
          null,
        ),
        ('/', LogicalKeyboardKey.slash, null, '/'),
      ]) {
    testWidgets('$name opens the palette from anywhere', (tester) async {
      final app = await opened(tester, location: '/');
      await press(tester, key, modifier: modifier, character: character);
      await app.settle(tester);
      expect(paletteOpen(app), isTrue, reason: name);
      expect(app.coordinator.module.homePath.stack, [LandingRoute()]);
      await app.close(tester);
    });
  }

  testWidgets('⌘K closes the palette it opened', (tester) async {
    final app = await opened(tester);
    await press(
      tester,
      LogicalKeyboardKey.keyK,
      modifier: LogicalKeyboardKey.metaLeft,
    );
    await app.settle(tester);
    expect(paletteOpen(app), isTrue);

    await press(
      tester,
      LogicalKeyboardKey.keyK,
      modifier: LogicalKeyboardKey.metaLeft,
    );
    await app.settle(tester);
    expect(paletteOpen(app), isFalse);
    expect(app.location.path, '/docs/sync-engine');

    await app.close(tester);
  });

  testWidgets('/ typed into a text field stays in it', (tester) async {
    final app = await opened(tester, location: '/app/sign-in');
    await tester.tap(find.widgetWithText(TextField, 'Another name'));
    await tester.pump();

    await press(tester, LogicalKeyboardKey.slash, character: '/');
    await app.settle(tester);

    expect(paletteOpen(app), isFalse);
    expect(app.location.path, '/app/sign-in');

    await app.close(tester);
  });

  for (final (how, close)
      in <(String, Future<void> Function(WidgetTester, TestApp))>[
        (
          'Esc',
          (tester, app) => tester.sendKeyEvent(LogicalKeyboardKey.escape),
        ),
        (
          'a tap on the scrim',
          (tester, app) => tester.tapAt(const Offset(12, 880)),
        ),
        (
          'the close key',
          (tester, app) => tester.tap(find.byTooltip('Close (Esc)')),
        ),
        (
          "the browser's back",
          (tester, app) => TestApp.drive(
            tester,
            app.coordinator.routerDelegate.setNewRoutePath(
              Uri.parse('/docs/sync-engine'),
            ),
          ),
        ),
        (
          'the system back',
          (tester, app) =>
              TestApp.drive(tester, app.coordinator.routerDelegate.popRoute()),
        ),
      ]) {
    testWidgets('$how closes the palette, and the page beneath is as it '
        'was', (tester) async {
      final app = await opened(tester);
      final article = tester.state(find.byType(DocArticle));
      await tester.tap(find.byType(AppSearchTrigger));
      await app.settle(tester);
      await type(tester, app, 'cursor');
      expect(paletteOpen(app), isTrue);

      await close(tester, app);
      await app.settle(tester);
      await tester.pump(const Duration(milliseconds: 300)); // it fades

      expect(paletteOpen(app), isFalse, reason: how);
      expect(
        app.coordinator.root.stack.whereType<SearchRoute>(),
        isEmpty,
        reason: how,
      );
      expect(app.coordinator.root.activeRoute, isA<SiteShellLayout>());
      expect(find.byType(AppPalette), findsNothing, reason: how);
      expect(app.location.toString(), '/docs/sync-engine', reason: how);
      expect(
        identical(tester.state(find.byType(DocArticle)), article),
        isTrue,
        reason: how,
      );
      expect(tester.takeException(), isNull);

      await app.close(tester);
    });
  }

  /// Whether the keyboard's focus is somewhere in the palette.
  bool focusInPalette() {
    final context = FocusManager.instance.primaryFocus?.context;
    if (context == null) return false;
    if (context.widget is SearchView) return true;
    var inside = false;
    context.visitAncestorElements((element) {
      inside = element.widget is SearchView;
      return !inside;
    });
    return inside;
  }

  // QA 2026-09-28 #8: the keys under the list were read into the field's
  // name.
  testWidgets("the palette's keys are for the eyes: nothing reads them; "
      'the count is a live region of its own', (tester) async {
    final semantics = tester.ensureSemantics();
    final app = await opened(tester, location: '/search');

    expect(find.bySemanticsLabel(RegExp('move')), findsNothing);
    expect(
      tester.getSemantics(find.text('Search every page of the docs')),
      isSemantics(label: 'Search every page of the docs', isLiveRegion: true),
    );
    expect(
      tester.getSemantics(paletteField()),
      isSemantics(label: 'Search the docs', isTextField: true),
    );

    await app.close(tester);
    semantics.dispose();
  });

  // QA 2026-09-28 #2: two Tabs took the focus to "Try the demo" under the
  // scrim, and from there Esc no longer closed the palette.
  for (final shift in [false, true]) {
    testWidgets('${shift ? 'Shift+Tab' : 'Tab'} keeps the focus in the '
        'palette, round and round, and Esc still closes it', (tester) async {
      final app = await opened(
        tester,
        location: '/docs/search?q=outbox&sort=recency',
      );
      expect(paletteOpen(app), isTrue);
      expect(app.location.toString(), '/search?q=outbox&sort=recency');
      expect(focusInPalette(), isTrue);

      // Round: the field, the close key, the order chips, every result —
      // until a stop comes again. (A result row once lost the focus the
      // moment it took it — its ring rebuilt it, QA round 4 — and the
      // round was three stops long.)
      final visited = <FocusNode>{};
      var round = false;
      for (var i = 0; i < 80 && !round; i++) {
        if (shift) await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        if (shift) await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
        await tester.pump();
        expect(focusInPalette(), isTrue, reason: 'after ${i + 1} Tab(s)');
        round = !visited.add(FocusManager.instance.primaryFocus!);
      }
      expect(round, isTrue, reason: 'it went round');
      expect(visited.length, greaterThanOrEqualTo(3));

      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await app.settle(tester);
      await tester.pump(const Duration(milliseconds: 300)); // it fades

      expect(paletteOpen(app), isFalse);
      expect(app.location.toString(), '/');
      await app.close(tester);
    });
  }

  testWidgets('typing searches: the URL changes in place — no history entry '
      'per keystroke — and the pages that match show their section, the '
      'words marked', (tester) async {
    final app = await opened(tester);
    await tester.tap(find.byType(AppSearchTrigger));
    await app.settle(tester);
    final route = app.coordinator.root.activeRoute! as SearchRoute;
    final reports = reported(tester);

    await type(tester, app, 'flush');
    await type(tester, app, 'flushing');

    expect(app.location.toString(), '/search?q=flushing');
    expect(identical(app.coordinator.root.activeRoute, route), isTrue);
    expect(app.coordinator.root.stack, hasLength(2));
    expect(reports, isNotEmpty);
    expect(reports.map((r) => r.$2), everyElement(isTrue));
    expect(find.textContaining(' › Users', findRichText: true), findsOneWidget);
    expect(find.textContaining(RegExp(r'^1 page · ')), findsOneWidget);
    // The snippet marks the word.
    final marks = tester.widgetList<AppSearchMark>(find.byType(AppSearchMark));
    expect(
      marks.expand((mark) => mark.segments).where((s) => s.isMatch),
      isNotEmpty,
    );

    // Nothing found says what was searched for.
    await type(tester, app, 'quokkaquokka');
    expect(find.text('Nothing found for “quokkaquokka”.'), findsOneWidget);

    await app.close(tester);
  });

  testWidgets('the arrows move the active answer, Enter opens it at its '
      'section in the palette\'s place in the history', (tester) async {
    final app = await opened(tester, location: '/docs/testing');
    await tester.tap(find.byType(AppSearchTrigger));
    await app.settle(tester);
    await type(tester, app, 'sync');
    final palette = BlocSignalProvider.of<SearchPaletteCubit>(
      tester.element(find.byType(AppPalette)),
    );

    expect(activeRows(tester), hasLength(1));
    expect(palette.value, 0);
    final rows = find.descendant(
      of: find.byType(AppPalette),
      matching: find.byType(AppListRow),
    );
    expect(tester.widgetList(rows).length, greaterThan(2));
    expect(tester.widget<AppListRow>(rows.first).selected, isTrue);

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump();
    expect(palette.value, 1);
    expect(activeRows(tester), hasLength(1));
    expect(tester.widget<AppListRow>(rows.at(1)).selected, isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.pump();
    expect(palette.value, 1);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.pump();
    expect(palette.value, 0, reason: 'the first answer is as far as it goes');

    await type(tester, app, 'flushing');
    final reports = reported(tester);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await app.settle(tester);
    await tester.pump(const Duration(milliseconds: 300));

    expect(paletteOpen(app), isFalse);
    expect(app.location.toString(), '/docs/sync-engine#users');
    expect(app.coordinator.module.docsPath.stack, [
      DocsPageRoute(slug: 'testing'),
      DocsPageRoute(slug: 'sync-engine'),
    ]);
    // The page takes the palette's entry: back returns to the page the
    // search was opened on.
    expect(reports, [('/docs/sync-engine#users', true)]);
    // The search that led somewhere is remembered.
    expect(await TestApp.drive(tester, app.settings.recentSearches()), [
      'flushing',
    ]);

    await app.close(tester);
  });

  testWidgets('the arrows keep the active answer in view, down a list '
      'longer than the palette', (tester) async {
    final app = await opened(tester, location: '/');
    await tester.tap(find.byType(AppSearchTrigger));
    await app.settle(tester);
    final pages = (await TestApp.drive(tester, app.docs.manifest())).pages;
    final palette = find.byType(AppPalette);
    final active = find.descendant(
      of: palette,
      matching: find.byWidgetPredicate(
        (widget) => widget is AppListRow && widget.selected,
      ),
    );
    // The list is longer than the palette.
    expect(find.text(pages.last.label), findsNothing);

    for (var i = 1; i < pages.length; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pump();
      await tester.pump();
      expect(active, findsOneWidget, reason: 'answer $i');
      final row = tester.getRect(active);
      final panel = tester.getRect(palette);
      expect(row.top, greaterThanOrEqualTo(panel.top), reason: 'answer $i');
      expect(row.bottom, lessThanOrEqualTo(panel.bottom), reason: 'answer $i');
    }
    expect(
      find.descendant(of: active, matching: find.text(pages.last.label)),
      findsOneWidget,
    );

    await app.close(tester);
  });

  testWidgets('with nothing typed it offers the recent searches and the '
      'pages; a recent search searches again', (tester) async {
    final app = TestApp(bundle: bundle);
    await TestApp.drive(tester, app.docsIndex.start());
    await TestApp.drive(tester, app.settings.rememberSearch('cursor'));
    await app.pump(tester, location: '/');
    await tester.tap(find.byType(AppSearchTrigger));
    await app.settle(tester);

    expect(find.text('Recent searches'), findsOneWidget);
    expect(find.text('Pages'), findsOneWidget);
    expect(find.text('cursor'), findsOneWidget);
    expect(find.text('Quick start'), findsWidgets);

    await tester.tap(find.text('cursor'));
    await app.settle(tester);
    expect(app.location.toString(), '/search?q=cursor');
    expect(tester.widget<TextField>(paletteField()).controller!.text, 'cursor');
    expect(find.text('Recent searches'), findsNothing);

    await app.close(tester);
  });

  testWidgets('a result picked over the contents sheet takes the sheet\'s '
      'place: back returns to the page the sheet was over', (tester) async {
    final app = await opened(
      tester,
      location: '/docs/quick-start/contents',
      screen: TestScreen.phone,
    );
    expect(app.coordinator.module.docsPath.stack, [
      DocsPageRoute(slug: 'quick-start'),
      DocsContentsSheetRoute(slug: 'quick-start'),
    ]);
    await tester.tap(find.byTooltip('Search the docs'));
    await app.settle(tester);
    await type(tester, app, 'flushing');
    await tester.tap(find.textContaining(' › Users', findRichText: true));
    await app.settle(tester);
    await tester.pump(const Duration(seconds: 1));

    expect(app.location.toString(), '/docs/sync-engine#users');
    expect(app.coordinator.module.docsPath.stack, [
      DocsPageRoute(slug: 'quick-start'),
      DocsPageRoute(slug: 'sync-engine'),
    ]);

    await app.close(tester);
  });

  testWidgets('a link to /search?q= opens the landing page with the palette '
      'over it, showing that search', (tester) async {
    final app = await opened(tester, location: '/search?q=flushing');

    expect(app.location.toString(), '/search?q=flushing');
    expect(paletteOpen(app), isTrue);
    expect(app.coordinator.root.stack.first, isA<SiteShellLayout>());
    expect(app.coordinator.module.homePath.stack, [LandingRoute()]);
    expect(find.byType(LandingView, skipOffstage: false), findsOneWidget);
    expect(
      tester.widget<TextField>(paletteField()).controller!.text,
      'flushing',
    );
    expect(find.textContaining(' › Users', findRichText: true), findsOneWidget);

    await app.close(tester);
  });

  testWidgets('the old /docs/search?q= address opens the palette at its '
      'own URL — cold, and from a page', (tester) async {
    final app = await opened(tester, location: '/docs/search?q=cursor');
    expect(app.location.toString(), '/search?q=cursor');
    expect(paletteOpen(app), isTrue);
    await app.close(tester);

    final warm = await opened(tester, location: '/docs/testing');
    await TestApp.drive(
      tester,
      warm.coordinator.routerDelegate.setNewRoutePath(
        Uri.parse('/docs/search?q=cursor&sort=recency'),
      ),
    );
    await warm.settle(tester);
    expect(warm.location.toString(), '/search?q=cursor&sort=recency');
    expect(warm.coordinator.module.docsPath.stack, [
      DocsPageRoute(slug: 'testing'),
    ]);
    await warm.close(tester);
  });

  testWidgets('the browser moving back and forward over a search puts the '
      'field in step with the URL', (tester) async {
    final app = await opened(tester);
    await tester.tap(find.byType(AppSearchTrigger));
    await app.settle(tester);
    await type(tester, app, 'cursor');

    await TestApp.drive(
      tester,
      app.coordinator.routerDelegate.setNewRoutePath(
        Uri.parse('/search?q=outbox'),
      ),
    );
    await app.settle(tester);

    expect(app.coordinator.root.stack.whereType<SearchRoute>(), hasLength(1));
    expect(tester.widget<TextField>(paletteField()).controller!.text, 'outbox');
    expect(app.location.toString(), '/search?q=outbox');

    await app.close(tester);
  });

  testWidgets('on a phone the palette runs the whole width, its field on '
      'top', (tester) async {
    final app = await opened(tester, screen: TestScreen.phone);
    await tester.tap(find.byTooltip('Search the docs'));
    await app.settle(tester);

    final panel = tester.getRect(find.byType(AppPalette));
    expect(panel.width, TestScreen.phone.size.width);
    final field = tester.getRect(paletteField());
    expect(field.top, lessThan(80));
    expect(tester.takeException(), isNull);

    await app.close(tester);
  });
}
