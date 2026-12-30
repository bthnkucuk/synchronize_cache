import 'dart:async';

import 'package:docs_example/config/di.dart';
import 'package:docs_example/config/router/app_route.dart';
import 'package:docs_example/config/router/coordinator.dart';
import 'package:docs_example/config/router/module.dart';
import 'package:docs_example/config/router/stacked_route.dart';
import 'package:docs_example/design/design.dart';
import 'package:docs_example/features/demo/views/demo_view.dart';
import 'package:docs_example/features/todos/views/todos_view.dart';
import 'package:material_ui/material_ui.dart';

/// `/app/devices/:id/close`: "Close Device B?" — asked before a window
/// whose tabs hold unsaved edits closes, as a dialog route; the close-tab
/// question's pattern, for a whole device. Its window's drafts would go
/// with it, and nothing asked (multi-window review 2026-09-29).
///
/// It closes the window itself: opened by its URL, nobody waits for the
/// answer. A window closed meanwhile, or one that is not on the page, has
/// nothing to lose: the dialog says so and closes nothing.
final class CloseDeviceDialogRoute extends AppRoute
    with StackedRoute, RouteDialog {
  new({required this.deviceId});

  /// The device whose window closes.
  final String deviceId;

  @override
  List<Object?> get props => [deviceId];

  @override
  String get dialogName => 'CloseDeviceDialog';

  /// Opened by its URL, over the first tab of the window the reader is in.
  @override
  AppRoute get parent => TodosTab();

  /// Over the window, on the demo's stack.
  @override
  Type? get layout => DemoLayout;

  @override
  Uri toUri() =>
      appLocation(DemoRouteId.deviceClose, pathParameters: {'id': deviceId});

  /// Closes the dialog, then the window — its session and its drafts go.
  Future<void> confirm(AppCoordinator coordinator) async {
    final windows = coordinator.module.windows;
    await coordinator.pop(true);
    final window = windows.byId(deviceId);
    if (window != null) await windows.close(window);
  }

  /// Closes the dialog: the window and its edits stay.
  Future<void> cancel(AppCoordinator coordinator) => coordinator.pop(false);

  @override
  Widget build(covariant AppCoordinator coordinator, BuildContext context) =>
      CloseDeviceDialogView(route: this);
}

/// What closing the window loses — the titles of its unsaved edits — and
/// the choice.
final class CloseDeviceDialogView extends StatelessWidget {
  const new({super.key, required this.route});

  final CloseDeviceDialogRoute route;

  @override
  Widget build(BuildContext context) {
    final windows = DI.windows;
    final window = windows.byId(route.deviceId);
    final label = window?.device.label ?? 'Device ${route.deviceId}';
    final drafts = [
      for (final draft in window?.drafts.value.values ?? const <Never>[])
        '“${draft.label}”',
    ];
    final closable = window != null && windows.all.length > 1;
    return AlertDialog(
      title: Text(closable ? 'Close $label?' : '$label stays'),
      content: Text(
        !closable
            ? 'It is not a window you can close here: the page keeps at '
                  'least one device.'
            : drafts.isEmpty
            ? 'Its window goes. The device keeps its data and who was signed '
                  'in there.'
            : 'Its unsaved edits go with its window: ${drafts.join(', ')}. '
                  'What was saved stays on that device, in its outbox.',
      ),
      actions: [
        TextButton(
          onPressed: () => unawaited(route.cancel(DI.coordinator)),
          child: Text(closable ? 'Keep it open' : 'Close'),
        ),
        if (closable)
          FilledButton(
            style: AppButtonStyles.danger(context),
            onPressed: () => unawaited(route.confirm(DI.coordinator)),
            child: Text('Close $label'),
          ),
      ],
    );
  }
}
