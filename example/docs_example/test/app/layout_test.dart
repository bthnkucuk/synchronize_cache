import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../helpers/docs_bundle.dart';
import '../helpers/test_app.dart';

/// DESIGN.md's "before a screen is done": every screen at 320, 390, 900 and
/// 1440 wide, with text at 1× and 1.5×, and in the dark — nothing
/// overflows, nothing throws.
void main() {
  late DocsTestBundle bundle;
  setUpAll(() => bundle = DocsTestBundle.load());

  const locations = [
    '/',
    '/docs',
    '/docs/sync-engine',
    '/docs/quick-start/contents',
    '/search?q=cursor',
    '/app/todos',
    '/app/todos/42',
    '/app/todos/new',
    '/app/todos/42/edit',
    '/app/notes',
    '/app/notes/7',
    '/app/search',
    '/app/search?q=harbour&kinds=todos,notes',
    '/app/search/items/quotes/q1',
    '/app/lab',
    '/app/lab/sync',
    '/app/lab/search',
    '/app/lab/search/new',
    '/app/lab/users',
    '/app/sync-log',
    '/app/sync',
    '/app/user',
    '/logs',
    '/logs/filters?levels=error',
    '/nowhere',
  ];

  final looks = [
    for (final screen in TestScreen.values)
      for (final text in [1.0, 1.5]) (screen, text, ThemeMode.light),
    (TestScreen.phone, 1.0, ThemeMode.dark),
    (TestScreen.desktop, 1.0, ThemeMode.dark),
  ];

  for (final (screen, text, theme) in looks) {
    testWidgets('every screen at ${screen.size.width.toInt()} wide, text at '
        '$text×, ${theme.name}', (tester) async {
      tester.platformDispatcher.textScaleFactorTestValue = text;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final app = TestApp(bundle: bundle, signedIn: 'alice', themeMode: theme);
      await TestApp.drive(tester, app.docsIndex.start());
      await app.pump(tester, screen: screen);
      expect(tester.takeException(), isNull, reason: '/');

      for (final location in locations.skip(1)) {
        await TestApp.drive(
          tester,
          app.coordinator.routerDelegate.setNewRoutePath(Uri.parse(location)),
        );
        await app.settle(tester);
        expect(app.location.toString(), location);
        expect(tester.takeException(), isNull, reason: location);
      }

      // Signed out, the demo shows its sign-in.
      await TestApp.drive(tester, app.session.signOut());
      await app.settle(tester);
      expect(app.location.path, '/app/sign-in');
      expect(tester.takeException(), isNull, reason: '/app/sign-in');

      await app.close(tester);
    });
  }
}
