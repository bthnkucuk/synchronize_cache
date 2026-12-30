import 'package:bloc_signals_hydrate/bloc_signals_hydrate.dart';
import 'package:docs_example/config/di.dart';
import 'package:docs_example/config/theme/theme_mode_cubit.dart';
import 'package:docs_example/features/shell/widgets/theme_mode_button.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../../design/harness.dart';

/// The masthead's theme button: the icon says which theme the site is in,
/// the tooltip what a tap does, and a tap takes the other — light and
/// dark, never the system.
void main() {
  testWidgets('the button shows the mode and flips it', (tester) async {
    final theme = ThemeModeCubit(storage: MemoryHydratedStorage());
    DI.registerSingleton<ThemeModeCubit>(theme);
    addTearDown(() async {
      await theme.close();
      await DI.unregister<ThemeModeCubit>();
    });
    await pumpDesign(tester, const Center(child: ThemeModeButton()));

    expect(find.byIcon(LucideIcons.sun), findsOneWidget);
    expect(find.byTooltip('Theme: light — tap for dark'), findsOneWidget);

    await tester.tap(find.byType(ThemeModeButton));
    await tester.pump();
    expect(theme.value, ThemeMode.dark);
    expect(find.byIcon(LucideIcons.moon), findsOneWidget);
    expect(find.byTooltip('Theme: dark — tap for light'), findsOneWidget);

    await tester.tap(find.byType(ThemeModeButton));
    await tester.pump();
    expect(theme.value, ThemeMode.light);
    expect(find.byIcon(LucideIcons.sun), findsOneWidget);
    expect(find.byIcon(LucideIcons.sunMoon), findsNothing);
  });
}
