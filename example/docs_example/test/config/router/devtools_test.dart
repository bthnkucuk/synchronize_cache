import 'package:docs_example/config/di.dart';
import 'package:docs_example/config/router/coordinator.dart';
import 'package:docs_example/config/router/devtools.dart';
import 'package:docs_example/config/router/module.dart';
import 'package:docs_example/features/shell/site_navigation.dart';
import 'package:docs_example/features/shell/widgets/theme_mode_button.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zenrouter/zenrouter.dart';
import 'package:zenrouter_devtools/zenrouter_devtools.dart';

import '../../helpers/demo_window.dart';
import '../../helpers/docs_bundle.dart';
import '../../helpers/test_app.dart';

const _launcher = ValueKey('zenrouter-debug-launcher');
const _launcherButton = ValueKey('zenrouter-debug-launcher-button');
const _panel = ValueKey('zenrouter-debug-panel');

/// zenrouter's devtools: absent until asked for — Alt+Shift+Z, or the
/// `ZENROUTER_DEVTOOLS` define — and then opened by their own launcher
/// only; their URI field reaches every deep link of the app.
void main() {
  late DocsTestBundle bundle;
  setUpAll(() => bundle = DocsTestBundle.load());

  /// A walk through the app by taps: every destination, the theme toggle, a
  /// page of the docs, the sign-in, the demo's tabs — and where each tap
  /// should land. Logs comes last: on a phone it is under the launcher.
  List<(String, Finder Function(), String?)> walk(TestScreen screen) {
    Finder destination(String label) => find.descendant(
      of: find.byType(
        screen == TestScreen.phone ? NavigationBar : NavigationRail,
      ),
      matching: find.text(label),
    );
    return [
      ('the theme toggle', () => find.byType(ThemeModeButton), '/'),
      ('Docs', () => destination('Docs'), '/docs'),
      ('a page of the docs', () => find.text('Quick Start').first, null),
      ('App', () => destination('App'), '/app/sign-in'),
      ('the sign-in as alice', () => find.text('ALICE'), '/app/todos'),
      ('the Notes section', () => DemoWindowFinder.section('Notes'), null),
      ('the Todos section', () => DemoWindowFinder.section('Todos'), null),
      // On a phone the site's bar steps aside while the demo's window is on
      // screen: the window's close is the way back to the site.
      if (screen == TestScreen.phone)
        (
          "the window's way back to the site",
          () => find.byTooltip('Back to the site'),
          '/docs/quick-start',
        ),
      ('Home', () => destination('Home'), '/'),
      ('Logs', () => destination('Logs'), '/logs'),
    ];
  }

  /// Where a tap opens the panel: the launcher's 52 px target, centered on
  /// its 40 px button.
  Rect launcherTarget(WidgetTester tester) => Rect.fromCenter(
    center: tester.getCenter(find.byKey(_launcherButton)),
    width: 52,
    height: 52,
  );

  for (final screen in [TestScreen.phone, TestScreen.desktop]) {
    testWidgets('on a ${screen.name}, nothing of the devtools is on screen '
        'until asked for, and no tap opens them', (tester) async {
      final app = TestApp(bundle: bundle);
      await app.pump(tester, screen: screen);

      for (final (name, target, lands) in walk(screen)) {
        await tester.tap(target());
        await app.settle(tester);
        expect(app.coordinator.debugOverlayOpen, isFalse, reason: name);
        expect(find.byKey(_launcher), findsNothing, reason: name);
        if (lands != null) expect(app.location.path, lands, reason: name);
      }
      expect(tester.takeException(), isNull);

      await app.close(tester);
    });

    testWidgets('on a ${screen.name}, with the launcher shown, only a tap '
        'inside its target opens the panel', (tester) async {
      await _withDevtoolsPanel(() async {
        final app = TestApp(bundle: bundle);
        await app.pump(tester, screen: screen);
        app.coordinator.toggleDevtools();
        await app.settle(tester);
        expect(find.byKey(_launcher), findsOneWidget);

        final covered = <String>[];
        for (final (name, target, _) in walk(screen)) {
          final point = tester.getCenter(target());
          final underLauncher = launcherTarget(tester).contains(point);
          await tester.tapAt(point);
          await app.settle(tester);
          expect(
            app.coordinator.debugOverlayOpen,
            underLauncher,
            reason: '$name at $point',
          );
          if (underLauncher) {
            covered.add(name);
            app.coordinator.toggleDebugOverlay();
            await app.settle(tester);
          }
        }
        debugPrint(
          'Devtools launcher on a ${screen.name} '
          '(${launcherTarget(tester)}) covers: '
          '${covered.isEmpty ? 'nothing the walk taps' : covered.join(', ')}',
        );

        await app.close(tester);
      });
    });
  }

  testWidgets('a tap on the launcher is what opens the panel', (tester) async {
    await _withDevtoolsPanel(() async {
      final app = TestApp(bundle: bundle);
      await app.pump(tester, screen: TestScreen.phone);
      app.coordinator.toggleDevtools();
      await app.settle(tester);
      expect(app.coordinator.debugOverlayOpen, isFalse);

      await tester.tap(find.byKey(_launcher));
      await app.settle(tester);

      expect(app.coordinator.debugOverlayOpen, isTrue);
      expect(find.byKey(_panel), findsOneWidget);

      await app.close(tester);
    });
  });

  testWidgets('Alt+Shift+Z shows the launcher, and hides it again with the '
      'panel', (tester) async {
    await _withDevtoolsPanel(() async {
      final app = TestApp(bundle: bundle);
      await app.pump(tester);
      Future<void> shortcut() async {
        await tester.sendKeyDownEvent(LogicalKeyboardKey.altLeft);
        await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
        await tester.sendKeyEvent(LogicalKeyboardKey.keyZ);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.altLeft);
        await app.settle(tester);
      }

      expect(app.coordinator.debugEnabled, isFalse);
      await shortcut();
      expect(app.coordinator.debugEnabled, isTrue);
      expect(find.byKey(_launcher), findsOneWidget);
      expect(app.coordinator.debugOverlayOpen, isFalse);

      await tester.tap(find.byKey(_launcher));
      await app.settle(tester);
      expect(find.byKey(_panel), findsOneWidget);

      await shortcut();
      expect(app.coordinator.debugEnabled, isFalse);
      expect(app.coordinator.debugOverlayOpen, isFalse);
      expect(find.byKey(_launcher), findsNothing);
      expect(find.byKey(_panel), findsNothing);

      await app.close(tester);
    });
  });

  testWidgets('the URI field reaches every deep link; the graph marks its '
      'path', (tester) async {
    await _withDevtoolsPanel(() async {
      final app = TestApp(bundle: bundle, signedIn: 'alice');
      await app.pump(tester);
      final coordinator = app.coordinator
        ..toggleDevtools()
        ..toggleDebugOverlay();
      await app.settle(tester);
      expect(coordinator.problems, 0);

      final panel = find.byKey(_panel);
      final expected = <String, Set<RouteId>>{
        '/docs/quick-start': {
          DocsRouteId.page,
          DocsRouteId.layout,
          ShellRouteId.shell,
        },
        '/docs/quick-start/contents': {
          DocsRouteId.contents,
          DocsRouteId.layout,
          ShellRouteId.shell,
        },
        '/search?q=cursor': {SearchRouteId.search},
        '/app/todos': {
          DemoRouteId.todos,
          DemoRouteId.tabs,
          DemoRouteId.layout,
          ShellRouteId.shell,
        },
        '/app/todos/42': {
          DemoRouteId.todo,
          DemoRouteId.tabs,
          DemoRouteId.layout,
          ShellRouteId.shell,
        },
        '/app/notes': {
          DemoRouteId.notes,
          DemoRouteId.tabs,
          DemoRouteId.layout,
          ShellRouteId.shell,
        },
        '/logs': {LogsRouteId.logs, LogsRouteId.layout, ShellRouteId.shell},
        '/': {HomeRouteId.landing, HomeRouteId.layout, ShellRouteId.shell},
        '/nowhere': {},
      };
      final report = <String>[];
      for (final MapEntry(key: uri, value: nodes) in expected.entries) {
        await tester.enterText(
          find.descendant(of: panel, matching: find.byType(CupertinoTextField)),
          uri,
        );
        await tester.tap(
          find.descendant(of: panel, matching: find.text('Navigate')),
        );
        await app.settle(tester);

        expect(coordinator.currentUri.toString(), uri);
        final graph = NavigationGraph.fromManifest(
          manifest: AppRouteModule.manifest,
          currentUri: coordinator.currentUri,
        );
        expect(graph.activeNodeIds, nodes, reason: uri);
        report.add('$uri → ${_stacks(coordinator)}');
      }
      debugPrint('Deep links through the devtools:\n  ${report.join('\n  ')}');

      await app.close(tester);
    });
  });

  testWidgets('the devtools capture the screens for their graph only while '
      'their panel is open', (tester) async {
    await _withDevtoolsPanel(() async {
      final app = TestApp(bundle: bundle);
      await app.pump(tester);
      final coordinator = app.coordinator..toggleDevtools();
      await app.settle(tester);
      expect(find.byKey(_launcher), findsOneWidget);
      expect(coordinator.debugScreenCaptureEnabled, isFalse);

      coordinator.toggleDebugOverlay();
      await app.settle(tester);
      expect(coordinator.debugScreenCaptureEnabled, isTrue);

      coordinator.toggleDebugOverlay();
      await app.settle(tester);
      expect(coordinator.debugScreenCaptureEnabled, isFalse);

      await app.close(tester);
    });
  });

  test('the quick actions are fresh routes at every read, one per URL: '
      'the panel pushes the instance it is given, and a query route '
      'disposes its notifier when it is popped', () {
    final coordinator = AppCoordinator();
    addTearDown(coordinator.dispose);
    final first = coordinator.debugRoutes;
    final second = coordinator.debugRoutes;
    // Every part is loaded in the tests, as in a native build.
    expect(first, hasLength(AppDevtools.quickActions.length));
    for (var i = 0; i < first.length; i++) {
      expect(first[i], second[i]);
      expect(first[i], isNot(same(second[i])));
    }
  });

  test('every quick action of the devtools reads back from its URL', () async {
    final coordinator = AppCoordinator();
    for (final route in coordinator.debugRoutes) {
      expect(
        await coordinator.parseRouteFromUri(route.toUri()),
        route,
        reason: '${route.toUri()}',
      );
    }
  });
}

/// Runs [body] with the devtools panel's own overflows let through: its tab
/// labels do not fit their buttons in the test font, which is the
/// package's layout, not the app's. Every other error still fails the test.
Future<void> _withDevtoolsPanel(Future<void> Function() body) async {
  final report = FlutterError.onError;
  FlutterError.onError = (details) {
    final devtools =
        '${details.exception}'.contains('overflowed') &&
        details.toString().contains('zenrouter_devtools');
    if (!devtools) report?.call(details);
  };
  try {
    await body();
  } finally {
    FlutterError.onError = report;
  }
}

/// The section on screen, and its stack — with the tab, in the demo.
String _stacks(AppCoordinator coordinator) {
  String name(RouteUnique route) {
    final props = (route as RouteTarget).props;
    return props.isEmpty
        ? '${route.runtimeType}'
        : '${route.runtimeType}(${props.join(', ')})';
  }

  final section = DI.site.section;
  final path = switch (section) {
    AppSection.home => coordinator.module.homePath,
    AppSection.docs => coordinator.module.docsPath,
    AppSection.demo => coordinator.module.demoPath,
    AppSection.logs => coordinator.module.logsPath,
  };
  final tabs = section == AppSection.demo
      ? ' tab ${coordinator.module.demoTabs.activeIndex}'
      : '';
  return '${section.name}: [${path.stack.map(name).join(', ')}]$tabs';
}
