import 'dart:async';

import 'package:docs_example/config/router/app_route.dart';
import 'package:docs_example/config/router/coordinator.dart';
import 'package:docs_example/config/router/module.dart';
import 'package:docs_example/config/router/rules/sign_in_required_rule.dart';
import 'package:docs_example/config/router/stacked_route.dart';
import 'package:docs_example/design/design.dart';
import 'package:docs_example/features/demo/demo_windows.dart';
import 'package:docs_example/features/demo/device_scope.dart';
import 'package:docs_example/features/demo/model/demo_section.dart';
import 'package:docs_example/features/demo/views/demo_tabs_view.dart';
import 'package:docs_example/features/demo/views/demo_view.dart';
import 'package:docs_example/features/todos/views/todos_view.dart';
import 'package:flutter/widgets.dart';

/// `/app/inside`: the sections that look inside the demo — the lab, the
/// sync log, and whatever joins them ([DemoSectionGroup.inside]) — as a
/// sheet. On a phone the group is one entry of the window's bottom bar,
/// which keeps to five entries however many sections the group gets; on a
/// tablet and a desktop the sidebar lists the sections themselves.
///
/// A pick closes the sheet, then opens the section's tab.
final class LookInsideSheetRoute extends AppRoute
    with RequiresSignIn, StackedRoute, RouteSheet {
  @override
  String get sheetName => 'LookInsideSheet';

  /// Opened by its URL, over the first tab.
  @override
  AppRoute get parent => TodosTab();

  /// Over the window, on the demo's stack.
  @override
  Type? get layout => DemoLayout;

  @override
  Uri toUri() => appLocation(DemoRouteId.lookInside);

  /// Opens the sheet over the window the reader is in — the bottom bar's
  /// "Look inside". (Not in a navigation transaction: a push completes
  /// when its route is closed.)
  static Future<void> open(AppCoordinator coordinator) =>
      coordinator.push(LookInsideSheetRoute());

  /// The group's sections, the one [window] shows marked; each opens its
  /// tab in [window].
  static List<AppMenuEntry> entriesOf(DemoWindow window) {
    final current = DemoTabs.sectionOf(window);
    return [
      for (final section in DemoSectionGroup.inside.sections)
        AppMenuItem(
          label: section.label,
          icon: section.icon,
          hint: _hintOf(section),
          selected: section == current,
          onSelected: () => unawaited(
            DemoTabs.open(DemoTabs.pinnedOf(section, window: window)),
          ),
        ),
    ];
  }

  /// What a section shows, in a line — every section of the group has
  /// one (Tables had none: QA round 3's N26).
  static String? _hintOf(DemoSection section) => switch (section) {
    DemoSection.lab => 'Experiments that break the sync on purpose',
    DemoSection.syncLog => 'Every run: what was sent, what came back',
    DemoSection.tables =>
      'Every synced table, row by row: here and on the server',
    _ => null,
  };

  @override
  Widget build(covariant AppCoordinator coordinator, BuildContext context) =>
      LookInsideSheetView(coordinator: coordinator);
}

/// The group's sections, in rows: a pick closes the sheet, then opens it.
final class LookInsideSheetView extends StatelessWidget {
  const new({super.key, required this.coordinator});

  final AppCoordinator coordinator;

  @override
  Widget build(BuildContext context) {
    final window = DeviceScope.of(context);
    return AppSheetLayout(
      title: DemoSectionGroup.inside.title,
      subtitle: 'What the sync does on ${window.device.label}, from inside.',
      body: AppMenuSheetList(
        entries: LookInsideSheetRoute.entriesOf(window),
        onPicked: coordinator.pop,
      ),
    );
  }
}
