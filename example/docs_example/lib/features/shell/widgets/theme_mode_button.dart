import 'dart:async';

import 'package:bloc_signals_flutter/bloc_signals_flutter.dart';
import 'package:docs_example/config/di.dart';
import 'package:docs_example/config/theme/theme_mode_cubit.dart';
import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

/// Follows the system, or stays light, or dark: one tap moves to the next.
final class const ThemeModeButton({super.key}) extends StatelessWidget {
  @override
  Widget build(BuildContext context) =>
      BlocSignalBuilder<ThemeModeCubit, ThemeMode>(
        bloc: DI.themeMode,
        builder: (context, mode) => IconButton(
          tooltip: switch (mode) {
            ThemeMode.system => 'Theme: follows the system — tap for light',
            ThemeMode.light => 'Theme: light — tap for dark',
            ThemeMode.dark => 'Theme: dark — tap to follow the system',
          },
          icon: Icon(switch (mode) {
            ThemeMode.system => LucideIcons.sunMoon,
            ThemeMode.light => LucideIcons.sun,
            ThemeMode.dark => LucideIcons.moon,
          }),
          onPressed: () => unawaited(DI.themeMode.cycle()),
        ),
      );
}
