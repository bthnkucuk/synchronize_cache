import 'dart:async';

import 'package:docs_example/config/di.dart';
import 'package:docs_example/config/router/app_route.dart';
import 'package:docs_example/config/router/coordinator.dart';
import 'package:docs_example/config/router/module.dart';
import 'package:docs_example/config/router/rules/sign_in_required_rule.dart';
import 'package:docs_example/config/router/stacked_route.dart';
import 'package:docs_example/database/database.dart';
import 'package:docs_example/design/design.dart';
import 'package:docs_example/features/cases/views/cases_lab_view.dart';
import 'package:docs_example/features/demo/device_scope.dart';
import 'package:docs_example/features/demo/views/demo_view.dart';
import 'package:docs_example/features/session/cubit/session_cubit.dart';
import 'package:docs_example/features/session/data/session.dart';
import 'package:material_ui/material_ui.dart';

/// `/app/lab/cases/preferences`: this device's preferences — the clientWins
/// case's record — as a sheet over the Cases page. Every pick is written at
/// once and queued; Send now on the page sends it.
final class CasePreferencesSheetRoute extends AppRoute
    with RequiresSignIn, StackedRoute, RouteSheet {
  @override
  String get sheetName => 'CasePreferencesSheet';

  /// Opened by its URL, over the Cases page.
  @override
  AppRoute get parent => CasesLabRoute();

  /// Over the window, on the demo's stack.
  @override
  Type? get layout => DemoLayout;

  @override
  Uri toUri() => appLocation(DemoRouteId.casePreferences);

  @override
  Widget build(covariant AppCoordinator coordinator, BuildContext context) {
    final session = DeviceScope.of(context).session.value.session;
    if (session == null) return const SizedBox.shrink();
    return CasePreferencesSheetView(session: session);
  }
}

/// The theme, compact lists and notifications of this device, each written
/// as it is picked.
final class CasePreferencesSheetView extends StatelessWidget {
  const new({super.key, required this.session});

  final Session session;

  @override
  Widget build(BuildContext context) => StreamBuilder<Preference?>(
    stream: session.cases.watchPreferences(),
    builder: (context, snapshot) {
      final preference = snapshot.data;
      return AppSheetLayout(
        title: "This device's preferences",
        subtitle:
            'clientWins: on a conflict, this device\'s version is forced onto '
            'the server — every field of it.',
        body: AppPending(
          pending: !snapshot.hasData,
          label: 'Loading the preferences',
          builder: (context) => preference == null
              ? const Text('Set the cases up first.')
              : _Form(session: session, preference: preference),
        ),
        actions: [
          FilledButton(
            onPressed: () => unawaited(DI.coordinator.pop()),
            child: const Text('Done'),
          ),
        ],
      );
    },
  );
}

class _Form extends StatelessWidget {
  const new({required this.session, required this.preference});

  final Session session;
  final Preference preference;

  void _set({String? theme, bool? compact, bool? notifications}) => unawaited(
    session.cases.setPreferences(
      theme: theme,
      compact: compact,
      notifications: notifications,
    ),
  );

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: .stretch,
      children: [
        Text('Theme', style: theme.textTheme.labelLarge),
        const SizedBox(height: AppTokens.spaceXs),
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: SegmentedButton<String>(
            showSelectedIcon: false,
            segments: [
              for (final option in Preference.themes)
                ButtonSegment(value: option, label: Text(option)),
            ],
            selected: {preference.theme},
            onSelectionChanged: (picked) => _set(theme: picked.first),
          ),
        ),
        const SizedBox(height: AppTokens.spaceSm),
        Material(
          type: MaterialType.transparency,
          child: Column(
            children: [
              SwitchListTile(
                contentPadding: .zero,
                value: preference.compact,
                onChanged: (compact) => _set(compact: compact),
                title: const Text('Compact lists'),
              ),
              SwitchListTile(
                contentPadding: .zero,
                value: preference.notifications,
                onChanged: (notifications) =>
                    _set(notifications: notifications),
                title: const Text('Notifications'),
              ),
            ],
          ),
        ),
      ],
    );
  }
}
