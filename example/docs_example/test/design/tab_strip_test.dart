import 'package:docs_example/design/design.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import 'harness.dart';
import 'window_fixtures.dart';

const _fadeStart = ValueKey<String>('app-tab-strip-fade-start');
const _fadeEnd = ValueKey<String>('app-tab-strip-fade-end');

Finder _tab(String id) => find.byKey(ValueKey<String>('app-tab:$id'));

Finder _closeOf(String id) =>
    find.descendant(of: _tab(id), matching: find.byIcon(LucideIcons.x));

/// The strip across the top of the window, as the window puts it.
Widget _strip({
  List<AppTab>? tabs,
  String? active = 'todo:7',
  ValueChanged<String>? onSelect,
  ValueChanged<String>? onClose,
  String? shortcutHint,
  bool withAction = true,
}) => Column(
  crossAxisAlignment: CrossAxisAlignment.stretch,
  children: [
    AppTabStrip(
      tabs: tabs ?? demoTabs(),
      activeId: active,
      onSelect: onSelect ?? (_) {},
      onClose: onClose ?? (_) {},
      shortcutHint: shortcutHint,
      actions: [
        if (withAction)
          IconButton(
            tooltip: 'New todo',
            onPressed: () {},
            icon: const Icon(LucideIcons.plus),
          ),
      ],
    ),
  ],
);

ScrollPosition _position(WidgetTester tester) => tester
    .state<ScrollableState>(
      find.descendant(
        of: find.byType(AppTabStrip),
        matching: find.byType(Scrollable),
      ),
    )
    .position;

/// The focus node of the tab [id]: the one its [InkWell] holds.
FocusNode _node(WidgetTester tester, String id) => tester
    .widget<InkWell>(
      find.descendant(of: _tab(id), matching: find.byType(InkWell)).first,
    )
    .focusNode!;

/// Whether the tab [id] shows the focus ring.
bool _ringed(WidgetTester tester, String id) => tester
    .widgetList<Container>(
      find.descendant(of: _tab(id), matching: find.byType(Container)),
    )
    .any((container) {
      final decoration = container.foregroundDecoration;
      return decoration is BoxDecoration &&
          decoration.border is Border &&
          (decoration.border! as Border).top.color == AppColors.light.focus;
    });

double _closeOpacity(WidgetTester tester, String id) => tester
    .widget<Opacity>(
      find.descendant(of: _tab(id), matching: find.byType(Opacity)),
    )
    .opacity;

void main() {
  for (final brightness in Brightness.values) {
    for (final size in [narrowPhone, desktop]) {
      testWidgets('twelve tabs render in ${brightness.name} at '
          '${size.width.toInt()} wide: pinned ones as icons, items with '
          'their labels', (tester) async {
        await pumpDesign(tester, _strip(), size: size, brightness: brightness);
        await tester.pump();
        expect(tester.takeException(), isNull);
        expect(
          tester.getSize(find.byType(AppTabStrip)).height,
          AppTokens.tabStripHeight,
        );
        // A pinned section is its icon, the name in its tooltip.
        expect(find.text('Todos'), findsNothing);
        expect(find.byTooltip('Todos'), findsOneWidget);
        expect(tester.getSize(_tab('todos')).width, AppTokens.minTarget);
        expect(find.text('Todo 7, with a title too long for a tab'), findsOne);
        for (final tab in demoTabs()) {
          expect(
            tester.getSize(_tab(tab.id)).height,
            AppTokens.minTarget,
            reason: tab.id,
          );
          expect(
            tester.getSize(_tab(tab.id)).width,
            lessThanOrEqualTo(AppTokens.tabMaxWidth),
          );
        }
      });
    }
  }

  testWidgets('with text at 1.5× on a phone nothing overflows', (tester) async {
    await pumpDesign(tester, _strip(), size: narrowPhone, textScale: 1.5);
    await tester.pump();
    expect(tester.takeException(), isNull);
  });

  testWidgets('a tap selects a tab; its × closes it; a pinned tab has no ×', (
    tester,
  ) async {
    final selected = <String>[];
    final closed = <String>[];
    await pumpDesign(
      tester,
      _strip(active: 'todos', onSelect: selected.add, onClose: closed.add),
      size: desktop,
    );
    await tester.pump();
    await tester.tap(find.text('Todo 2, with a title too long for a tab'));
    await tester.tap(find.byTooltip('Notes'));
    await tester.tap(_closeOf('todo:3'));
    await tester.pump();
    expect(selected, ['todo:2', 'notes']);
    expect(closed, ['todo:3']);
    for (final item in demoItems) {
      expect(_closeOf(item.id), findsNothing, reason: item.id);
    }
  });

  testWidgets('a middle click closes a tab', (tester) async {
    final closed = <String>[];
    await pumpDesign(tester, _strip(onClose: closed.add), size: desktop);
    await tester.pump();
    await tester.tap(
      find.text('Todo 7, with a title too long for a tab'),
      buttons: kMiddleMouseButton,
      kind: PointerDeviceKind.mouse,
    );
    await tester.pump();
    expect(closed, ['todo:7']);
  });

  testWidgets('with a pointer the × shows on hover and on the active tab', (
    tester,
  ) async {
    await pumpDesign(tester, _strip(active: 'todo:7'), size: desktop);
    await tester.pump();
    expect(_closeOpacity(tester, 'todo:7'), 1);
    expect(_closeOpacity(tester, 'todo:2'), 0);

    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    addTearDown(mouse.removePointer);
    await mouse.moveTo(tester.getCenter(_tab('todo:2')));
    await tester.pump();
    expect(_closeOpacity(tester, 'todo:2'), 1);
    await mouse.moveTo(tester.getCenter(_tab('todo:3')));
    await tester.pump();
    expect(_closeOpacity(tester, 'todo:2'), 0);
  }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

  testWidgets('on a touch screen every closable tab shows its ×', (
    tester,
  ) async {
    await pumpDesign(tester, _strip(active: 'todo:7'), size: desktop);
    await tester.pump();
    for (var i = 1; i <= 7; i++) {
      expect(_closeOpacity(tester, 'todo:$i'), 1);
    }
  }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));

  testWidgets('a tab with unsaved changes carries the mark', (tester) async {
    await pumpDesign(tester, _strip(), size: desktop);
    await tester.pump();
    const dirty = ValueKey<String>('app-tab-dirty');
    expect(
      find.descendant(of: _tab('todo:1'), matching: find.byKey(dirty)),
      findsOneWidget,
    );
    expect(
      find.descendant(of: _tab('todo:2'), matching: find.byKey(dirty)),
      findsNothing,
    );
  });

  testWidgets('the shortcut hint is in the active tab\'s × tooltip', (
    tester,
  ) async {
    await pumpDesign(
      tester,
      _strip(active: 'todo:7', shortcutHint: '⌘W'),
      size: desktop,
    );
    await tester.pump();
    expect(find.byTooltip('Close tab (⌘W)'), findsOneWidget);
    expect(
      find.descendant(
        of: _tab('todo:7'),
        matching: find.byTooltip('Close tab (⌘W)'),
      ),
      findsOneWidget,
    );
    expect(find.byTooltip('Close tab'), findsNWidgets(6));
  });

  testWidgets('selecting a tab moves nothing: it keeps its size', (
    tester,
  ) async {
    await pumpDesign(tester, _strip(active: 'todo:7'), size: desktop);
    await tester.pump();
    final before = {
      for (final tab in demoTabs()) tab.id: tester.getSize(_tab(tab.id)),
    };
    await pumpDesign(tester, _strip(active: 'todo:2'), size: desktop);
    await tester.pumpAndSettle();
    for (final tab in demoTabs()) {
      expect(tester.getSize(_tab(tab.id)), before[tab.id], reason: tab.id);
    }
  });

  testWidgets('twelve tabs overflow a phone: the strip scrolls, fades on '
      'the side with more, and keeps the active tab in view', (tester) async {
    await pumpDesign(tester, _strip(active: 'todo:7'), size: phone);
    await tester.pump();
    final position = _position(tester);
    expect(position.maxScrollExtent, greaterThan(0));
    // The active tab is the last: the strip starts scrolled to its end.
    expect(position.pixels, position.maxScrollExtent);
    expect(find.byKey(_fadeStart), findsOneWidget);
    expect(find.byKey(_fadeEnd), findsNothing);
    final strip = tester.getRect(find.byType(Scrollable));
    final active = tester.getRect(_tab('todo:7'));
    expect(active.left, greaterThanOrEqualTo(strip.left));
    expect(active.right, lessThanOrEqualTo(strip.right));

    await pumpDesign(tester, _strip(active: 'todos'), size: phone);
    await tester.pumpAndSettle();
    expect(_position(tester).pixels, 0);
    expect(find.byKey(_fadeStart), findsNothing);
    expect(find.byKey(_fadeEnd), findsOneWidget);

    // A tab in the middle, off screen, scrolls in just enough to stand
    // clear of the fade.
    await pumpDesign(tester, _strip(active: 'todo:4'), size: phone);
    await tester.pumpAndSettle();
    final middle = tester.getRect(_tab('todo:4'));
    expect(middle.right, closeTo(strip.right - AppTokens.spaceXl, 1));
    expect(find.byKey(_fadeStart), findsOneWidget);
    expect(find.byKey(_fadeEnd), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a vertical mouse wheel scrolls the strip sideways', (
    tester,
  ) async {
    await pumpDesign(tester, _strip(active: 'todos'), size: phone);
    await tester.pump();
    expect(_position(tester).pixels, 0);
    final pointer = TestPointer(1, PointerDeviceKind.mouse);
    await tester.sendEventToBinding(
      pointer.hover(tester.getCenter(find.byType(Scrollable))),
    );
    await tester.sendEventToBinding(pointer.scroll(const Offset(0, 120)));
    await tester.pump();
    expect(_position(tester).pixels, 120);
  });

  testWidgets('the keyboard: one stop, arrows and Home/End move, Enter '
      'selects, Delete closes', (tester) async {
    final selected = <String>[];
    final closed = <String>[];
    await pumpDesign(
      tester,
      _strip(active: 'todo:7', onSelect: selected.add, onClose: closed.add),
      size: desktop,
    );
    await tester.pump();

    // Into the strip: the active tab takes the focus, with its ring.
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    expect(_node(tester, 'todo:7').hasPrimaryFocus, isTrue);
    expect(_ringed(tester, 'todo:7'), isTrue);

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    await tester.pump();
    expect(_node(tester, 'todo:6').hasPrimaryFocus, isTrue);
    expect(_ringed(tester, 'todo:6'), isTrue);
    expect(_ringed(tester, 'todo:7'), isFalse);

    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    expect(selected, ['todo:6']);

    await tester.sendKeyEvent(LogicalKeyboardKey.delete);
    await tester.pump();
    expect(closed, ['todo:6']);
    // The keyboard stays in the strip, on the neighbour.
    expect(_node(tester, 'todo:7').hasPrimaryFocus, isTrue);

    await tester.sendKeyEvent(LogicalKeyboardKey.home);
    await tester.pump();
    expect(_node(tester, 'todos').hasPrimaryFocus, isTrue);
    // A pinned tab does not close.
    await tester.sendKeyEvent(LogicalKeyboardKey.delete);
    await tester.pump();
    expect(closed, ['todo:6']);

    await tester.sendKeyEvent(LogicalKeyboardKey.end);
    await tester.pump();
    expect(_node(tester, 'todo:7').hasPrimaryFocus, isTrue);

    // Out of the strip in one step: the next stop is the "+".
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    for (final tab in demoTabs()) {
      expect(_node(tester, tab.id).hasFocus, isFalse, reason: tab.id);
    }
  });

  testWidgets('the keyboard reveals the tab it moves to', (tester) async {
    await pumpDesign(tester, _strip(active: 'todos'), size: phone);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.end);
    await tester.pumpAndSettle();
    final strip = tester.getRect(find.byType(Scrollable));
    expect(
      tester.getRect(_tab('todo:7')).right,
      lessThanOrEqualTo(strip.right),
    );
    expect(_position(tester).pixels, greaterThan(0));
  });

  testWidgets('a screen reader hears tabs, which is selected, what is '
      'unsaved, and a Close action on the closable ones', (tester) async {
    final closed = <String>[];
    await pumpDesign(
      tester,
      _strip(active: 'todo:7', onClose: closed.add),
      size: desktop,
    );
    await tester.pump();
    expect(
      tester.getSemantics(_tab('todo:7')),
      isSemantics(
        label: 'Todo 7, with a title too long for a tab',
        isSelected: true,
        hasSelectedState: true,
        hasTapAction: true,
        customActions: const [CustomSemanticsAction(label: 'Close tab')],
      ),
    );
    expect(
      tester.getSemantics(_tab('todo:1')),
      isSemantics(
        label: 'Todo 1, with a title too long for a tab\nunsaved changes',
        isSelected: false,
      ),
    );
    expect(
      tester.getSemantics(_tab('todos')),
      isSemantics(label: 'Todos', isSelected: false, hasTapAction: true),
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('no tabs, no active tab, no close: still a strip', (
    tester,
  ) async {
    await pumpDesign(
      tester,
      Column(
        children: [
          AppTabStrip(tabs: const [], activeId: null, onSelect: (_) {}),
          AppTabStrip(tabs: demoTabs(), activeId: 'gone', onSelect: (_) {}),
        ],
      ),
      size: desktop,
    );
    await tester.pump();
    expect(tester.takeException(), isNull);
    expect(find.byIcon(LucideIcons.x), findsNothing);
  });
}
