import 'package:docs_example/design/design.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import 'harness.dart';

const _frame = ValueKey<String>('app-window-frame');

Finder _in(String id, Finder finder) => find.descendant(
  of: find.byKey(ValueKey<String>('app-window-row:$id')),
  matching: finder,
);

Rect _frameOf(WidgetTester tester, String id) =>
    tester.getRect(_in(id, find.byKey(_frame)));

double _depthOf(WidgetTester tester, String id) {
  final box = tester.widget<DecoratedBox>(
    find
        .descendant(
          of: _in(id, find.byKey(_frame)),
          matching: find.byType(DecoratedBox),
        )
        .first,
  );
  final decoration = box.decoration as BoxDecoration;
  return decoration.boxShadow!.single.offset.dx;
}

/// A device's window: its stamp, "New device", close, and a field whose
/// text says whether its state was kept.
Widget _window(String id, {VoidCallback? onNew, bool maximized = false}) =>
    AppWindow(
      title: 'Todo sync',
      leading: [AppStamp('Device $id', icon: LucideIcons.smartphone)],
      onNew: onNew,
      newTooltip: 'New device',
      maximized: maximized,
      onMaximizedChanged: (_) {},
      onClose: () {},
      closeTooltip: 'Close Device $id',
      body: Padding(
        padding: const EdgeInsets.all(AppTokens.spaceMd),
        child: TextField(key: ValueKey<String>('field $id')),
      ),
    );

/// A row of [ids], [focused] the reader's; what it reports goes to
/// [focusedLog] and [newLog].
class _Row extends StatelessWidget {
  const new({
    required this.ids,
    required this.focused,
    this.recent = const [],
    this.maximized,
    this.focusedLog,
    this.newLog,
  });

  final List<String> ids;
  final String focused;
  final List<String> recent;
  final String? maximized;
  final List<String>? focusedLog;
  final List<String>? newLog;

  @override
  Widget build(BuildContext context) => AppWindowRow(
    focusedId: focused,
    recentIds: recent,
    maximizedId: maximized,
    onFocus: focusedLog?.add,
    onNew: newLog == null ? null : () => newLog!.add('new'),
    newTooltip: 'New device — Device D',
    items: [
      for (final id in ids)
        AppWindowRowItem(
          id: id,
          label: 'Device $id',
          child: _window(id, maximized: maximized == id),
        ),
    ],
  );
}

void main() {
  group('how many show', () {
    test('three from the expanded breakpoint, two from the compact one, one '
        'below', () {
      expect(AppWindowRow.capacityFor(1440), 3);
      expect(AppWindowRow.capacityFor(AppTokens.expandedBreakpoint), 3);
      expect(AppWindowRow.capacityFor(AppTokens.expandedBreakpoint - 1), 2);
      expect(AppWindowRow.capacityFor(AppTokens.compactBreakpoint), 2);
      expect(AppWindowRow.capacityFor(AppTokens.compactBreakpoint - 1), 1);
      expect(AppWindowRow.capacityFor(320), 1);
    });

    test('the focused window, then the most recently focused, in the order '
        'of the row; a maximized window alone', () {
      const ids = ['A', 'B', 'C'];
      expect(
        AppWindowRow.shownIds(
          ids: ids,
          focusedId: 'C',
          recentIds: const ['C', 'A', 'B'],
          capacity: 2,
        ),
        ['A', 'C'],
      );
      expect(
        AppWindowRow.shownIds(
          ids: ids,
          focusedId: 'B',
          recentIds: const [],
          capacity: 1,
        ),
        ['B'],
      );
      expect(
        AppWindowRow.shownIds(
          ids: ids,
          focusedId: 'A',
          recentIds: const ['A'],
          capacity: 3,
        ),
        ids,
      );
      expect(
        AppWindowRow.shownIds(
          ids: ids,
          focusedId: 'A',
          recentIds: const ['A'],
          capacity: 3,
          maximizedId: 'B',
        ),
        ['B'],
      );
    });
  });

  testWidgets('on a desktop three windows share the width: equal, 12 px from '
      'one outline to the next, the focused one lifted', (tester) async {
    await pumpDesign(
      tester,
      const _Row(ids: ['A', 'B', 'C'], focused: 'B'),
      size: desktop,
    );
    final a = _frameOf(tester, 'A');
    final b = _frameOf(tester, 'B');
    final c = _frameOf(tester, 'C');
    expect(a.width, moreOrLessEquals(b.width));
    expect(b.width, moreOrLessEquals(c.width));
    expect(b.left - a.right, moreOrLessEquals(AppTokens.mastheadGap));
    expect(c.left - b.right, moreOrLessEquals(AppTokens.mastheadGap));
    expect(a.left, moreOrLessEquals(AppTokens.spaceLg));
    // Each window at a third of the desktop is a phone's: its size class
    // is its own width's.
    expect(a.width, lessThan(AppTokens.compactBreakpoint));
    expect(_depthOf(tester, 'B'), AppTokens.shadowLg);
    expect(_depthOf(tester, 'A'), AppTokens.shadowSm);
    expect(find.byType(AppWindowSwitcher), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('one window alone is laid out as an AppWindow on the page', (
    tester,
  ) async {
    await pumpDesign(tester, _window('A'), size: desktop);
    final alone = tester.getRect(find.byKey(_frame));
    await pumpDesign(
      tester,
      const _Row(ids: ['A'], focused: 'A'),
      size: desktop,
    );
    expect(_frameOf(tester, 'A'), alone);
    expect(_depthOf(tester, 'A'), AppTokens.shadowLg);
  });

  testWidgets('on a tablet two of three show and the switcher lists every '
      'one; the one out of sight keeps what was typed in it', (tester) async {
    final focused = <String>[];
    final added = <String>[];
    await pumpDesign(
      tester,
      _Row(
        ids: const ['A', 'B', 'C'],
        focused: 'A',
        recent: const ['A', 'C', 'B'],
        focusedLog: focused,
        newLog: added,
      ),
      size: tablet,
    );
    expect(_in('A', find.byKey(_frame)), findsOneWidget);
    expect(_in('C', find.byKey(_frame)), findsOneWidget);
    // B is mounted, out of sight: not found on stage, found off it.
    expect(_in('B', find.byKey(_frame)), findsNothing);
    expect(
      find.descendant(
        of: find.byKey(const ValueKey<String>('app-window-row:B')),
        matching: find.byKey(_frame, skipOffstage: false),
        skipOffstage: false,
      ),
      findsOneWidget,
    );
    final switcher = find.byType(AppWindowSwitcher);
    expect(switcher, findsOneWidget);
    for (final id in ['A', 'B', 'C']) {
      expect(
        find.descendant(of: switcher, matching: find.text('Device $id')),
        findsOneWidget,
      );
    }
    expect(find.bySemanticsLabel('Device B, out of sight'), findsOneWidget);
    expect(
      find.bySemanticsLabel('Device A, the one you are in'),
      findsOneWidget,
    );
    expect(find.bySemanticsLabel('Device C, on screen'), findsOneWidget);

    await tester.enterText(_in('C', find.byType(TextField)), 'typed on C');
    await tester.tap(
      find.descendant(of: switcher, matching: find.text('Device B')),
    );
    expect(focused.last, 'B');

    // The reader went to B: C goes out of sight, and comes back as it was.
    await pumpDesign(
      tester,
      _Row(
        ids: const ['A', 'B', 'C'],
        focused: 'B',
        recent: const ['B', 'A', 'C'],
        focusedLog: focused,
        newLog: added,
      ),
      size: tablet,
    );
    expect(_in('C', find.byType(TextField)), findsNothing);
    await pumpDesign(
      tester,
      _Row(
        ids: const ['A', 'B', 'C'],
        focused: 'C',
        recent: const ['C', 'B', 'A'],
        focusedLog: focused,
        newLog: added,
      ),
      size: tablet,
    );
    expect(find.text('typed on C'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('on a phone one window shows, under the switcher and its New '
      'device', (tester) async {
    final added = <String>[];
    await pumpDesign(
      tester,
      _Row(ids: const ['A', 'B'], focused: 'B', newLog: added),
      size: phone,
    );
    expect(find.byKey(_frame), findsOneWidget);
    expect(_in('B', find.byKey(_frame)), findsOneWidget);
    await tester.tap(find.widgetWithText(OutlinedButton, 'New device'));
    expect(added, ['new']);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a pointer down in a window or the keyboard going into it '
      'reports it — before the tap does anything', (tester) async {
    final focused = <String>[];
    await pumpDesign(
      tester,
      _Row(ids: const ['A', 'B'], focused: 'A', focusedLog: focused),
      size: desktop,
    );
    final gesture = await tester.startGesture(
      tester.getCenter(_in('B', find.byType(TextField))),
    );
    expect(focused, ['B']);
    await gesture.up();
    await tester.pump();

    focused.clear();
    await pumpDesign(
      tester,
      _Row(ids: const ['A', 'B'], focused: 'B', focusedLog: focused),
      size: desktop,
    );
    // Tab from B's field into A's window.
    await tester.tap(_in('B', find.byType(TextField)));
    await tester.pump();
    for (var i = 0; i < 12 && focused.isEmpty; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
    }
    expect(focused, ['A']);
  });

  testWidgets('a maximized window fills the row alone', (tester) async {
    await pumpDesign(
      tester,
      const _Row(ids: ['A', 'B', 'C'], focused: 'B', maximized: 'B'),
      size: desktop,
    );
    expect(find.byKey(_frame), findsOneWidget);
    expect(_frameOf(tester, 'B').width, desktop.width);
    expect(find.byType(AppWindowSwitcher), findsNothing);
  });

  testWidgets('a window button opens a new window; without a callback it is '
      'not drawn', (tester) async {
    var opened = 0;
    await pumpDesign(
      tester,
      _window('A', onNew: () => opened++),
      size: desktop,
    );
    await tester.tap(find.byTooltip('New device'));
    expect(opened, 1);

    await pumpDesign(tester, _window('A'), size: desktop);
    expect(find.byTooltip('New device'), findsNothing);
    expect(find.byTooltip('Close Device A'), findsOneWidget);
  });

  testWidgets('the switcher: the one you are in on the sticker, a device a '
      'button to a screen reader, New device only when it can', (tester) async {
    final picked = <String>[];
    await pumpDesign(
      tester,
      AppWindowSwitcher(
        items: const [
          AppWindowSwitcherItem(id: 'A', label: 'Device A'),
          AppWindowSwitcherItem(id: 'B', label: 'Device B'),
        ],
        selectedId: 'A',
        onSelected: picked.add,
      ),
    );
    expect(find.text('New device'), findsNothing);
    expect(
      tester.getSemantics(find.bySemanticsLabel('Device B, out of sight')),
      isSemantics(
        label: 'Device B, out of sight',
        isButton: true,
        isSelected: false,
        hasTapAction: true,
        // Its ink well's focus too (QA round 6's tree check): a Tab stop of
        // Flutter's is an element the browser's focus can be on.
        isFocusable: true,
        hasFocusAction: true,
      ),
    );
    expect(
      tester.getSemantics(
        find.bySemanticsLabel('Device A, the one you are in'),
      ),
      isSemantics(
        label: 'Device A, the one you are in',
        isButton: true,
        isSelected: true,
        hasTapAction: true,
        isFocusable: true,
        hasFocusAction: true,
      ),
    );
    await tester.tap(find.text('Device B'));
    expect(picked, ['B']);
  });
}
