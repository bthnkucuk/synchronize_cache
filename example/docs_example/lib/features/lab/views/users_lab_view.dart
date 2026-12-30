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
import 'package:docs_example/features/lab/data/scenarios/user_scenarios.dart';
import 'package:docs_example/features/lab/views/lab_run_query.dart';
import 'package:docs_example/features/lab/widgets/scenario_rows.dart';
import 'package:docs_example/features/session/cubit/session_cubit.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';
import 'package:super_sliver_list/super_sliver_list.dart';
import 'package:zenrouter/zenrouter.dart';

/// `/app/lab/users`: several users on one device, in a tab of its own in
/// the demo's window — opened from the lab.
final class UsersLabRoute extends AppRoute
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
  IconData get tabIcon => LucideIcons.users;

  @override
  String get tabLabel => 'Users lab';

  @override
  Uri toUri() => locationWithRun(DemoRouteId.usersLab);

  @override
  String get title => 'Users lab · Demo';

  @override
  String get description =>
      'One device, several users: each has a database of their own, and '
      'switching closes one and opens the other. Scenarios check it.';

  @override
  Widget build(covariant AppCoordinator coordinator, BuildContext context) =>
      UsersLabView(route: this);
}

/// What users must be able to rely on when they share a device, each
/// checked by switching between made-up users through the app's own
/// session switch, against the demo's backend: the earlier demo's "User
/// scenarios".
final class const UsersLabView({required final UsersLabRoute route, super.key})
    extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    final session = DeviceScope.of(context).session.value.session;
    if (session == null) return const SizedBox.shrink();
    return BlocSignalProvider<ScenariosCubit>(
      create: (_) => ScenariosCubit.of(
        session,
        scratch: 'users',
        scenarios: userScenarios(),
        // They open sessions of made-up users on a device of their own;
        // the scratch database is not theirs.
        wipe: (_) async {},
        queries: route.queryNotifier,
        onRunTaken: () => route.runTaken(DI.coordinator),
        log: DI.talker.info,
      ),
      child: Column(
        crossAxisAlignment: .stretch,
        children: [
          const DemoPageHeader(title: 'Users lab', section: DemoSection.lab),
          Expanded(
            child: BlocSignalBuilder<ScenariosCubit, ScenariosState>(
              builder: (context, state) {
                final rows = [
                  Text(
                    'One device, several users. Each user has a database of '
                    'their own here, and switching closes one and opens the '
                    'other. These scenarios switch between users made up for '
                    'the run — through the same session switch the user '
                    'sheet uses — on a device of their own called SCENARIO '
                    '(and a second one, SCENARIO2, for the scenarios of one '
                    'user on two devices), so nothing of '
                    '${session.userId}\'s is touched; when a run ends its '
                    'users are forgotten and their databases deleted.',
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
