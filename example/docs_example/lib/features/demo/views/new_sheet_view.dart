import 'dart:async';

import 'package:docs_example/config/di.dart';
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
import 'package:docs_example/features/demo/views/demo_windows_view.dart';
import 'package:docs_example/features/notes/views/note_new_sheet_view.dart';
import 'package:docs_example/features/todos/views/todo_new_sheet_view.dart';
import 'package:docs_example/features/todos/views/todos_view.dart';
import 'package:flutter/widgets.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

/// `/app/new`: what the tab strip's "+" makes — a todo, a note, another
/// device's window — as a sheet on a phone, where a menu next to the "+"
/// does not fit ([newMenu]; on a tablet or a desktop the "+" opens the same
/// entries next to itself).
///
/// A pick closes the sheet, then opens what it names: the new todo's sheet
/// (`/app/todos/new`), the new note's (`/app/notes/new`), or the next
/// device's window.
final class NewSheetRoute extends AppRoute
    with RequiresSignIn, StackedRoute, RouteSheet {
  @override
  String get sheetName => 'NewSheet';

  /// Opened by its URL, over the first tab.
  @override
  AppRoute get parent => TodosTab();

  /// Over the window, on the demo's stack.
  @override
  Type? get layout => DemoLayout;

  @override
  Uri toUri() => appLocation(DemoRouteId.newItem);

  /// Opens the sheet over the window the reader is in — the "+" on a
  /// phone. (Not in a navigation transaction: a push completes when its
  /// route is closed, and a transaction that waited for it would hold every
  /// navigation after it.)
  static Future<void> open(AppCoordinator coordinator) =>
      coordinator.push(NewSheetRoute());

  /// What the "+" of [window]'s tab strip offers: a new todo and a new
  /// note — the kind of the section on screen first, so that the "+" on
  /// the Notes tab offers a note first (a tap still opens the menu: it
  /// never makes something by itself) — and a window for the next device.
  /// Each opens over the window the reader is in — [window], whose "+"
  /// they pressed; "New device" is off once the page has as many windows as
  /// it can.
  static List<AppMenuEntry> newMenu(
    AppCoordinator coordinator,
    DemoWindow window,
  ) {
    final windows = coordinator.module.windows;
    void pushIn(AppRoute route) => unawaited(coordinator.push(route));
    final todo = AppMenuItem(
      label: 'New todo',
      icon: LucideIcons.listTodo,
      onSelected: () => pushIn(TodoNewSheetRoute()),
    );
    final note = AppMenuItem(
      label: 'New note',
      icon: LucideIcons.stickyNote,
      onSelected: () => pushIn(NoteNewSheetRoute()),
    );
    final next = windows.nextDevice;
    return [
      if (DemoTabs.sectionOf(window) == DemoSection.notes) ...[
        note,
        todo,
      ] else ...[
        todo,
        note,
      ],
      const AppMenuDivider(),
      AppMenuItem(
        label: 'New device',
        icon: LucideIcons.monitorSmartphone,
        hint: next?.label,
        onSelected: next == null
            ? null
            : () => unawaited(DemoWindowsView.openNext(coordinator)),
      ),
    ];
  }

  @override
  Widget build(covariant AppCoordinator coordinator, BuildContext context) =>
      NewSheetView(coordinator: coordinator);
}

/// The "+"'s entries, in rows: a pick closes the sheet, then does what it
/// says.
final class NewSheetView extends StatelessWidget {
  const new({super.key, required this.coordinator});

  final AppCoordinator coordinator;

  @override
  Widget build(BuildContext context) {
    final window = DeviceScope.of(context);
    return ListenableBuilder(
      listenable: DI.windows,
      builder: (context, _) => AppSheetLayout(
        title: 'New',
        subtitle:
            'On ${window.device.label}: written here first, sent '
            'when the sync says so.',
        body: AppMenuSheetList(
          entries: NewSheetRoute.newMenu(coordinator, window),
          onPicked: coordinator.pop,
        ),
      ),
    );
  }
}
