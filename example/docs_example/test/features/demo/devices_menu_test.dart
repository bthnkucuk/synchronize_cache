import 'package:docs_example/design/design.dart';
import 'package:docs_example/features/demo/demo_windows.dart';
import 'package:docs_example/features/demo/views/devices_sheet_view.dart';
import 'package:docs_example/features/docs/views/docs_page_view.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../helpers/docs_bundle.dart';
import '../../helpers/test_app.dart';

/// The site's "App" item has the demo's devices as its menu: a right-click
/// or a long-press on it lists the windows on the page, opens another
/// device's, closes one — next to the rail's item on a desktop, as a sheet
/// route on a phone. A tap still opens the demo.
void main() {
  late DocsTestBundle bundle;
  setUpAll(() => bundle = DocsTestBundle.load());

  DemoWindows windowsOf(TestApp app) => app.coordinator.module.windows;

  List<String> idsOf(TestApp app) => [
    for (final window in windowsOf(app).all) window.id,
  ];

  Finder inRail(String label) =>
      find.descendant(of: find.byType(AppNavRail), matching: find.text(label));

  final menu = find.byKey(AppMenu.surfaceKey);

  Finder inMenu(String text) =>
      find.descendant(of: menu, matching: find.text(text));

  testWidgets('on a desktop a right-click on "App" opens the devices next '
      'to it: open one, go to one, close one', (tester) async {
    final app = TestApp(bundle: bundle, signedIn: 'alice');
    await app.pump(tester, location: '/app/todos');

    await tester.tap(inRail('App'), buttons: kSecondaryButton);
    await app.settle(tester);
    expect(menu, findsOneWidget);
    expect(inMenu('Device A'), findsOneWidget);
    expect(inMenu('Open device B'), findsOneWidget);
    expect(inMenu('Open device C'), findsOneWidget);
    expect(inMenu('Close device A'), findsNothing);
    // The menu is next to the item, not over the demo's window.
    expect(
      tester.getTopLeft(menu).dx,
      greaterThanOrEqualTo(tester.getTopRight(find.byType(AppNavRail)).dx),
    );

    await tester.tap(inMenu('Open device C'));
    await app.settle(tester);
    expect(menu, findsNothing);
    expect(idsOf(app), ['A', 'C']);
    expect(windowsOf(app).focused.id, 'C');
    expect(app.location.queryParameters['device'], 'C');

    await tester.tap(inRail('App'), buttons: kSecondaryButton);
    await app.settle(tester);
    expect(inMenu('Open device B'), findsOneWidget);
    expect(inMenu('Close device A'), findsOneWidget);
    expect(inMenu('Close device C'), findsOneWidget);
    await tester.tap(inMenu('Device A'));
    await app.settle(tester);
    expect(windowsOf(app).focused.id, 'A');
    expect(app.location.toString(), '/app/todos?device=A&devices=C');

    await tester.tap(inRail('App'), buttons: kSecondaryButton);
    await app.settle(tester);
    await tester.tap(inMenu('Close device C'));
    await app.settle(tester);
    expect(idsOf(app), ['A']);
    expect(app.location.toString(), '/app/todos');

    // A plain tap still opens the demo: its first tab.
    await tester.tap(inRail('Docs'));
    await app.settle(tester);
    await tester.tap(inRail('App'));
    await app.settle(tester);
    expect(app.location.path, '/app/todos');
    expect(menu, findsNothing);
    expect(tester.takeException(), isNull);

    await app.close(tester);
  });

  testWidgets('from another section, a device picked in the menu is where '
      'the reader goes: the demo, in that window', (tester) async {
    final app = TestApp(
      bundle: bundle,
      signedIn: 'alice',
      signedInOn: const {'B': 'bob'},
    );
    await app.pump(tester, location: '/app/notes?device=A&devices=B');
    await TestApp.drive(
      tester,
      app.site.openLink(DocsPageRoute(slug: 'testing')),
    );
    await app.settle(tester);
    expect(app.location.path, '/docs/testing');

    await tester.tap(inRail('App'), buttons: kSecondaryButton);
    await app.settle(tester);
    await tester.tap(inMenu('Device B'));
    await app.settle(tester);
    expect(windowsOf(app).focused.id, 'B');
    expect(app.location.path, '/app/todos');
    expect(app.location.queryParameters['device'], 'B');
    expect(tester.takeException(), isNull);

    await app.close(tester);
  });

  testWidgets('on a phone a long-press on "App" opens the devices as a sheet '
      'route; a pick closes it and does what it says', (tester) async {
    final app = TestApp(bundle: bundle, signedIn: 'alice');
    await app.pump(tester, location: '/docs/testing', screen: TestScreen.phone);
    final item = find.descendant(
      of: find.byType(AppBottomBar),
      matching: find.byIcon(LucideIcons.listChecks),
    );
    expect(item, findsOneWidget);

    await tester.longPress(item);
    await app.settle(tester);
    expect(menu, findsNothing);
    expect(app.location.path, '/app/devices');
    expect(find.byType(DevicesSheetView), findsOneWidget);
    expect(find.text('Open device B'), findsOneWidget);

    await tester.tap(find.text('Open device B'));
    await app.settle(tester);
    expect(find.byType(DevicesSheetView), findsNothing);
    expect(idsOf(app), ['A', 'B']);
    expect(windowsOf(app).focused.id, 'B');
    expect(tester.takeException(), isNull);

    await app.close(tester);
  });
}
