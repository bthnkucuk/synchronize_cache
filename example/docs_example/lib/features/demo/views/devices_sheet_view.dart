import 'package:docs_example/config/di.dart';
import 'package:docs_example/config/router/app_route.dart';
import 'package:docs_example/config/router/coordinator.dart';
import 'package:docs_example/config/router/module.dart';
import 'package:docs_example/config/router/stacked_route.dart';
import 'package:docs_example/design/design.dart';
import 'package:docs_example/features/demo/views/demo_view.dart';
import 'package:docs_example/features/demo/views/demo_windows_view.dart';
import 'package:docs_example/features/todos/views/todos_view.dart';
import 'package:flutter/widgets.dart';

/// `/app/devices`: the devices on the page — what the site's "App" item's
/// menu offers, as a sheet on a phone, where a menu next to the item does
/// not fit: the windows (the one the reader is in marked; a pick takes
/// them there), a device to open for each free id, and each window to
/// close when there are two or more.
///
/// It needs nobody signed in: devices are the page's, users a device's.
final class DevicesSheetRoute extends AppRoute with StackedRoute, RouteSheet {
  @override
  String get sheetName => 'DevicesSheet';

  /// Opened by its URL, over the demo's first tab.
  @override
  AppRoute get parent => TodosTab();

  /// Over the window, on the demo's stack.
  @override
  Type? get layout => DemoLayout;

  @override
  Uri toUri() => appLocation(DemoRouteId.devices);

  @override
  Widget build(covariant AppCoordinator coordinator, BuildContext context) =>
      DevicesSheetView(coordinator: coordinator);
}

/// The devices, as the menu has them, in rows: a pick closes the sheet,
/// then does what it says.
final class DevicesSheetView extends StatelessWidget {
  const new({super.key, required this.coordinator});

  final AppCoordinator coordinator;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: DI.windows,
    builder: (context, _) => AppSheetLayout(
      title: 'Devices',
      subtitle:
          'Each window is a device of its own: its databases, its sync, '
          'the same server.',
      body: AppMenuSheetList(
        entries: DemoWindowsView.devicesMenu(coordinator),
        onPicked: coordinator.pop,
      ),
    ),
  );
}
