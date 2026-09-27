import 'package:docs_example/config/router/coordinator.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

/// Alt+Shift+Z shows or hides zenrouter's devtools launcher, wherever the
/// focus is: the key comes up through every focused widget of the app to
/// here. Browsers keep no shortcut on it.
final class DevtoolsShortcut extends StatelessWidget {
  const new({super.key, required this.coordinator, required this.child});

  static const activator = SingleActivator(
    LogicalKeyboardKey.keyZ,
    alt: true,
    shift: true,
  );

  final AppCoordinator coordinator;
  final Widget child;

  @override
  Widget build(BuildContext context) => Shortcuts(
    shortcuts: const {activator: ToggleDevtoolsIntent()},
    child: Actions(
      actions: {
        ToggleDevtoolsIntent: CallbackAction<ToggleDevtoolsIntent>(
          onInvoke: (_) => coordinator.toggleDevtools(),
        ),
      },
      child: child,
    ),
  );
}

/// What Alt+Shift+Z asks for.
final class const ToggleDevtoolsIntent() extends Intent {}
