import 'package:docs_example/design/design.dart';
import 'package:docs_example/features/demo/views/demo_tabs_view.dart';
import 'package:docs_example/features/session/views/another_user_sheet_view.dart';
import 'package:docs_example/features/session/views/forget_user_dialog_view.dart';
import 'package:docs_example/features/session/views/user_sheet_view.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../helpers/docs_bundle.dart';
import '../../helpers/stacking.dart';
import '../../helpers/test_app.dart';

/// The user menu's sheet and dialog are routes with URLs of their own,
/// pushed and awaited for a typed result — ire's sheets and dialogs as
/// routes — and they work opened by a link as well, where nobody awaits
/// them.
void main() {
  late DocsTestBundle bundle;
  setUpAll(() => bundle = DocsTestBundle.load());

  Future<void> openMenu(WidgetTester tester, TestApp app, String user) async {
    await tester.tap(find.byTooltip('Signed in as $user'));
    await app.settle(tester);
  }

  Finder inSheet(Finder finder) =>
      find.descendant(of: find.byType(AppSheetLayout), matching: finder);

  Finder inDialog(Finder finder) =>
      find.descendant(of: find.byType(AlertDialog), matching: finder);

  testWidgets('"Another user…" opens its sheet at /app/users/new; the name '
      'is signed in and popped to whoever asked', (tester) async {
    final app = TestApp(bundle: bundle, signedIn: 'alice');
    await app.pump(tester, location: '/app/todos', screen: TestScreen.phone);

    await openMenu(tester, app, 'alice');
    await tester.tap(find.text('Another user…'));
    await app.settle(tester);
    expect(app.location.path, '/app/users/new');
    // Over the user sheet, which stays under it.
    expect(app.coordinator.module.demoPath.stack, [
      isA<DemoTabsLayout>(),
      UserSheetRoute(),
      AnotherUserSheetRoute(),
    ]);

    await tester.enterText(inSheet(find.byType(TextField)), 'no spaces');
    await tester.tap(inSheet(find.widgetWithText(FilledButton, 'Sign in')));
    await app.settle(tester);
    expect(find.textContaining('A user name is'), findsOneWidget);
    expect(app.location.path, '/app/users/new');

    await tester.enterText(inSheet(find.byType(TextField)), 'dora');
    await tester.tap(inSheet(find.widgetWithText(FilledButton, 'Sign in')));
    // Both sheets close, each sliding away: the user sheet never vanishes
    // under the other one while that one is still on screen.
    await expectStaysUnder(
      tester,
      below: find.byType(UserSheetView),
      above: find.byType(AnotherUserSheetView),
    );
    await app.settle(tester);
    await tester.pump(const Duration(seconds: 1)); // the sheets slide away
    expect(app.session.value.userId, 'dora');
    expect(app.location.path, '/app/todos');
    expect(find.byType(AppSheetLayout), findsNothing);
    expect(tester.takeException(), isNull);

    await app.close(tester);
  });

  testWidgets('pushed, the sheet and the dialog resolve to what they did', (
    tester,
  ) async {
    final app = TestApp(bundle: bundle, signedIn: 'alice');
    await app.pump(tester, location: '/app/todos', screen: TestScreen.phone);

    final named = app.coordinator.push<String>(AnotherUserSheetRoute());
    await app.settle(tester);
    await tester.enterText(inSheet(find.byType(TextField)), 'erin');
    await tester.tap(inSheet(find.widgetWithText(FilledButton, 'Sign in')));
    await app.settle(tester);
    expect(await TestApp.drive(tester, named), 'erin');

    final kept = app.coordinator.push<bool>(
      ForgetUserDialogRoute(userId: 'erin'),
    );
    await app.settle(tester);
    expect(app.location.path, '/app/users/erin/forget');
    await tester.tap(inDialog(find.widgetWithText(TextButton, 'Cancel')));
    await app.settle(tester);
    expect(await TestApp.drive(tester, kept), isFalse);
    expect(app.session.value.userId, 'erin');
    expect(app.location.path, '/app/todos');

    await app.close(tester);
  });

  testWidgets('"Forget …" asks first; forgetting signs the user out and '
      'shows the sign-in', (tester) async {
    final app = TestApp(bundle: bundle, signedIn: 'alice');
    await app.pump(tester, location: '/app/notes', screen: TestScreen.phone);

    await openMenu(tester, app, 'alice');
    await tester.tap(find.text('Forget alice on this device'));
    await app.settle(tester);
    expect(app.location.path, '/app/users/alice/forget');
    expect(inDialog(find.text('Forget alice on this device?')), findsOneWidget);

    await tester.tap(inDialog(find.widgetWithText(FilledButton, 'Forget')));
    // The dialog and the sheet under it close together, the sheet never
    // vanishing under the dialog.
    await expectStaysUnder(
      tester,
      below: find.byType(UserSheetView),
      above: find.byType(AlertDialog),
      frames: 10,
    );
    await app.settle(tester);
    await tester.pump(const Duration(seconds: 1));
    expect(app.session.value.signedIn, isFalse);
    expect(app.session.value.knownUsers, isNot(contains('alice')));
    expect(app.location.path, '/app/sign-in');
    expect(tester.takeException(), isNull);

    await app.close(tester);
  });

  testWidgets('opened by its URL — a link, a refresh — the confirm lies over '
      'the first tab, and works with nobody waiting for it', (tester) async {
    final app = TestApp(bundle: bundle, signedIn: 'alice');
    await app.pump(
      tester,
      location: '/app/users/alice/forget',
      screen: TestScreen.phone,
    );
    expect(app.location.path, '/app/users/alice/forget');
    expect(app.coordinator.module.demoPath.stack, [
      isA<DemoTabsLayout>(),
      ForgetUserDialogRoute(userId: 'alice'),
    ]);
    expect(app.coordinator.module.demoTabs.activeIndex, 0);

    await tester.tap(inDialog(find.widgetWithText(FilledButton, 'Forget')));
    await app.settle(tester);
    await tester.pump(const Duration(seconds: 1));
    expect(app.session.value.signedIn, isFalse);
    expect(app.location.path, '/app/sign-in');

    await app.close(tester);
  });

  testWidgets('the confirm reads her outbox first and names what would be '
      'lost — "1 new todo, 1 edited todo" — and follows it: once they are '
      'sent, everything reached the server', (tester) async {
    final app = TestApp(bundle: bundle, signedIn: 'alice');
    await app.pump(
      tester,
      location: '/app/users/alice/forget',
      seed: (session) async {
        // Airplane mode: nothing leaves the device.
        session.sync.network.online = false;
        final sent = await session.todos.create(title: 'Sent before');
        // As if it had been sent: none of it waits any more.
        await session.db.delete(session.db.syncOutbox).go();
        await session.todos.update(sent, title: 'Edited, never sent');
        await session.todos.create(title: 'Never sent');
      },
    );
    final lost = find.byKey(const ValueKey('forget-unsent'));
    expect(lost, findsOneWidget);
    expect(
      find.descendant(
        of: lost,
        matching: find.textContaining('1 new todo, 1 edited todo.'),
      ),
      findsOneWidget,
    );
    expect(inDialog(find.textContaining('never sent is lost')), findsNothing);

    // Sent meanwhile — the dialog open — nothing is lost any more.
    final session = app.session.value.session!;
    session.sync.network.online = true;
    await TestApp.drive(tester, session.sync.service.sendNow());
    await app.settle(tester);
    expect(lost, findsNothing);
    expect(
      inDialog(find.textContaining('Everything changed here reached the')),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);

    await TestApp.letToastsGo(tester);
    await app.close(tester);
  });
}
