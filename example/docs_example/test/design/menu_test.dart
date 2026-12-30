import 'package:docs_example/design/design.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import 'harness.dart';

/// A trigger with a menu: three items, a heading, a rule; what is picked
/// goes to [picked], a sheet asked for to [sheets].
Widget _menu({required List<String> picked, required List<String> sheets}) =>
    Center(
      child: AppMenu(
        semanticLabel: 'Devices',
        onSheet: () => sheets.add('sheet'),
        entries: () => [
          const AppMenuHeading('Devices on this page'),
          AppMenuItem(
            label: 'Device A',
            icon: LucideIcons.smartphone,
            selected: true,
            onSelected: () => picked.add('A'),
          ),
          AppMenuItem(
            label: 'Open device B',
            icon: LucideIcons.plus,
            onSelected: () => picked.add('B'),
          ),
          const AppMenuDivider(),
          AppMenuItem(
            label: 'Close device A',
            icon: LucideIcons.x,
            destructive: true,
            onSelected: () => picked.add('close'),
          ),
          const AppMenuItem(label: 'Nothing to do'),
        ],
        child: OutlinedButton(onPressed: () {}, child: const Text('Trigger')),
      ),
    );

Finder get _surface => find.byKey(AppMenu.surfaceKey);

void main() {
  testWidgets('a right-click opens the menu next to its child, its entries '
      'as rows; a pick closes it and does what it says', (tester) async {
    final picked = <String>[];
    final sheets = <String>[];
    await pumpDesign(
      tester,
      _menu(picked: picked, sheets: sheets),
      size: desktop,
    );
    expect(_surface, findsNothing);

    await tester.tap(find.text('Trigger'), buttons: kSecondaryButton);
    await tester.pumpAndSettle();
    expect(_surface, findsOneWidget);
    for (final text in [
      'DEVICES ON THIS PAGE',
      'Device A',
      'Open device B',
      'Close device A',
      'Nothing to do',
    ]) {
      expect(
        find.descendant(of: _surface, matching: find.text(text)),
        findsOneWidget,
      );
    }
    // Next to the trigger, under it.
    expect(
      tester.getTopLeft(_surface).dy,
      greaterThanOrEqualTo(tester.getBottomLeft(find.text('Trigger')).dy),
    );
    expect(sheets, isEmpty);

    await tester.tap(find.text('Open device B'));
    await tester.pumpAndSettle();
    expect(picked, ['B']);
    expect(_surface, findsNothing);
    expect(tester.takeException(), isNull);
  });

  // QA round 6's tree check (N42's other half): the trigger's gesture
  // detector made a nameless button around the menu's child — its
  // secondary tap a tap action that did nothing.
  testWidgets('a child with a menu stays one node: its name, its tap and the '
      'menu\'s long-press — no nameless button around it', (tester) async {
    final semantics = tester.ensureSemantics();
    var tapped = 0;
    await pumpDesign(
      tester,
      Center(
        child: AppMenu(
          semanticLabel: 'Devices',
          entries: () => [AppMenuItem(label: 'Device A', onSelected: () {})],
          child: AppCard(
            onTap: () => tapped++,
            semanticLabel: 'The card',
            child: const Text('Its words'),
          ),
        ),
      ),
      size: desktop,
    );
    final card = find.semantics.byPredicate(
      (node) => node.label.startsWith('The card'),
    );
    expect(card, findsOne);
    expect(
      card.evaluate().single,
      isSemantics(isButton: true, hasTapAction: true, hasLongPressAction: true),
    );
    expect(
      find.semantics.byPredicate((node) {
        final data = node.getSemanticsData();
        return data.hasAction(SemanticsAction.tap) && data.label.isEmpty;
      }),
      findsNothing,
    );

    tester.semantics.tap(card);
    expect(tapped, 1, reason: 'the card\'s own tap');
    tester.semantics.longPress(card);
    await tester.pumpAndSettle();
    expect(_surface, findsOneWidget);
    semantics.dispose();
  });

  testWidgets('the keyboard: the menu key opens it on its first item, ↓ '
      'moves, Enter picks; Esc closes it; the focus goes back to the '
      'trigger', (tester) async {
    final picked = <String>[];
    await pumpDesign(
      tester,
      _menu(picked: picked, sheets: []),
      size: desktop,
    );
    final trigger = find.widgetWithText(OutlinedButton, 'Trigger');
    Focus.of(tester.element(find.text('Trigger'))).requestFocus();
    await tester.pump();

    await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.f10);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    await tester.pumpAndSettle();
    expect(_surface, findsOneWidget);

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(_surface, findsNothing);
    expect(
      Focus.of(tester.element(find.text('Trigger'))).hasPrimaryFocus,
      isTrue,
    );

    await tester.sendKeyEvent(LogicalKeyboardKey.contextMenu);
    await tester.pumpAndSettle();
    expect(_surface, findsOneWidget);
    // The first item has the focus: ↓ goes to the second, Enter picks it.
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(picked, ['B']);
    expect(_surface, findsNothing);
    expect(
      Focus.of(tester.element(find.text('Trigger'))).hasPrimaryFocus,
      isTrue,
    );
    expect(trigger, findsOneWidget);
  });

  testWidgets('a long-press opens it on a touch screen', (tester) async {
    await pumpDesign(
      tester,
      _menu(picked: [], sheets: []),
      size: tablet,
    );
    await tester.longPress(find.text('Trigger'));
    await tester.pumpAndSettle();
    expect(_surface, findsOneWidget);
    // A tap outside closes it.
    await tester.tapAt(const Offset(10, 10));
    await tester.pumpAndSettle();
    expect(_surface, findsNothing);
  });

  testWidgets('the adaptive rule: on a phone the same triggers ask for its '
      'sheet — no menu opens', (tester) async {
    final sheets = <String>[];
    await pumpDesign(
      tester,
      _menu(picked: [], sheets: sheets),
      size: phone,
    );
    await tester.longPress(find.text('Trigger'));
    await tester.pumpAndSettle();
    expect(sheets, ['sheet']);
    expect(_surface, findsNothing);

    await tester.tap(find.text('Trigger'), buttons: kSecondaryButton);
    await tester.pumpAndSettle();
    expect(sheets, ['sheet', 'sheet']);
    expect(_surface, findsNothing);

    // Without a sheet, the menu opens on a phone too.
    await pumpDesign(
      tester,
      Center(
        child: AppMenu(
          entries: () => [AppMenuItem(label: 'Only', onSelected: () {})],
          child: const Text('Trigger'),
        ),
      ),
      size: phone,
    );
    await tester.longPress(find.text('Trigger'));
    await tester.pumpAndSettle();
    expect(_surface, findsOneWidget);
  });

  for (final brightness in Brightness.values) {
    testWidgets('in ${brightness.name}: a sheet with the ink outline and the '
        'deep hard shadow; a screen reader hears a menu of menu items', (
      tester,
    ) async {
      final semantics = tester.ensureSemantics();
      await pumpDesign(
        tester,
        _menu(picked: [], sheets: []),
        size: desktop,
        brightness: brightness,
      );
      await tester.tap(find.text('Trigger'), buttons: kSecondaryButton);
      await tester.pumpAndSettle();
      final colors = brightness == Brightness.dark
          ? AppColors.dark
          : AppColors.light;
      final box = tester.widget<DecoratedBox>(
        find
            .descendant(of: _surface, matching: find.byType(DecoratedBox))
            .first,
      );
      final decoration = box.decoration as BoxDecoration;
      expect(decoration.color, colors.sheet);
      expect(decoration.border!.top.color, colors.ink);
      expect(decoration.boxShadow!.single.offset.dx, AppTokens.shadowLg);
      expect(
        tester.getSemantics(find.text('Open device B')),
        isSemantics(label: 'Open device B', hasTapAction: true),
      );
      expect(tester.takeException(), isNull);
      semantics.dispose();
    });
  }

  testWidgets('its sheet: the entries as rows; a pick closes the sheet, then '
      'does what it says', (tester) async {
    final done = <String>[];
    await pumpDesign(
      tester,
      AppMenuSheetList(
        onPicked: () async => done.add('closed'),
        entries: [
          const AppMenuHeading('Devices on this page'),
          AppMenuItem(
            label: 'Device A',
            icon: LucideIcons.smartphone,
            selected: true,
            onSelected: () => done.add('A'),
          ),
          const AppMenuDivider(),
          AppMenuItem(
            label: 'Close device A',
            destructive: true,
            onSelected: () => done.add('close A'),
          ),
        ],
      ),
      size: phone,
    );
    expect(find.text('DEVICES ON THIS PAGE'), findsOneWidget);
    await tester.tap(find.text('Close device A'));
    await tester.pumpAndSettle();
    expect(done, ['closed', 'close A']);
  });

  testWidgets('a trigger that opens it on a tap — the "+" of a tab strip, a '
      'pill: a tap opens it under the trigger, a second tap closes it; '
      'Enter opens it on its first item', (tester) async {
    final picked = <String>[];
    await pumpDesign(
      tester,
      Center(
        child: AppMenu(
          entries: () => [
            AppMenuItem(
              label: 'New todo',
              onSelected: () => picked.add('todo'),
            ),
            AppMenuItem(
              label: 'New note',
              onSelected: () => picked.add('note'),
            ),
          ],
          builder: (context, toggle) => IconButton(
            tooltip: 'New…',
            onPressed: toggle,
            icon: const Icon(LucideIcons.plus),
          ),
        ),
      ),
      size: desktop,
    );
    await tester.tap(find.byTooltip('New…'));
    await tester.pumpAndSettle();
    expect(_surface, findsOneWidget);
    expect(
      tester.getTopLeft(_surface).dy,
      greaterThanOrEqualTo(tester.getBottomLeft(find.byTooltip('New…')).dy),
    );
    await tester.tap(find.byTooltip('New…'));
    await tester.pumpAndSettle();
    expect(_surface, findsNothing);

    Focus.of(tester.element(find.byIcon(LucideIcons.plus))).requestFocus();
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(_surface, findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(picked, ['todo']);
    expect(_surface, findsNothing);

    // A right-click opens it too, on its first item, the focus nowhere
    // before; closed, it gives the focus to the trigger, as after a tap —
    // not back to nowhere.
    FocusManager.instance.primaryFocus?.unfocus();
    await tester.pump();
    await tester.tap(find.byTooltip('New…'), buttons: kSecondaryButton);
    await tester.pumpAndSettle();
    expect(_surface, findsOneWidget);
    expect(
      Focus.of(tester.element(find.text('New todo'))).hasPrimaryFocus,
      isTrue,
      reason: 'the first item',
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(_surface, findsNothing);
    expect(
      Focus.of(tester.element(find.byIcon(LucideIcons.plus))).hasPrimaryFocus,
      isTrue,
      reason: 'the focus on ${FocusManager.instance.primaryFocus}',
    );
  });
}
