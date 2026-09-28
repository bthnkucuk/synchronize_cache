import 'dart:io';

import 'package:docs_example/config/router/coordinator.dart';
import 'package:docs_example/design/design.dart';
import 'package:docs_example/features/demo/views/demo_tabs_view.dart';
import 'package:docs_example/features/notes/views/notes_view.dart';
import 'package:docs_example/features/session/views/another_user_sheet_view.dart';
import 'package:docs_example/features/session/views/forget_user_dialog_view.dart';
import 'package:docs_example/features/session/views/user_sheet_view.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zenrouter/zenrouter.dart';

import '../../helpers/docs_bundle.dart';
import '../../helpers/test_app.dart';

/// The signed-in user's sheet, `/app/user`: the user pill of the window's
/// title bar opens it as a route over the window — never a popup menu —
/// and each of its rows goes where it says.
void main() {
  late DocsTestBundle bundle;
  setUpAll(() => bundle = DocsTestBundle.load());

  Finder row(String title) =>
      find.ancestor(of: find.text(title), matching: find.byType(AppListRow));

  Future<TestApp> openSheet(WidgetTester tester) async {
    final app = TestApp(bundle: bundle, signedIn: 'alice');
    await app.pump(tester, location: '/app/notes', screen: TestScreen.phone);
    await tester.tap(find.byTooltip('Signed in as alice'));
    await app.settle(tester);
    return app;
  }

  test('it is a place: /app/user, read back from its URL', () async {
    final coordinator = AppCoordinator();
    addTearDown(coordinator.dispose);
    expect(UserSheetRoute().toUri().toString(), '/app/user');
    expect(AppCoordinator.location.user.toString(), '/app/user');
    expect(
      await coordinator.parseRouteFromUri(Uri.parse('/app/user')),
      UserSheetRoute(),
    );
  });

  testWidgets('the user pill pushes it over the window — the tab below stays '
      'what it was — with the signed-in user marked', (tester) async {
    final app = await openSheet(tester);

    expect(app.location.path, '/app/user');
    expect(app.coordinator.module.demoPath.stack, [
      isA<DemoTabsLayout>(),
      UserSheetRoute(),
    ]);
    expect(app.coordinator.module.demoTabs.activeRoute, NotesTab());
    expect(find.text('Signed in as alice'), findsOneWidget);
    expect(tester.widget<AppListRow>(row('alice')).selected, isTrue);
    for (final title in [
      'Switch to bob',
      'Another user…',
      'Sign out',
      'Forget alice on this device',
    ]) {
      expect(row(title), findsOneWidget, reason: title);
      expect(tester.widget<AppListRow>(row(title)).selected, isFalse);
    }
    expect(tester.takeException(), isNull);

    await app.close(tester);
  });

  testWidgets('opened by its URL, it lies over the window', (tester) async {
    final app = TestApp(bundle: bundle, signedIn: 'alice');
    await app.pump(tester, location: '/app/user');

    expect(app.coordinator.module.demoPath.stack, [
      isA<DemoTabsLayout>(),
      UserSheetRoute(),
    ]);
    expect(row('Sign out'), findsOneWidget);

    await app.close(tester);
  });

  testWidgets('"Another user…" and "Forget …" take its place: back from them '
      'returns to the window', (tester) async {
    var app = await openSheet(tester);
    await tester.tap(find.text('Another user…'));
    await app.settle(tester);
    expect(app.location.path, '/app/users/new');
    expect(app.coordinator.module.demoPath.stack, [
      isA<DemoTabsLayout>(),
      AnotherUserSheetRoute(),
    ]);
    expect(
      app.coordinator.lastNavigationCommit!.historyIntent,
      NavigationHistoryIntent.replace,
    );
    await app.close(tester);

    app = await openSheet(tester);
    await tester.tap(find.text('Forget alice on this device'));
    await app.settle(tester);
    expect(app.location.path, '/app/users/alice/forget');
    expect(app.coordinator.module.demoPath.stack, [
      isA<DemoTabsLayout>(),
      ForgetUserDialogRoute(userId: 'alice'),
    ]);
    await app.close(tester);
  });

  testWidgets('"Switch to bob" closes it and signs bob in; "Sign out" closes '
      'it and shows the sign-in, with the way back', (tester) async {
    final app = await openSheet(tester);
    await tester.tap(find.text('Switch to bob'));
    await app.settle(tester);
    await tester.pump(const Duration(seconds: 1));
    expect(app.session.value.userId, 'bob');
    expect(app.coordinator.module.demoPath.stack, [isA<DemoTabsLayout>()]);
    expect(app.location.path, '/app/notes');

    await tester.tap(find.byTooltip('Signed in as bob'));
    await app.settle(tester);
    await tester.tap(find.text('Sign out'));
    await app.settle(tester);
    expect(app.session.value.signedIn, isFalse);
    expect(app.location.path, '/app/sign-in');
    expect(app.location.queryParameters['next'], '/app/notes');
    expect(tester.takeException(), isNull);

    await app.close(tester);
  });

  testWidgets('it closes like every sheet — its close button, Escape — '
      'back to the tab it was opened over', (tester) async {
    final app = await openSheet(tester);
    await tester.tap(find.byTooltip('Close'));
    await app.settle(tester);
    await tester.pump(const Duration(seconds: 1));
    expect(app.location.path, '/app/notes');
    expect(app.coordinator.module.demoPath.stack, [isA<DemoTabsLayout>()]);

    await tester.tap(find.byTooltip('Signed in as alice'));
    await app.settle(tester);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await app.settle(tester);
    await tester.pump(const Duration(seconds: 1));
    expect(app.location.path, '/app/notes');
    expect(find.byType(AppSheetLayout), findsNothing);

    await app.close(tester);
  });

  test('no popup menu is left in the app: menus are sheet routes', () {
    // Code, not comments: the design's masthead action documents how it
    // would draw a Material menu button, should one ever be put in it.
    final menu = RegExp(r'PopupMenuButton|PopupMenuItem|showMenu\(');
    final offenders = [
      for (final file in Directory('lib').listSync(recursive: true))
        if (file is File && file.path.endsWith('.dart'))
          for (final (index, line) in file.readAsLinesSync().indexed)
            if (!line.trimLeft().startsWith('//') && menu.hasMatch(line))
              '${file.path}:${index + 1}',
    ];
    expect(offenders, isEmpty);
  });
}
