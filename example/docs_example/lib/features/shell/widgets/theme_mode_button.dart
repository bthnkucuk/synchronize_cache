import 'package:bloc_signals_flutter/bloc_signals_flutter.dart';
import 'package:docs_example/config/di.dart';
import 'package:docs_example/config/theme/theme_mode_cubit.dart';
import 'package:docs_example/design/design.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

/// Light or dark: the icon says which the site is in, the tooltip what a
/// tap does — take the other.
final class const ThemeModeButton({super.key}) extends StatelessWidget {
  @override
  Widget build(BuildContext context) =>
      BlocSignalBuilder<ThemeModeCubit, ThemeMode>(
        bloc: DI.themeMode,
        builder: (context, mode) {
          final dark = mode == ThemeMode.dark;
          return AppIconButton(
            tooltip: dark
                ? 'Theme: dark — tap for light'
                : 'Theme: light — tap for dark',
            icon: Icon(dark ? LucideIcons.moon : LucideIcons.sun),
            onPressed: DI.themeMode.toggle,
          );
        },
      );
}
