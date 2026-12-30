import 'package:docs_example/design/design.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import 'harness.dart';

const _destinations = [
  AppDestination(
    label: 'Todos',
    icon: Icon(LucideIcons.listTodo),
    selectedIcon: Icon(LucideIcons.listChecks),
  ),
  AppDestination(
    label: 'Notes',
    icon: Icon(LucideIcons.stickyNote),
    selectedIcon: Icon(LucideIcons.notebookPen),
  ),
  AppDestination(
    label: 'Search',
    icon: Icon(LucideIcons.search),
    selectedIcon: Icon(LucideIcons.search),
  ),
  AppDestination(
    label: 'Sync lab',
    icon: Icon(LucideIcons.flaskConical),
    selectedIcon: Icon(LucideIcons.flaskConical),
  ),
];

const _body = Key('body');

/// A frame as a layout route builds one from the pieces: the masthead, and
/// the bottom bar on a phone or the rail on anything wider.
Widget _frame({
  required bool phone,
  int selected = 0,
  ValueChanged<int>? onSelected,
}) => Scaffold(
  appBar: const AppMasthead(
    title: AppLogo(),
    actions: [AppStatusPill(connection: AppConnection.online)],
  ),
  body: phone
      ? const SizedBox.expand(key: _body)
      : Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            AppNavRail(
              destinations: _destinations,
              selectedIndex: selected,
              onDestinationSelected: onSelected ?? (_) {},
            ),
            const Expanded(child: SizedBox.expand(key: _body)),
          ],
        ),
  bottomNavigationBar: phone
      ? AppBottomBar(
          destinations: _destinations,
          selectedIndex: selected,
          onDestinationSelected: onSelected ?? (_) {},
        )
      : null,
);

/// The navigation pieces the layout routes build a frame from — the frame
/// itself is the router's (see `SiteShellView`).
void main() {
  for (final brightness in Brightness.values) {
    group('in ${brightness.name}', () {
      testWidgets('a phone frame: the masthead, the full width, a bottom bar', (
        tester,
      ) async {
        await pumpDesign(
          tester,
          _frame(phone: true),
          size: phone,
          brightness: brightness,
          scaffold: false,
        );
        expect(find.byType(AppBar), findsOneWidget);
        expect(
          tester.getSize(find.byType(AppBar)).height,
          AppTokens.appBarHeight,
        );
        expect(find.byType(NavigationBar), findsOneWidget);
        expect(find.byType(NavigationRail), findsNothing);
        expect(tester.getSize(find.byKey(_body)).width, phone.width);
        expect(tester.takeException(), isNull);
      });

      testWidgets('a wider frame: the rail and its ink rule, then the body', (
        tester,
      ) async {
        await pumpDesign(
          tester,
          _frame(phone: false),
          size: tablet,
          brightness: brightness,
          scaffold: false,
        );
        expect(find.byType(NavigationRail), findsOneWidget);
        expect(find.byType(NavigationBar), findsNothing);
        final rail = tester.getSize(find.byType(NavigationRail)).width;
        expect(
          tester.getSize(find.byKey(_body)).width,
          tablet.width - rail - AppTokens.borderWidth,
        );
        expect(tester.takeException(), isNull);
      });
    });
  }

  testWidgets('tapping a destination reports its index, on the bar and on '
      'the rail', (tester) async {
    final tapped = <int>[];
    await pumpDesign(
      tester,
      _frame(phone: true, onSelected: tapped.add),
      size: phone,
      scaffold: false,
    );
    await tester.tap(find.text('Search'));
    await pumpDesign(
      tester,
      _frame(phone: false, onSelected: tapped.add),
      size: desktop,
      scaffold: false,
    );
    await tester.tap(find.text('Sync lab'));
    expect(tapped, [2, 3]);
  });

  // QA round 6, N42: inside the rail's "App" a nameless 22×22 button — the
  // icon's gesture detector, whose secondary tap made a tap action that did
  // nothing, a node of its own beside the destination's tap.
  testWidgets('a destination with a menu is one node, on the rail and on the '
      'bar: its name, its tap and the menu\'s long-press — no nameless '
      'button inside it', (tester) async {
    final semantics = tester.ensureSemantics();
    final sheets = <String>[];
    final destinations = [
      ..._destinations.take(2),
      AppDestination(
        label: 'App',
        icon: const Icon(LucideIcons.appWindow),
        selectedIcon: const Icon(LucideIcons.appWindow),
        menu: AppDestinationMenu(
          label: 'Devices',
          entries: () => [AppMenuItem(label: 'Device A', onSelected: () {})],
          onSheet: () => sheets.add('sheet'),
        ),
      ),
    ];
    for (final (size, onPhone) in [(desktop, false), (phone, true)]) {
      await pumpDesign(
        tester,
        Scaffold(
          body: onPhone
              ? const SizedBox.expand()
              : Row(
                  children: [
                    AppNavRail(
                      destinations: destinations,
                      selectedIndex: 0,
                      onDestinationSelected: (_) {},
                    ),
                  ],
                ),
          bottomNavigationBar: onPhone
              ? AppBottomBar(
                  destinations: destinations,
                  selectedIndex: 0,
                  onDestinationSelected: (_) {},
                )
              : null,
        ),
        size: size,
        scaffold: false,
      );
      final app = find.semantics.byPredicate(
        (node) => node.label.startsWith('App'),
      );
      expect(app, findsOne, reason: onPhone ? 'the bar' : 'the rail');
      expect(
        app.evaluate().single,
        isSemantics(hasTapAction: true, hasLongPressAction: true),
      );
      final nameless = find.semantics.byPredicate((node) {
        final data = node.getSemanticsData();
        return data.hasAction(SemanticsAction.tap) &&
            data.label.isEmpty &&
            data.tooltip.isEmpty;
      });
      expect(nameless, findsNothing, reason: onPhone ? 'the bar' : 'the rail');

      // The long-press of a screen reader opens the menu — its sheet on a
      // phone.
      tester.semantics.longPress(app);
      await tester.pumpAndSettle();
      if (onPhone) {
        expect(sheets, ['sheet']);
      } else {
        expect(find.byKey(AppMenu.surfaceKey), findsOneWidget);
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
      }
    }
    semantics.dispose();
  });

  testWidgets('an index outside the destinations selects nothing', (
    tester,
  ) async {
    await pumpDesign(
      tester,
      _frame(phone: true, selected: -1),
      size: phone,
      scaffold: false,
    );
    expect(tester.takeException(), isNull);
    expect(find.byType(NavigationBar), findsOneWidget);

    await pumpDesign(
      tester,
      _frame(phone: false, selected: 9),
      size: desktop,
      scaffold: false,
    );
    expect(tester.takeException(), isNull);
    final rail = tester.widget<NavigationRail>(find.byType(NavigationRail));
    expect(rail.selectedIndex, isNull);
  });

  testWidgets('the rail scrolls instead of overflowing a short window', (
    tester,
  ) async {
    await pumpDesign(
      tester,
      _frame(phone: false),
      size: const Size(800, 320),
      scaffold: false,
    );
    expect(tester.takeException(), isNull);
  });
}
