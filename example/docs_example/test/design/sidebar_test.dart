import 'package:docs_example/design/design.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import 'harness.dart';
import 'window_fixtures.dart';

Widget _sidebar({
  bool? collapsed,
  String? selected = 'todos',
  ValueChanged<String>? onSelected,
  ValueChanged<bool>? onCollapsedChanged,
  double height = 520,
}) => Align(
  alignment: Alignment.topLeft,
  child: SizedBox(
    height: height,
    child: AppSidebar(
      sections: demoSections,
      selectedId: selected,
      onSelected: onSelected ?? (_) {},
      collapsed: collapsed,
      onCollapsedChanged: onCollapsedChanged,
    ),
  ),
);

Widget _bottomBar({
  String? selected = 'todos',
  ValueChanged<String>? onSelected,
}) => Align(
  alignment: Alignment.bottomCenter,
  child: AppWindowBottomBar(
    items: demoItems,
    selectedId: selected,
    onSelected: onSelected ?? (_) {},
  ),
);

/// The chip that says [count] in the row of [item].
Finder _chip(String item, String count) => find.ancestor(
  of: find.descendant(
    of: find.widgetWithText(AppListRow, item),
    matching: find.text(count),
  ),
  matching: find.byType(AppStatusChip),
);

void main() {
  for (final brightness in Brightness.values) {
    testWidgets('open, in ${brightness.name}: the sections as list rows with '
        'their counts as chips, the selected one marked', (tester) async {
      final selected = <String>[];
      await pumpDesign(
        tester,
        _sidebar(collapsed: false, onSelected: selected.add),
        size: desktop,
        brightness: brightness,
      );
      expect(tester.takeException(), isNull);
      expect(
        tester.getSize(find.byType(AppSidebar)).width,
        AppTokens.windowSidebarWidth,
      );
      expect(find.text('DEMO'), findsOneWidget);
      expect(find.text('LOOK INSIDE'), findsOneWidget);
      for (final item in demoItems) {
        expect(find.text(item.label), findsOneWidget);
      }
      // Todos: 3 waiting to be sent, 1 conflict; the conflict first.
      final pending = tester.widget<AppStatusChip>(_chip('Todos', '3'));
      final conflicts = tester.widget<AppStatusChip>(_chip('Todos', '1'));
      expect(pending.kind, AppStatusKind.queued);
      expect(pending.tooltip, '3 waiting to be sent');
      expect(conflicts.kind, AppStatusKind.conflict);
      expect(conflicts.tooltip, '1 conflict');
      expect(
        tester.getTopLeft(_chip('Todos', '1')).dx,
        lessThan(tester.getTopLeft(_chip('Todos', '3')).dx),
      );
      expect(
        tester.widget<AppStatusChip>(_chip('Notes', '1')).kind,
        AppStatusKind.queued,
      );
      final rows = tester.widgetList<AppListRow>(find.byType(AppListRow));
      expect(
        [for (final row in rows) row.selected],
        [true, false, false, false, false],
      );
      expect(find.byIcon(LucideIcons.listChecks), findsOneWidget);

      await tester.tap(find.text('Sync log'));
      await tester.pump();
      expect(selected, ['log']);
    });

    testWidgets('as a rail, in ${brightness.name}: icons, the selected one '
        'on the sticker, the most urgent count, the rest in the tooltip', (
      tester,
    ) async {
      final selected = <String>[];
      await pumpDesign(
        tester,
        _sidebar(collapsed: true, onSelected: selected.add),
        size: desktop,
        brightness: brightness,
      );
      expect(tester.takeException(), isNull);
      expect(
        tester.getSize(find.byType(AppSidebar)).width,
        AppTokens.windowRailWidth,
      );
      expect(find.text('Todos'), findsNothing);
      expect(
        find.byTooltip('Todos · 1 conflict, 3 waiting to be sent'),
        findsOne,
      );
      expect(find.byTooltip('Notes · 1 waiting to be sent'), findsOne);
      expect(find.byTooltip('Search'), findsOne);
      // The conflict wins the corner of the todos; the notes show theirs.
      expect(find.text('1'), findsNWidgets(2));
      expect(find.text('3'), findsNothing);

      await tester.tap(find.byTooltip('Notes · 1 waiting to be sent'));
      await tester.pump();
      expect(selected, ['notes']);
    });
  }

  testWidgets('the foot asks for the other state', (tester) async {
    final asked = <bool>[];
    await pumpDesign(
      tester,
      _sidebar(collapsed: false, onCollapsedChanged: asked.add),
      size: desktop,
    );
    await tester.tap(find.byTooltip('Collapse the sidebar'));
    await pumpDesign(
      tester,
      _sidebar(collapsed: true, onCollapsedChanged: asked.add),
      size: desktop,
    );
    await tester.tap(find.byTooltip('Open the sidebar'));
    await tester.pump();
    expect(asked, [true, false]);

    await pumpDesign(tester, _sidebar(collapsed: false), size: desktop);
    expect(find.byTooltip('Collapse the sidebar'), findsNothing);
  });

  testWidgets('with collapsed null it follows the width: a rail below 1024, '
      'open from there — the window\'s width inside a window', (tester) async {
    await pumpDesign(tester, _sidebar(), size: tablet);
    expect(
      tester.getSize(find.byType(AppSidebar)).width,
      AppTokens.windowRailWidth,
    );
    await pumpDesign(tester, _sidebar(), size: desktop);
    expect(
      tester.getSize(find.byType(AppSidebar)).width,
      AppTokens.windowSidebarWidth,
    );

    // Inside a window 1100 wide on a 1440 page: the window decides.
    await pumpDesign(
      tester,
      Align(
        alignment: Alignment.topLeft,
        child: SizedBox(
          width: 900,
          height: 700,
          child: AppWindow(
            title: 'Todo sync',
            sidebar: AppSidebar(
              sections: demoSections,
              selectedId: 'todos',
              onSelected: (_) {},
            ),
            body: const SizedBox.expand(),
          ),
        ),
      ),
      size: desktop,
    );
    expect(
      tester.getSize(find.byType(AppSidebar)).width,
      AppTokens.windowRailWidth,
    );
  });

  testWidgets('a short sidebar scrolls instead of overflowing, open and as '
      'a rail, with text at 1.5×', (tester) async {
    await pumpDesign(
      tester,
      _sidebar(collapsed: false, height: 180, onCollapsedChanged: (_) {}),
      size: desktop,
      textScale: 1.5,
    );
    expect(tester.takeException(), isNull);
    await pumpDesign(
      tester,
      _sidebar(collapsed: true, height: 180, onCollapsedChanged: (_) {}),
      size: desktop,
      textScale: 1.5,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('a screen reader hears the counts once, as the row\'s value', (
    tester,
  ) async {
    await pumpDesign(tester, _sidebar(collapsed: false), size: desktop);
    expect(
      tester.getSemantics(find.byType(AppListRow).first),
      isSemantics(
        label: 'Todos',
        value: '1 conflict, 3 waiting to be sent',
        isButton: true,
        isSelected: true,
        hasTapAction: true,
      ),
    );
    await pumpDesign(tester, _sidebar(collapsed: true), size: desktop);
    expect(
      tester.getSemantics(find.byTooltip('Notes · 1 waiting to be sent')),
      isSemantics(
        label: 'Notes',
        value: '1 waiting to be sent',
        isButton: true,
        isSelected: false,
        hasTapAction: true,
      ),
    );
  });

  for (final brightness in Brightness.values) {
    testWidgets('the bottom bar, in ${brightness.name}: the same items, the '
        'selected one on the sticker, counts on the icons', (tester) async {
      final selected = <String>[];
      await pumpDesign(
        tester,
        _bottomBar(onSelected: selected.add),
        size: narrowPhone,
        brightness: brightness,
      );
      expect(tester.takeException(), isNull);
      for (final item in demoItems) {
        expect(find.text(item.label), findsOneWidget);
      }
      expect(
        tester.getSize(find.byType(AppWindowBottomBar)).height,
        greaterThanOrEqualTo(AppTokens.windowBottomBarHeight),
      );
      expect(find.text('1'), findsNWidgets(2));
      await tester.tap(find.text('Search'));
      await tester.pump();
      expect(selected, ['search']);
      expect(
        tester.getSemantics(find.text('Todos')),
        isSemantics(isSelected: true, isButton: true),
      );
    });
  }

  testWidgets('the bottom bar at 320 with text at 1.5×: nothing overflows, '
      'every item at least 44 wide', (tester) async {
    await pumpDesign(tester, _bottomBar(), size: narrowPhone, textScale: 1.5);
    expect(tester.takeException(), isNull);
    for (final item in demoItems) {
      final rect = tester.getRect(
        find.ancestor(
          of: find.text(item.label),
          matching: find.byType(InkWell),
        ),
      );
      expect(rect.width, greaterThanOrEqualTo(AppTokens.minTarget));
      expect(rect.height, greaterThanOrEqualTo(AppTokens.minTarget));
    }
  });

  testWidgets('a bar of the sections takes a group as one entry — a sixth '
      'section of the group keeps it at four — selected while one of its '
      'items is, with their counts', (tester) async {
    const sections = [
      AppSidebarSection(
        items: [
          AppSidebarItem(id: 'todos', label: 'Todos', icon: LucideIcons.list),
          AppSidebarItem(id: 'notes', label: 'Notes', icon: LucideIcons.file),
          AppSidebarItem(
            id: 'search',
            label: 'Search',
            icon: LucideIcons.search,
          ),
        ],
      ),
      AppSidebarSection(
        title: 'Look inside',
        barEntry: AppSidebarItem(
          id: 'inside',
          label: 'Look inside',
          icon: LucideIcons.telescope,
        ),
        items: [
          AppSidebarItem(
            id: 'lab',
            label: 'Lab',
            icon: LucideIcons.flaskConical,
          ),
          AppSidebarItem(
            id: 'log',
            label: 'Sync log',
            icon: LucideIcons.history,
            badges: [AppSidebarBadge(kind: AppStatusKind.retrying, count: 2)],
          ),
          AppSidebarItem(
            id: 'tables',
            label: 'Tables',
            icon: LucideIcons.table,
            badges: [AppSidebarBadge(kind: AppStatusKind.retrying, count: 1)],
          ),
        ],
      ),
    ];
    final picked = <String>[];
    await pumpDesign(
      tester,
      Align(
        alignment: Alignment.bottomCenter,
        child: AppWindowBottomBar.ofSections(
          sections: sections,
          selectedId: 'tables',
          onSelected: picked.add,
        ),
      ),
      size: narrowPhone,
    );
    expect(tester.takeException(), isNull);
    final bar = tester.widget<AppWindowBottomBar>(
      find.byType(AppWindowBottomBar),
    );
    expect(
      [for (final item in bar.items) item.label],
      ['Todos', 'Notes', 'Search', 'Look inside'],
    );
    expect(bar.selectedId, 'inside');
    expect(find.text('Lab'), findsNothing);
    // The group's counts, on its entry: 3 waiting to retry.
    expect(
      tester.getSemantics(find.text('Look inside')),
      isSemantics(
        isSelected: true,
        isButton: true,
        value: '3 waiting to retry',
      ),
    );
    await tester.tap(find.text('Look inside'));
    await tester.pump();
    expect(picked, ['inside']);
  });

  test('a badge says its count in words', () {
    expect(
      const AppSidebarBadge.pending(1204).description,
      '1,204 waiting to be sent',
    );
    expect(const AppSidebarBadge.conflicts(1).description, '1 conflict');
    expect(const AppSidebarBadge.conflicts(2).description, '2 conflicts');
    expect(
      const AppSidebarBadge(
        kind: AppStatusKind.error,
        count: 4,
        label: '4 changes stuck',
      ).description,
      '4 changes stuck',
    );
  });
}
