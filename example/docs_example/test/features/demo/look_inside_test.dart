import 'package:docs_example/design/design.dart';
import 'package:docs_example/features/demo/model/demo_section.dart';
import 'package:docs_example/features/demo/views/look_inside_sheet_view.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../helpers/demo_window.dart';
import '../../helpers/docs_bundle.dart';
import '../../helpers/test_app.dart';

/// The phone's bottom bar keeps to five entries (DESIGN.md): the "Look
/// inside" group — the lab, the sync log, and the sections that join them —
/// is one entry, which opens `/app/inside`, a sheet of its sections. The
/// sidebar of a tablet or a desktop lists them as before.
void main() {
  late DocsTestBundle bundle;
  setUpAll(() => bundle = DocsTestBundle.load());

  AppWindowBottomBar bar(WidgetTester tester) =>
      tester.widget<AppWindowBottomBar>(find.byType(AppWindowBottomBar));

  Finder row(String label) =>
      find.byKey(ValueKey<String>('app-menu-row:$label'));

  testWidgets('on a phone: Todos, Notes, Search and "Look inside", which '
      'opens its sheet — Lab and Sync log, the one on screen marked; a pick '
      'opens its tab, and the entry is selected there', (tester) async {
    final app = TestApp(bundle: bundle, signedIn: 'alice');
    await app.pump(tester, location: '/app/todos', screen: TestScreen.phone);

    expect(
      [for (final item in bar(tester).items) item.label],
      ['Todos', 'Notes', 'Search', 'Look inside'],
    );
    expect(bar(tester).selectedId, 'todos');

    await tester.tap(DemoWindowFinder.section('Look inside'));
    await app.settle(tester);
    expect(app.location.path, '/app/inside');
    expect(
      app.coordinator.module.demoPath.stack.last,
      isA<LookInsideSheetRoute>(),
    );
    expect(row('Lab'), findsOneWidget);
    expect(row('Sync log'), findsOneWidget);
    expect(tester.widget<AppListRow>(row('Lab')).selected, isFalse);

    await tester.tap(row('Sync log'));
    await app.settle(tester);
    // The sheet slides away.
    await tester.pump(const Duration(seconds: 1));
    expect(app.location.path, '/app/sync-log');
    expect(find.byType(LookInsideSheetView), findsNothing);
    expect(bar(tester).selectedId, 'group-inside');
    expect(
      tester.getSemantics(DemoWindowFinder.section('Look inside')),
      isSemantics(isSelected: true, isButton: true),
    );

    // Opened again from there, it marks the sync log.
    await tester.tap(DemoWindowFinder.section('Look inside'));
    await app.settle(tester);
    expect(tester.widget<AppListRow>(row('Sync log')).selected, isTrue);
    await tester.tap(row('Lab'));
    await app.settle(tester);
    expect(app.location.path, '/app/lab');
    expect(tester.takeException(), isNull);

    await app.close(tester);
  });

  testWidgets('every section of the group says in a line what it shows — '
      'Tables too (QA round 3\'s N26: it had no line)', (tester) async {
    final app = TestApp(bundle: bundle, signedIn: 'alice');
    await app.pump(tester, location: '/app/inside', screen: TestScreen.phone);

    for (final section in DemoSectionGroup.inside.sections) {
      final shown = tester.widget<AppListRow>(row(section.label));
      expect(shown.subtitle, isA<Text>(), reason: section.label);
      expect((shown.subtitle! as Text).data, isNotEmpty, reason: section.label);
    }
    expect(row('Tables'), findsOneWidget);

    await app.close(tester);
  });

  testWidgets('opened by its URL, the sheet lies over the first tab', (
    tester,
  ) async {
    final app = TestApp(bundle: bundle, signedIn: 'alice');
    await app.pump(tester, location: '/app/inside', screen: TestScreen.phone);
    expect(app.location.path, '/app/inside');
    expect(find.byType(LookInsideSheetView), findsOneWidget);
    expect(app.coordinator.module.demoTabs.activeIndex, 0);

    await app.close(tester);
  });

  testWidgets('on a desktop the sidebar lists Lab and Sync log themselves, '
      'under "Look inside"', (tester) async {
    final app = TestApp(bundle: bundle, signedIn: 'alice');
    await app.pump(tester, location: '/app/todos');

    expect(find.byType(AppWindowBottomBar), findsNothing);
    final sidebar = tester.widget<AppSidebar>(find.byType(AppSidebar));
    expect(
      [
        for (final section in sidebar.sections)
          '${section.title}: '
              '${[for (final item in section.items) item.label].join(', ')}',
      ],
      ['Demo: Todos, Notes, Search', 'Look inside: Lab, Sync log, Tables'],
    );
    await tester.tap(DemoWindowFinder.section('Sync log'));
    await app.settle(tester);
    expect(app.location.path, '/app/sync-log');

    await app.close(tester);
  });
}
