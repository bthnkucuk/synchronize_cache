import 'package:bloc_signals_flutter/bloc_signals_flutter.dart';
import 'package:docs_example/config/di.dart';
import 'package:docs_example/config/router/app_route.dart';
import 'package:docs_example/config/router/coordinator.dart';
import 'package:docs_example/config/router/module.dart';
import 'package:docs_example/config/router/route_seo.dart';
import 'package:docs_example/config/router/rules/sign_in_required_rule.dart';
import 'package:docs_example/design/design.dart';
import 'package:docs_example/features/demo/device_scope.dart';
import 'package:docs_example/features/demo/model/demo_section.dart';
import 'package:docs_example/features/demo/views/demo_tabs_view.dart';
import 'package:docs_example/features/demo/widgets/demo_page_header.dart';
import 'package:docs_example/features/lab/cubit/scenarios_cubit.dart';
import 'package:docs_example/features/lab/data/scenarios/sync_scenarios.dart';
import 'package:docs_example/features/lab/views/lab_run_query.dart';
import 'package:docs_example/features/lab/widgets/scenario_rows.dart';
import 'package:docs_example/features/session/cubit/session_cubit.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';
import 'package:super_sliver_list/super_sliver_list.dart';
import 'package:zenrouter/zenrouter.dart';

/// `/app/lab/sync`: the sync scenarios, in a tab of its own in the demo's
/// window — opened from the lab.
final class SyncLabRoute extends AppRoute
    with
        RequiresSignIn,
        DemoTab,
        DemoItemTab,
        RouteQueryParameters,
        RunQuery,
        RouteSeo {
  new({Map<String, String> queries = const {}})
    : queryNotifier = ValueNotifier(queries);

  @override
  final ValueNotifier<Map<String, String>> queryNotifier;

  @override
  DemoSection get section => DemoSection.lab;

  @override
  IconData get tabIcon => LucideIcons.refreshCw;

  @override
  String get tabLabel => 'Sync scenarios';

  @override
  Uri toUri() => locationWithRun(DemoRouteId.syncLab);

  @override
  String get title => 'Sync scenarios · Demo';

  @override
  String get description =>
      'Each scenario states a behaviour the library must guarantee and '
      'checks it against the real engine and backend, on a scratch '
      'database.';

  @override
  Widget build(covariant AppCoordinator coordinator, BuildContext context) =>
      SyncLabView(route: this);
}

/// Behaviours the sync stack must guarantee, each checked against the real
/// engine — and, where a server is involved, the demo's backend — and each
/// shown with its evidence: the earlier demo's "Sync scenarios".
final class const SyncLabView({required final SyncLabRoute route, super.key})
    extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    final session = DeviceScope.of(context).session.value.session;
    if (session == null) return const SizedBox.shrink();
    return BlocSignalProvider<ScenariosCubit>(
      create: (_) => ScenariosCubit.of(
        session,
        scratch: 'sync',
        scenarios: syncScenarios,
        wipe: wipeScenarioDatabase,
        queries: route.queryNotifier,
        onRunTaken: () => route.runTaken(DI.coordinator),
        log: DI.talker.info,
      ),
      child: Column(
        crossAxisAlignment: .stretch,
        children: [
          const DemoPageHeader(
            title: 'Sync scenarios',
            section: DemoSection.lab,
          ),
          Expanded(
            child: BlocSignalBuilder<ScenariosCubit, ScenariosState>(
              builder: (context, state) {
                final rows = [
                  Text(
                    'Each scenario states a behaviour the library must '
                    'guarantee and checks it against the real engine and '
                    'backend (${session.environment.backendUrl}), as a user '
                    'made up for that run — "scenario-" and six random '
                    'characters — on a scratch database, so nothing of '
                    '${session.userId}\'s changes, on this device or on the '
                    'server.',
                    style: Theme.of(context).textTheme.bodyMedium,
                  ),
                  ...ScenarioRows.of(context, state),
                ];
                return SuperListView.separated(
                  padding: const .fromLTRB(
                    AppTokens.spaceMd,
                    AppTokens.spaceMd,
                    AppTokens.spaceMd,
                    AppTokens.space2xl,
                  ),
                  itemCount: rows.length,
                  separatorBuilder: (_, _) =>
                      const SizedBox(height: AppTokens.spaceMd),
                  itemBuilder: (context, index) => rows[index],
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}
