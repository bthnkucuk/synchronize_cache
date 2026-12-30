import 'dart:async';

import 'package:bloc_signals_flutter/bloc_signals_flutter.dart';
import 'package:docs_example/config/di.dart';
import 'package:docs_example/config/router/app_route.dart';
import 'package:docs_example/config/router/coordinator.dart';
import 'package:docs_example/config/router/module.dart';
import 'package:docs_example/config/router/route_seo.dart';
import 'package:docs_example/config/router/rules/sign_in_required_rule.dart';
import 'package:docs_example/core/message/message_toast.dart';
import 'package:docs_example/design/design.dart';
import 'package:docs_example/features/demo/model/demo_section.dart';
import 'package:docs_example/features/demo/views/demo_tabs_view.dart';
import 'package:docs_example/features/demo/widgets/demo_page_header.dart';
import 'package:docs_example/features/lab/cubit/scenarios_cubit.dart';
import 'package:docs_example/features/lab/data/scenarios/table_scenarios.dart';
import 'package:docs_example/features/lab/views/lab_run_query.dart';
import 'package:docs_example/features/lab/widgets/scenario_rows.dart';
import 'package:docs_example/features/session/cubit/session_cubit.dart';
import 'package:docs_example/features/session/data/session.dart';
import 'package:docs_example/features/tables/cubit/tables_cubit.dart';
import 'package:docs_example/features/tables/model/table_catalogue.dart';
import 'package:docs_example/features/tables/widgets/table_sections.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';
import 'package:super_sliver_list/super_sliver_list.dart';
import 'package:zenrouter/zenrouter.dart';

/// `/app/tables`: every synced table of the demo, row by row — a tab of the
/// demo's window in the "Look inside" part, beside the sync log it is
/// opened from. `?table=tags` opens it at that table.
final class TablesTab extends AppRoute
    with RequiresSignIn, DemoTab, RouteQueryParameters, RunQuery, RouteSeo {
  new({Map<String, String> queries = const {}})
    : queryNotifier = ValueNotifier(queries);

  @override
  final ValueNotifier<Map<String, String>> queryNotifier;

  /// The query that names the table the page is opened at.
  static const tableKey = 'table';

  /// The table [queries] name, when they name one.
  static String? tableOf(Map<String, String> queries) => queries[tableKey];

  /// Opens the page — at [table], when given.
  static Future<void> open({String? table}) =>
      DemoTabs.open(TablesTab(queries: {tableKey: ?table}));

  /// A pinned section of the demo ("Look inside"), like the sync log — not
  /// an item tab: it has no × and its label and icon are the section's.
  @override
  DemoSection get section => DemoSection.tables;

  @override
  Uri toUri() => locationWithRun(DemoRouteId.tables);

  @override
  String get title => 'Tables · Demo';

  @override
  String get description =>
      'Every synced table of the demo, row by row: what this device holds, '
      'whether it waits to be sent, what the server holds — and how each '
      "table's strategy or feature settled the last change.";

  @override
  Widget build(covariant AppCoordinator coordinator, BuildContext context) =>
      TablesView(route: this);
}

/// The tables, group by group — Conflicts, Relations, Transport, Writing:
/// each table with what it is there to show, its rows on this device with
/// their chips, and the buttons that change a row here or elsewhere, send
/// and fetch. "Ask the server" reads what the server holds for a row and
/// writes nothing; after a sync, a row the sync did something to says what,
/// in the sync log's words, with the way to the run.
final class const TablesView({required final TablesTab route, super.key})
    extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    final session = DI.session.value.session;
    if (session == null) return const SizedBox.shrink();
    return MultiBlocSignalProvider(
      providers: [
        BlocSignalProvider<TablesCubit>(create: (_) => TablesCubit.of(session)),
        BlocSignalProvider<ScenariosCubit>(
          create: (_) => ScenariosCubit.of(
            session,
            scratch: 'tables',
            scenarios: tableScenarios,
            wipe: wipeTableScenarioDatabase,
            queries: route.queryNotifier,
            onRunTaken: () => route.runTaken(DI.coordinator),
            log: DI.talker.info,
          ),
        ),
      ],
      child: BlocSignalListener<TablesCubit, TablesState>(
        listenWhen: (previous, current) =>
            current.message != null && current.message != previous.message,
        listener: (context, state) {
          state.message?.showToast(context);
          context.read<TablesCubit>().clearMessage();
        },
        child: Column(
          crossAxisAlignment: .stretch,
          children: [
            const DemoPageHeader(
              title: 'Tables',
              section: DemoSection.syncLog,
              actions: [_Send(), _Fetch()],
            ),
            Expanded(
              child: _Tables(route: route, session: session),
            ),
          ],
        ),
      ),
    );
  }
}

/// "Send now", as an icon of the page's head.
class _Send extends StatelessWidget {
  const new();

  @override
  Widget build(BuildContext context) => _HeadButton(
    tooltip: 'Send now',
    icon: LucideIcons.cloudUpload,
    action: context.read<TablesCubit>().sendNow,
  );
}

/// "Get changes", as an icon of the page's head.
class _Fetch extends StatelessWidget {
  const new();

  @override
  Widget build(BuildContext context) => _HeadButton(
    tooltip: 'Get changes',
    icon: LucideIcons.cloudDownload,
    action: context.read<TablesCubit>().getChanges,
  );
}

class _HeadButton extends StatelessWidget {
  const new({required this.tooltip, required this.icon, required this.action});

  final String tooltip;
  final IconData icon;
  final Future<void> Function() action;

  @override
  Widget build(BuildContext context) {
    final busy = context.select<TablesCubit, bool>((cubit) => cubit.value.busy);
    return AppBusyButton(
      onPressed: action,
      blocked: busy,
      builder: (context, onPressed, busy) => AppIconButton(
        tooltip: tooltip,
        onPressed: onPressed,
        icon: AppButtonProgress(busy: busy, child: Icon(icon)),
      ),
    );
  }
}

/// The list: an introduction, then every group with its tables — opened at
/// the table the URL names.
class _Tables extends StatefulWidget {
  const new({required this.route, required this.session});

  final TablesTab route;
  final Session session;

  @override
  State<_Tables> createState() => _TablesState();
}

class _TablesState extends State<_Tables> {
  final _scroll = ScrollController();
  final _list = ListController();

  /// The table the page was last opened at.
  String? _openedAt;

  @override
  void dispose() {
    _settled?.cancel();
    _scroll.dispose();
    _list.dispose();
    super.dispose();
  }

  /// The rows of the list, and where each table's is.
  (List<Widget>, Map<String, int>) _rows(BuildContext context) {
    final theme = Theme.of(context);
    final rows = <Widget>[
      Text(
        'Every synced table of this demo, on this device. A chip says '
        'whether a row waits to be sent; "Ask the server" shows what the '
        'server holds for it; the two buttons change it here, or as the '
        'Lab\'s other device does on the server. After a sync, a row the '
        'sync did something to says what — the sync log\'s story of that '
        'record.',
        style: theme.textTheme.bodyMedium,
      ),
    ];
    final at = <String, int>{};
    for (final group in TableGroup.values) {
      rows.add(
        AppSectionHeader(
          key: ValueKey('group ${group.name}'),
          title: group.title,
          subtitle: group.subtitle,
        ),
      );
      for (final table in shownTables.where((t) => t.group == group)) {
        at[table.kind] = rows.length;
        rows.add(TableSectionView(table: table, session: widget.session));
      }
    }
    rows
      ..add(
        AppSectionHeader(
          key: const ValueKey('group scenarios'),
          title: 'Table scenarios',
          count: tableScenarios.length,
          dense: true,
        ),
      )
      ..add(
        Text(
          'Each feature of the tables above, measured — the relations of the '
          'checklists (R1–R5), giving up on old label edits (W9), the '
          'transport of the readings (T1–T3) — as a user made up for the '
          'run, on a scratch database, against '
          '${widget.session.environment.backendUrl}. Every run prints what '
          'it counted; `?run=all` runs them from a link.',
          style: theme.textTheme.bodyMedium,
        ),
      );
    return (rows, at);
  }

  /// Brings [table]'s section to the top — once the tables are read:
  /// before, their sections are placeholders, and the jump would land
  /// short of it. The sections above it settle their heights over
  /// [AppMotion.base] as their rows come in, so it jumps again once they
  /// have: the second jump lands on the section's real place.
  void _openAt(String? table, Map<String, int> at, TablesState state) {
    if (table == null || table == _openedAt) return;
    if (!state.read.containsAll([for (final t in shownTables) t.kind])) return;
    _openedAt = table;
    final index = at[table];
    if (index == null) return;
    void jump() {
      if (!mounted || !_list.isAttached || !_scroll.hasClients) return;
      // A separated list counts its separators as children: item i is
      // child 2i.
      _list.jumpToItem(
        index: index * 2,
        scrollController: _scroll,
        alignment: 0,
      );
    }

    WidgetsBinding.instance.addPostFrameCallback((_) {
      jump();
      _settled?.cancel();
      _settled = Timer(AppMotion.base * 2, jump);
    });
  }

  /// The second jump of [_openAt].
  Timer? _settled;

  @override
  Widget build(BuildContext context) {
    final (rows, at) = _rows(context);
    // Built again when a table has been read for the first time: the page
    // opens at the table the URL names once they all have.
    return BlocSignalBuilder<TablesCubit, TablesState>(
      buildWhen: (previous, current) =>
          previous.read.length != current.read.length,
      builder: (context, state) => widget.route.selectorBuilder<String?>(
        selector: TablesTab.tableOf,
        builder: (context, table) {
          _openAt(table, at, context.read<TablesCubit>().value);
          return BlocSignalBuilder<ScenariosCubit, ScenariosState>(
            builder: (context, scenarios) {
              final all = [...rows, ...ScenarioRows.of(context, scenarios)];
              return SuperListView.separated(
                controller: _scroll,
                listController: _list,
                padding: const .fromLTRB(
                  AppTokens.spaceMd,
                  AppTokens.spaceMd,
                  AppTokens.spaceMd,
                  AppTokens.space2xl,
                ),
                itemCount: all.length,
                separatorBuilder: (_, _) =>
                    const SizedBox(height: AppTokens.spaceMd),
                itemBuilder: (context, index) => all[index],
              );
            },
          );
        },
      ),
    );
  }
}
