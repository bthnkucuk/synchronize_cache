import 'package:docs_example/config/router/module.dart';
import 'package:docs_example/design/design.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

/// The ids of the demo's sections, in the order the demo pins them in its
/// window's tab strip.
const demoTabIds = [
  DemoRouteId.todos,
  DemoRouteId.notes,
  DemoRouteId.search,
  DemoRouteId.lab,
  DemoRouteId.syncLog,
  DemoRouteId.tables,
];

/// The parts of the demo's window, as a test finds them.
abstract final class DemoWindowFinder {
  /// The window.
  static Finder get window => find.byType(AppWindow);

  /// The tab strip.
  static Finder get strip => find.byType(AppTabStrip);

  /// The tab whose strip id is [id]: its URL's path — `/app/notes`,
  /// `/app/todos/42`.
  static Finder tab(String id) => find.byKey(ValueKey<String>('app-tab:$id'));

  /// The × of the tab [id].
  static Finder closeOf(String id) => find.descendant(
    of: tab(id),
    matching: find.byTooltip(RegExp(r'^Close tab')),
  );

  /// The section [label] in the window's navigation: a row of the sidebar,
  /// or an item of the phone's bottom bar.
  static Finder section(String label) => find.descendant(
    of: find.byWidgetPredicate(
      (widget) => widget is AppSidebar || widget is AppWindowBottomBar,
    ),
    matching: find.text(label),
  );

  /// The ids of the tabs the strip shows, in order.
  static List<String> tabIds(WidgetTester tester) => [
    for (final tab in tester.widget<AppTabStrip>(strip).tabs) tab.id,
  ];

  /// The strip's tab [id], as the strip draws it.
  static AppTab appTab(WidgetTester tester, String id) =>
      tester.widget<AppTabStrip>(strip).tabs.firstWhere((tab) => tab.id == id);

  /// The id of the active tab.
  static String? activeId(WidgetTester tester) =>
      tester.widget<AppTabStrip>(strip).activeId;
}
