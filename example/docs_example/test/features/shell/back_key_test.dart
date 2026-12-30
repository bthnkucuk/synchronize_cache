import 'dart:async';
import 'dart:ui' show AppLifecycleState;

import 'package:docs_example/config/di.dart';
import 'package:docs_example/features/demo/views/demo_tabs_view.dart';
import 'package:docs_example/features/docs/views/docs_page_view.dart';
import 'package:docs_example/features/shell/site_navigation.dart';
import 'package:docs_example/features/todos/views/todo_detail_view.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart' show AlertDialog;
import 'package:offline_first_sync_drift/offline_first_sync_drift.dart';
import 'package:zenrouter/zenrouter.dart';

import '../../helpers/docs_bundle.dart';
import '../../helpers/test_app.dart';

/// Android's back — the key, the gesture — as the app answers it: what a
/// section shows pops first (a sheet, a page over the section's first),
/// and at a section's first page back goes where the site's own way back
/// goes — the demo's window to the page it was opened from (its close,
/// "Back to the site"), the docs and the log to Home. Only at Home does
/// back leave the app, as at any app's start.
///
/// Since Android 16 (an app targeting API 36: predictive back) the system
/// asks the app only while the framework has told the engine that it takes
/// back (`SystemNavigator.setFrameworkHandlesBack`); otherwise the system
/// takes the app away at once. Both are tested: what the engine is told,
/// and what a back then does (the router's `popRoute`, which the engine's
/// callback calls). On an emulator with Android 16 back on the demo and on
/// a docs page put the launcher in front (the Android round's A2).
void main() {
  late DocsTestBundle bundle;
  setUpAll(() => bundle = DocsTestBundle.load());

  /// What the engine was told, in order: whether the framework takes back.
  late List<bool> told;

  setUp(() {
    told = [];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (call) async {
          if (call.method == 'SystemNavigator.setFrameworkHandlesBack') {
            told.add(call.arguments as bool);
          }
          return null;
        });
    // As on a phone: the app on screen. The app tells the engine nothing
    // before it heard that.
    TestWidgetsFlutterBinding.instance.handleAppLifecycleStateChanged(
      AppLifecycleState.resumed,
    );
  });

  tearDown(
    () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, null),
  );

  /// A back, as the engine's callback hands it to the app.
  Future<bool> back(WidgetTester tester, TestApp app) async {
    final handled = await TestApp.drive(
      tester,
      app.coordinator.routerDelegate.popRoute(),
    );
    await app.settle(tester);
    return handled;
  }

  final android = TargetPlatformVariant.only(TargetPlatform.android);

  testWidgets(
    'back on the demo goes back to the site, where the demo was opened '
    'from — the engine told that the app takes it, and at Home that it '
    'does not',
    (tester) async {
      final app = TestApp(bundle: bundle, signedIn: 'alice');
      await app.pump(tester, screen: TestScreen.phone);
      expect(app.site.section, AppSection.home);
      expect(told.lastOrNull, isNot(isTrue), reason: 'Home: the system');

      unawaited(app.site.openSection(AppSection.demo));
      await app.settle(tester);
      expect(app.location.path, '/app/todos');
      expect(told.lastOrNull, isTrue, reason: 'the demo: the app takes back');

      expect(await back(tester, app), isTrue);
      expect(app.site.section, AppSection.home);
      expect(app.location.path, '/');
      expect(told.last, isFalse, reason: 'Home again: the system');

      expect(
        await back(tester, app),
        isFalse,
        reason: 'at Home back leaves the app',
      );

      await app.close(tester);
    },
    variant: android,
  );

  testWidgets(
    'back on a docs page opened from Home walks back to Home, and the demo '
    'opened from that page — maximized — comes back to it, in the page',
    (tester) async {
      final app = TestApp(bundle: bundle, signedIn: 'alice');
      await app.pump(tester, screen: TestScreen.phone);
      await TestApp.drive(
        tester,
        app.site.openLink(DocsPageRoute(slug: 'quick-start')),
      );
      await app.settle(tester);
      expect(app.location.path, '/docs/quick-start');
      expect(told.lastOrNull, isTrue, reason: 'the docs: the app takes back');

      unawaited(app.site.openSection(AppSection.demo));
      await app.settle(tester);
      final chrome = DI.coordinator.module.windows.focused.chrome
        ..setMaximized(true);
      await app.settle(tester);

      expect(await back(tester, app), isTrue);
      expect(app.location.path, '/docs/quick-start');
      expect(chrome.value.maximized, isFalse, reason: 'as its close does');

      final steps = <String>[];
      for (var i = 0; i < 3 && app.site.section != AppSection.home; i++) {
        expect(await back(tester, app), isTrue);
        steps.add(app.location.path);
      }
      expect(app.site.section, AppSection.home, reason: 'steps: $steps');
      expect(app.location.path, '/');
      expect(told.last, isFalse);

      await app.close(tester);
    },
    variant: android,
  );

  testWidgets(
    "a sheet over the demo closes first: back pops what the section shows "
    'before it leaves the section',
    (tester) async {
      final app = TestApp(bundle: bundle, signedIn: 'alice');
      await app.pump(tester, screen: TestScreen.phone, location: '/');
      unawaited(app.site.openSection(AppSection.demo));
      await app.settle(tester);
      unawaited(app.coordinator.recoverUri(Uri.parse('/app/todos/new')));
      await app.settle(tester);
      expect(app.location.path, '/app/todos/new');

      expect(await back(tester, app), isTrue);
      expect(app.location.path, '/app/todos');
      expect(app.site.section, AppSection.demo);

      expect(await back(tester, app), isTrue);
      expect(app.location.path, '/');

      await app.close(tester);
    },
    variant: android,
  );

  testWidgets(
    'a dialog no back closes — a conflict waiting for its answer — stays, '
    'and back does not take the reader away from it',
    (tester) async {
      final app = TestApp(bundle: bundle, signedIn: 'alice');
      await app.pump(tester, screen: TestScreen.phone);
      unawaited(app.site.openSection(AppSection.demo));
      await app.settle(tester);
      final conflicts = app.session.value.session!.sync.conflicts;
      final now = DateTime.now().toUtc();
      Map<String, Object?> todo(String title) => {
        'id': 'test-id',
        'title': title,
        'completed': false,
        'priority': 3,
        'updated_at': now.toIso8601String(),
      };
      final answer = conflicts.resolve(
        Conflict(
          kind: 'todos',
          entityId: 'test-id',
          opId: 'op-test-id',
          localData: todo('Here'),
          serverData: todo('There'),
          localTimestamp: now,
          serverTimestamp: now,
          operationType: OpType.upsert,
        ),
      );
      await app.settle(tester);
      expect(app.location.path, '/app/todos/test-id/conflict');

      expect(await back(tester, app), isTrue, reason: 'the app took it');
      expect(app.location.path, '/app/todos/test-id/conflict');
      expect(app.site.section, AppSection.demo);
      expect(find.byType(AlertDialog), findsOneWidget);

      await tester.tap(find.text('Use server'));
      await app.settle(tester);
      expect(await TestApp.drive(tester, answer), isA<AcceptServer>());
      await TestApp.letToastsGo(tester);
      await app.close(tester);
    },
    variant: android,
  );

  testWidgets(
    "an item tab — a todo opened from the list — goes back to its section "
    'first, as its head\'s arrow ("Back to todos") does, the tab kept; the '
    'section, then, to the site',
    (tester) async {
      final app = TestApp(bundle: bundle, signedIn: 'alice');
      await app.pump(tester, screen: TestScreen.phone);
      unawaited(app.site.openSection(AppSection.demo));
      await app.settle(tester);
      final session = app.session.value.session!;
      final todo = await TestApp.drive(
        tester,
        session.todos.create(title: 'Harbour inspection'),
      );
      unawaited(DemoTabs.open(TodoDetailRoute(id: todo.id)));
      await app.settle(tester);
      expect(app.location.path, '/app/todos/${todo.id}');
      expect(find.byTooltip('Back to todos'), findsOneWidget);

      expect(await back(tester, app), isTrue);
      expect(app.location.path, '/app/todos');
      expect(
        DemoTabs.byId('/app/todos/${todo.id}'),
        isNotNull,
        reason: 'the item tab stays open, as after its arrow',
      );

      expect(await back(tester, app), isTrue);
      expect(app.location.path, '/');

      await app.close(tester);
    },
    variant: android,
  );
}
