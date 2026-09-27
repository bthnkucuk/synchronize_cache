import 'package:bloc_signals_flutter/bloc_signals_flutter.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:docs_example/design/design.dart';
import 'package:docs_example/features/docs/cubit/docs_index.dart';
import 'package:docs_example/features/session/cubit/session_cubit.dart';
import 'package:docs_example/app/app_services.dart';
import 'package:docs_example/app/router/coordinator.dart';
import 'package:docs_example/config/theme/theme_mode_cubit.dart';

/// The app: the router, the two themes, the scroll behaviour, the toast
/// layer, and the app-wide state containers the screens read.
///
/// The services outlive this widget — `main` opened them and closes them —
/// so every provider here is a `.value` provider: none of them owns what it
/// hands down.
class DocsExampleApp extends StatefulWidget {
  const DocsExampleApp({
    super.key,
    required this.services,
    required this.coordinator,
  });

  final AppServices services;
  final AppCoordinator coordinator;

  @override
  State<DocsExampleApp> createState() => _DocsExampleAppState();
}

class _DocsExampleAppState extends State<DocsExampleApp> {
  // Built once: a theme is not free to build, and a change of theme mode
  // only has to pick the other one.
  final _light = AppTheme.light();
  final _dark = AppTheme.dark();

  @override
  Widget build(BuildContext context) {
    final services = widget.services;
    return AppScope(
      services: services,
      child: MultiBlocSignalProvider(
        providers: [
          BlocSignalProvider<ThemeModeCubit>.value(value: services.themeMode),
          BlocSignalProvider<SessionCubit>.value(value: services.session),
          BlocSignalProvider<DocsIndex>.value(value: services.docsIndex),
        ],
        child: DevtoolsShortcut(
          coordinator: widget.coordinator,
          child: BlocSignalBuilder<ThemeModeCubit, ThemeMode>(
            builder: (context, mode) => MaterialApp.router(
              title: 'offline_first_sync_drift',
              debugShowCheckedModeBanner: false,
              theme: _light,
              darkTheme: _dark,
              themeMode: mode,
              // Scrollbars on every scrollable, in both directions.
              scrollBehavior: const AppScrollBehavior(),
              // Where AppToast's toasts appear: under the theme, over every
              // navigator of the app.
              builder: (context, child) => AppToastLayer(child: child!),
              routerConfig: widget.coordinator,
            ),
          ),
        ),
      ),
    );
  }
}

/// Alt+Shift+Z shows or hides zenrouter's devtools launcher, wherever the
/// focus is: the key comes up through every focused widget of the app to
/// here. Browsers keep no shortcut on it.
class DevtoolsShortcut extends StatelessWidget {
  const DevtoolsShortcut({
    super.key,
    required this.coordinator,
    required this.child,
  });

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
class ToggleDevtoolsIntent extends Intent {
  const ToggleDevtoolsIntent();
}
