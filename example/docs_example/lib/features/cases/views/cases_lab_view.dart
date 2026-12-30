import 'package:bloc_signals_flutter/bloc_signals_flutter.dart';
import 'package:docs_example/config/router/app_route.dart';
import 'package:docs_example/config/router/coordinator.dart';
import 'package:docs_example/config/router/module.dart';
import 'package:docs_example/config/router/route_seo.dart';
import 'package:docs_example/config/router/rules/sign_in_required_rule.dart';
import 'package:docs_example/core/message/message_toast.dart';
import 'package:docs_example/design/design.dart';
import 'package:docs_example/features/cases/cubit/cases_cubit.dart';
import 'package:docs_example/features/cases/data/case_catalogue.dart';
import 'package:docs_example/features/cases/widgets/case_cards.dart';
import 'package:docs_example/features/demo/device_scope.dart';
import 'package:docs_example/features/demo/model/demo_section.dart';
import 'package:docs_example/features/demo/views/demo_tabs_view.dart';
import 'package:docs_example/features/demo/widgets/demo_page_header.dart';
import 'package:docs_example/features/session/cubit/session_cubit.dart';
import 'package:docs_example/features/session/data/session.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';
import 'package:super_sliver_list/super_sliver_list.dart';

/// `/app/lab/cases`: the catalogue of cases — every feature of the sync
/// packages, one runnable example each — in a tab of its own in the demo's
/// window, opened from the lab. `docs/cases.md` tells the same, case by
/// case.
final class CasesLabRoute extends AppRoute
    with RequiresSignIn, DemoTab, DemoItemTab, RouteSeo {
  @override
  DemoSection get section => DemoSection.lab;

  @override
  IconData get tabIcon => LucideIcons.libraryBig;

  @override
  String get tabLabel => 'Cases';

  @override
  Uri toUri() => appLocation(DemoRouteId.casesLab);

  @override
  String get title => 'Cases · Demo';

  @override
  String get description =>
      'Every feature of the sync packages as a case you can run: one table '
      'per conflict strategy, paging, retries, live updates — and what the '
      'sync log says of each.';

  @override
  Widget build(covariant AppCoordinator coordinator, BuildContext context) =>
      const CasesLabView();
}

/// The cases, family by family: the ones that run here as cards with
/// their own buttons — the four strategy tables, paging, a burst of live
/// updates — and the others with the way to where they run. Every button
/// that makes a record meet another device's ends in a run of the sync
/// log, which tells what the strategy did, field by field.
final class const CasesLabView({super.key}) extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    final session = DeviceScope.of(context).session.value.session;
    if (session == null) return const SizedBox.shrink();
    return BlocSignalProvider<CasesCubit>(
      create: (_) => CasesCubit(
        cases: session.cases,
        actions: session.labActions,
        sync: session.sync.service,
      ),
      child: BlocSignalListener<CasesCubit, CasesState>(
        listenWhen: (previous, current) =>
            current.message != null && current.message != previous.message,
        listener: (context, state) {
          state.message?.showToast(context);
          context.read<CasesCubit>().clearMessage();
        },
        child: Column(
          crossAxisAlignment: .stretch,
          children: [
            const DemoPageHeader(title: 'Cases', section: DemoSection.lab),
            Expanded(child: _Catalogue(session: session)),
          ],
        ),
      ),
    );
  }
}

class _Catalogue extends StatelessWidget {
  const new({required this.session});

  final Session session;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final rows = <Widget>[
      Text(
        'Every feature of the sync packages, with the place in this demo '
        'that shows it and what the sync log says of it. The cards with '
        'buttons run here, against the backend, on your own data: the Lab\'s '
        'other device changes a record on the server, you change it here, '
        'Send now — and the sync log\'s run tells how the table\'s strategy '
        'settled it, field by field.',
        style: theme.textTheme.bodyMedium,
      ),
      AppCallout(
        tone: AppTone.info,
        title: 'Set the cases up first',
        child: Column(
          crossAxisAlignment: .stretch,
          children: [
            const Text(
              'It adds three tags, this device\'s preferences, a book and a '
              'tally, and sends them: the other device can only change what '
              'the server has.',
            ),
            const SizedBox(height: AppTokens.spaceSm),
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: caseButton(
                context,
                context.read<CasesCubit>().setUp,
                'Set up the cases',
                filled: true,
              ),
            ),
          ],
        ),
      ),
      for (final family in CaseFamily.values) ...[
        AppSectionHeader(
          title: family.title,
          subtitle: family.subtitle,
          count: syncCases.where((sync) => sync.family == family).length,
          dense: true,
        ),
        for (final sync in syncCases.where((sync) => sync.family == family))
          KeyedSubtree(
            key: ValueKey('case ${sync.id}'),
            child: runnableCase(context, sync, session) ?? CaseRow(sync: sync),
          ),
      ],
    ];
    return SuperListView.separated(
      padding: const .fromLTRB(
        AppTokens.spaceMd,
        AppTokens.spaceMd,
        AppTokens.spaceMd,
        AppTokens.space2xl,
      ),
      itemCount: rows.length,
      separatorBuilder: (_, _) => const SizedBox(height: AppTokens.spaceMd),
      itemBuilder: (context, index) => rows[index],
    );
  }
}
