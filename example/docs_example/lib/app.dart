import 'package:bloc_signals_flutter/bloc_signals_flutter.dart';
import 'package:docs_example/config/di.dart';
import 'package:docs_example/config/router/devtools.dart';
import 'package:docs_example/config/router/module.dart';
import 'package:docs_example/config/router/route_seo.dart';
import 'package:docs_example/config/theme/theme_mode_cubit.dart';
import 'package:docs_example/core/message/toast_chrome.dart';
import 'package:docs_example/design/design.dart';
import 'package:docs_example/features/demo/views/demo_windows_view.dart';
import 'package:docs_example/features/search/widgets/search_shortcuts.dart';
import 'package:docs_example/features/shell/widgets/part_loading_stamp.dart';
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

/// The app's root — ire's `App`: a thin shell over `MaterialApp.router`.
///
/// Everything it needs is in `DI` before it builds (`bootstrap`): the
/// router, the theme mode. It wires the two themes, the scroll behaviour,
/// the toast chrome, the stamp of a part of the app on its way and the
/// app-wide shortcuts, and nothing else.
final class const App({super.key}) extends StatelessWidget {
  // Built once: a theme is not free to build, and a change of theme mode
  // only has to pick the other one.
  static final _light = AppTheme.light();
  static final _dark = AppTheme.dark();

  @override
  Widget build(BuildContext context) => DevtoolsShortcut(
    coordinator: DI.coordinator,
    child: SearchShortcuts(
      coordinator: DI.coordinator,
      child: BlocSignalBuilder<ThemeModeCubit, ThemeMode>(
        bloc: DI.themeMode,
        builder: (context, mode) => MaterialApp.router(
          // On the web the document's title is the page's, set by
          // `RouteSeoSync` at each navigation: without a title here Flutter
          // builds no `Title` widget, and nothing else writes it. Elsewhere
          // this names the app in the task switcher.
          title: kIsWeb ? null : Site.name,
          theme: _light,
          darkTheme: _dark,
          themeMode: mode,
          // Scrollbars on every scrollable, in both directions.
          scrollBehavior: const AppScrollBehavior(),
          restorationScopeId: 'docs_example',
          routerConfig: DI.coordinator,
          debugShowCheckedModeBanner: false,
          // Toasts appear under the theme, over every navigator of the app —
          // and every message sent is shown from here. Under them, the
          // stamp of a part of the app on its way. Above the router, the
          // demo's windows come back first after a restart. Around it all,
          // the way the keyboard goes round the app.
          builder: (context, child) => AppFocusTraversal(
            child: DemoWindowsRestoration(
              windows: DI.windows,
              child: ToastChrome(
                child: PartLoadingStamp(
                  parts: AppRouteModule.parts,
                  child: child ?? const SizedBox.shrink(),
                ),
              ),
            ),
          ),
        ),
      ),
    ),
  );
}
