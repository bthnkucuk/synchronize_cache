import 'package:docs_example/config/router/coordinator.dart';
import 'package:docs_example/features/demo/demo_windows.dart';
import 'package:flutter/widgets.dart';
import 'package:get_it/get_it.dart';

/// Which device the widgets under it belong to: a window of the demo, its
/// screens, and the sheets and dialogs over them — [window].
///
/// Every window's navigator sits under one, so a screen never asks which
/// window is focused: it reads its own ([of]) — its device, its tabs, its
/// drafts — and, in the demo's part, its device's session. The router's
/// side, which runs outside the tree (the redirect rules, a deep link),
/// goes to the window the router drives instead (`DemoWindows.target`).
///
/// A window's scope never changes: its navigator is the window's for
/// good. So reading it makes nothing depend on it, and it can be read
/// anywhere — in a route's `build`, which zenrouter calls for a sheet with
/// the navigator's own context while it sets its pages up.
final class DeviceScope extends InheritedWidget {
  const new({super.key, required this.window, required super.child});

  final DemoWindow window;

  /// The window around [context], if there is one.
  static DemoWindow? maybeOf(BuildContext context) =>
      context.getInheritedWidgetOfExactType<DeviceScope>()?.window;

  /// The window around [context] — or, outside every window (a screen
  /// built on its own, in a test), the window the router drives.
  static DemoWindow of(BuildContext context) =>
      maybeOf(context) ?? GetIt.I<AppCoordinator>().module.windows.target;

  /// [of], for a callback.
  static DemoWindow read(BuildContext context) => of(context);

  @override
  bool updateShouldNotify(DeviceScope oldWidget) =>
      !identical(oldWidget.window, window);
}
