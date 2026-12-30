import 'package:docs_example/design/design.dart';
import 'package:docs_example/features/demo/views/demo_tabs_view.dart';
import 'package:docs_example/features/session/views/another_user_sheet_view.dart';
import 'package:docs_example/features/session/views/forget_user_dialog_view.dart';
import 'package:docs_example/features/session/views/user_sheet_view.dart';
import 'package:docs_example/features/session/widgets/user_pill.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../../helpers/docs_bundle.dart';
import '../../helpers/test_app.dart';

/// The user pill's menu (the user, 2026-09-29: "user ikonuna basınca sheet
/// yerine base_menu paketiyle context menu"): on a tablet or a desktop the
/// design's anchored menu next to the pill — the same entries as the user
/// sheet — and on a phone the user sheet, a route (`/app/user`). The menu
/// itself has no URL; what its rows open are routes.
void main() {
  late DocsTestBundle bundle;
  setUpAll(() => bundle = DocsTestBundle.load());

  final surface = find.byKey(AppMenu.surfaceKey);
  Finder inMenu(String text) =>
      find.descendant(of: surface, matching: find.text(text));

  /// Whether the keyboard's focus is on an item of the open menu.
  bool focusInMenu() {
    final focused = FocusManager.instance.primaryFocus?.context;
    if (focused == null) return false;
    var inside = false;
    focused.visitAncestorElements((element) {
      inside = element.widget.key == AppMenu.surfaceKey;
      return !inside;
    });
    return inside;
  }

  Future<TestApp> openApp(
    WidgetTester tester, {
    TestScreen screen = TestScreen.desktop,
    ThemeMode themeMode = ThemeMode.light,
  }) async {
    final app = TestApp(
      bundle: bundle,
      signedIn: 'alice',
      themeMode: themeMode,
    );
    await app.pump(tester, location: '/app/todos', screen: screen);
    return app;
  }

  testWidgets('a tap on the pill opens the menu under it: alice marked, the '
      'other users, "Another user…", "Sign out", "Forget alice…" — no '
      'route, no URL, no popup menu', (tester) async {
    final app = await openApp(tester);
    await tester.tap(find.byTooltip('Signed in as alice'));
    await app.settle(tester);

    expect(surface, findsOneWidget);
    expect(
      tester.getTopLeft(surface).dy,
      greaterThanOrEqualTo(tester.getBottomLeft(find.byType(UserPill)).dy),
    );
    for (final text in [
      'USERS ON DEVICE A',
      'alice',
      'bob',
      'carol',
      'Another user…',
      'Sign out',
      'Forget alice…',
    ]) {
      expect(inMenu(text), findsOneWidget, reason: text);
    }
    // The signed-in user carries the check; nobody else does.
    expect(
      find.descendant(of: surface, matching: find.byIcon(LucideIcons.check)),
      findsOneWidget,
    );
    expect(app.location.path, '/app/todos');
    expect(app.coordinator.module.demoPath.stack, [isA<DemoTabsLayout>()]);
    expect(find.byType(PopupMenuButton<Object?>), findsNothing);
    expect(tester.takeException(), isNull);

    // A second tap closes it.
    await tester.tap(find.byTooltip('Signed in as alice'));
    await app.settle(tester);
    expect(surface, findsNothing);

    await app.close(tester);
  });

  testWidgets('a pick switches the window to that user: bob signed in, the '
      'menu gone, the tab kept', (tester) async {
    final app = await openApp(tester);
    await tester.tap(find.byTooltip('Signed in as alice'));
    await app.settle(tester);
    await tester.tap(inMenu('bob'));
    await app.settle(tester);
    await tester.pump(const Duration(seconds: 1));

    expect(surface, findsNothing);
    expect(app.session.value.userId, 'bob');
    expect(find.byTooltip('Signed in as bob'), findsOneWidget);
    expect(app.location.path, '/app/todos');

    await app.close(tester);
  });

  testWidgets('the keyboard: Enter on the pill opens the menu on its first '
      'item, ↓ moves, Esc closes it and the focus is back on the pill; '
      'Enter on an item picks it', (tester) async {
    final app = await openApp(tester);
    final pill = Focus.of(
      tester.element(
        find.descendant(
          of: find.byType(UserPill),
          matching: find.text('alice'),
        ),
      ),
    );
    pill.requestFocus();
    await tester.pump();
    expect(pill.hasPrimaryFocus, isTrue);

    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await app.settle(tester);
    expect(surface, findsOneWidget);
    // The first item has the focus: alice.
    expect(focusInMenu(), isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await app.settle(tester);
    expect(surface, findsNothing);
    expect(pill.hasPrimaryFocus, isTrue);

    // Enter, ↓ (alice → bob), Enter: bob.
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await app.settle(tester);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await app.settle(tester);
    await tester.pump(const Duration(seconds: 1));
    expect(surface, findsNothing);
    expect(app.session.value.userId, 'bob');

    await app.close(tester);
  });

  testWidgets('"Another user…" opens its sheet route over the window; '
      'Cancel comes back to the tab', (tester) async {
    final app = await openApp(tester);
    await tester.tap(find.byTooltip('Signed in as alice'));
    await app.settle(tester);
    await tester.tap(inMenu('Another user…'));
    await app.settle(tester);

    expect(surface, findsNothing);
    expect(app.location.path, '/app/users/new');
    expect(app.coordinator.module.demoPath.stack, [
      isA<DemoTabsLayout>(),
      AnotherUserSheetRoute(),
    ]);
    await tester.tap(find.widgetWithText(OutlinedButton, 'Cancel'));
    await app.settle(tester);
    await tester.pump(const Duration(seconds: 1));
    expect(app.location.path, '/app/todos');
    expect(app.session.value.userId, 'alice');

    await app.close(tester);
  });

  testWidgets('"Forget alice…" asks in its dialog route over the window; '
      'Cancel keeps her', (tester) async {
    final app = await openApp(tester);
    await tester.tap(find.byTooltip('Signed in as alice'));
    await app.settle(tester);
    await tester.tap(inMenu('Forget alice…'));
    await app.settle(tester);

    expect(app.location.path, '/app/users/alice/forget');
    expect(app.coordinator.module.demoPath.stack, [
      isA<DemoTabsLayout>(),
      ForgetUserDialogRoute(userId: 'alice'),
    ]);
    expect(find.text('Forget alice on this device?'), findsOneWidget);
    await tester.tap(find.widgetWithText(TextButton, 'Cancel'));
    await app.settle(tester);
    await tester.pump(const Duration(seconds: 1));
    expect(app.location.path, '/app/todos');
    expect(app.session.value.userId, 'alice');

    await app.close(tester);
  });

  testWidgets('"Sign out" signs out: the sign-in, with the way back', (
    tester,
  ) async {
    final app = await openApp(tester);
    await tester.tap(find.byTooltip('Signed in as alice'));
    await app.settle(tester);
    await tester.tap(inMenu('Sign out'));
    await app.settle(tester);

    expect(app.session.value.signedIn, isFalse);
    expect(app.location.path, '/app/sign-in');
    expect(app.location.queryParameters['next'], '/app/todos');

    await app.close(tester);
  });

  testWidgets('the adaptive rule: at 375 wide the pill opens the user sheet, '
      'a route — no menu', (tester) async {
    final app = TestApp(bundle: bundle, signedIn: 'alice');
    tester.view.physicalSize = const Size(375, 812);
    await app.pump(tester, location: '/app/todos', screen: TestScreen.phone);
    tester.view.physicalSize = const Size(375, 812);
    await app.settle(tester);

    await tester.tap(find.byTooltip('Signed in as alice'));
    await app.settle(tester);
    expect(surface, findsNothing);
    expect(app.location.path, '/app/user');
    expect(app.coordinator.module.demoPath.activeRoute, UserSheetRoute());
    expect(tester.takeException(), isNull);

    await app.close(tester);
  });

  testWidgets('a long-press opens it on a touch tablet; in the dark theme it '
      'is the dark sheet', (tester) async {
    final app = await openApp(
      tester,
      screen: TestScreen.tablet,
      themeMode: ThemeMode.dark,
    );
    await tester.longPress(find.byType(UserPill));
    await app.settle(tester);
    expect(surface, findsOneWidget);
    final box = tester.widget<DecoratedBox>(
      find.descendant(of: surface, matching: find.byType(DecoratedBox)).first,
    );
    expect((box.decoration as BoxDecoration).color, AppColors.dark.sheet);
    expect(tester.takeException(), isNull);

    await app.close(tester);
  });
}
