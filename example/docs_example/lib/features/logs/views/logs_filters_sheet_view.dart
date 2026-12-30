import 'dart:async';

import 'package:bloc_signals_flutter/bloc_signals_flutter.dart';
import 'package:docs_example/config/di.dart';
import 'package:docs_example/config/router/app_route.dart';
import 'package:docs_example/config/router/coordinator.dart';
import 'package:docs_example/config/router/module.dart';
import 'package:docs_example/config/router/stacked_route.dart';
import 'package:docs_example/design/design.dart';
import 'package:docs_example/features/logs/cubit/log_facets_cubit.dart';
import 'package:docs_example/features/logs/model/logs_query.dart';
import 'package:docs_example/features/logs/views/logs_view.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';
import 'package:zenrouter/zenrouter.dart';

/// `/logs/filters?levels=&since=&order=…`: what the log shows beyond its
/// search and its types — the levels, how far back, the order — as a sheet
/// over the log, opened from the filter button in the log's search field.
///
/// It edits the log's own queries — ire's sheet → parent: its URL carries
/// every query of the log beneath it, and a pick is written through the
/// log's route ([LogsRoute.showBeneath]) and into the sheet's URL, in
/// place. Opened from its URL — a refresh, a shared link, the browser's
/// forward — it brings the log with those queries beneath it
/// ([StackedRoute]); closed, it leaves the log's URL, with them.
///
/// **Live, not on Apply.** Everything else on the log applies as it is
/// typed or picked — the search field, the type chips — and the list stays
/// in sight beneath the sheet, so a pick shows what it does at once. And
/// with one set of queries there is no draft to disagree with the page: a
/// refresh of the sheet shows exactly the list that was under it. Back and
/// Done keep what was picked; Reset puts the defaults back.
final class LogsFiltersSheetRoute extends AppRoute
    with StackedRoute, RouteSheet, RouteQueryParameters {
  new({Map<String, String> queries = const {}})
    : queryNotifier = ValueNotifier(queries);

  /// Over the log [page]: the page's queries, as its URL says them.
  factory over(LogsRoute page) => LogsFiltersSheetRoute(queries: page.queries);

  @override
  final ValueNotifier<Map<String, String>> queryNotifier;

  bool _discarded = false;

  /// How many of the sheet's filters are not their defaults — the levels,
  /// how far back, the order: the count on the filter button. The search
  /// and the types are the page's own.
  static int changed(LogsQuery query) => [
    query.levels.isNotEmpty,
    query.since != LogsSince.all,
    query.order != LogsOrder.newest,
  ].where((on) => on).length;

  /// [query] with the sheet's filters back to their defaults.
  static LogsQuery reset(LogsQuery query) => query.copyWith(
    levels: const {},
    since: LogsSince.all,
    order: LogsOrder.newest,
    page: 1,
  );

  @override
  String get sheetName => 'LogsFiltersSheet';

  /// The log beneath the sheet when it is opened from its URL: the log with
  /// the sheet's queries.
  @override
  AppRoute get parent => LogsRoute(queries: queries);

  /// What the log shows, as the sheet's URL says it.
  LogsQuery get logs => LogsQuery.fromQueries(queries);

  /// The log the sheet lies over: the log on the sheet's own stack.
  LogsRoute? get _page => stackPath?.stack.whereType<LogsRoute>().lastOrNull;

  /// A pick: written through the log beneath — its list follows at once —
  /// and into the sheet's URL, in place. A sheet on its way out writes
  /// nothing.
  void setLogs(Coordinator coordinator, LogsQuery next) {
    if (_discarded) return;
    _page?.showBeneath(next);
    updateQueries(coordinator, queries: next.applyToQueries(queries));
  }

  @override
  void onDiscard() {
    _discarded = true;
    super.onDiscard();
  }

  @override
  Uri toUri() => appLocation(LogsRouteId.filters, query: queries);

  @override
  Widget build(covariant AppCoordinator coordinator, BuildContext context) =>
      LogsFiltersSheetView(route: this);
}

/// "Filter the log": the levels with how many lines each has, how far
/// back, the order — every pick written at once
/// ([LogsFiltersSheetRoute.setLogs]); Reset and Done.
///
/// Each part reads its own facet of the route's queries through
/// `route.selectorBuilder`, and rebuilds only when that value changes: a
/// level chip its being picked, the time its choice, the order its own.
final class LogsFiltersSheetView extends StatelessWidget {
  const new({super.key, required this.route});

  final LogsFiltersSheetRoute route;

  void _write(LogsQuery Function(LogsQuery query) change) =>
      route.setLogs(DI.coordinator, change(route.logs));

  @override
  Widget build(BuildContext context) => BlocSignalProvider<LogFacetsCubit>(
    create: (_) =>
        LogFacetsCubit(store: DI.logs, engine: DI.logs.search.engine),
    child: AppSheetLayout(
      title: 'Filter the log',
      subtitle: 'The list beneath follows each pick.',
      body: Column(
        crossAxisAlignment: .stretch,
        children: [
          _Group(
            label: 'Level',
            child: BlocSignalBuilder<LogFacetsCubit, LogFacets>(
              builder: (context, facets) => Wrap(
                spacing: AppTokens.spaceSm,
                runSpacing: AppTokens.spaceSm,
                children: [
                  // Every level, with or without lines: a picked one stays
                  // where it was, and the chips do not move as lines come.
                  for (final level in {
                    for (final level in logLevels) level.name,
                    ...facets.levels,
                  })
                    KeyedSubtree(
                      key: ObjectKey(level),
                      child: route.selectorBuilder<bool>(
                        selector: (queries) =>
                            LogsQuery.fromQueries(queries).levels
                                .contains(level),
                        builder: (context, picked) => FilterChip(
                          key: ValueKey('level $level'),
                          label: _Counted(level, facets.countOfLevel(level)),
                          showCheckmark: false,
                          selected: picked,
                          onSelected: (_) =>
                              _write((query) => query.toggleLevel(level)),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
          const SizedBox(height: AppTokens.spaceMd),
          _Group(
            label: 'Since',
            child: route.selectorBuilder<LogsSince>(
              selector: (queries) => LogsQuery.fromQueries(queries).since,
              builder: (context, picked) => Wrap(
                spacing: AppTokens.spaceSm,
                runSpacing: AppTokens.spaceSm,
                children: [
                  for (final since in LogsSince.values)
                    ChoiceChip(
                      key: ValueKey('since ${since.code}'),
                      label: Text(since.label),
                      showCheckmark: false,
                      selected: picked == since,
                      onSelected: (_) => _write(
                        (query) => query.copyWith(since: since, page: 1),
                      ),
                    ),
                ],
              ),
            ),
          ),
          const SizedBox(height: AppTokens.spaceMd),
          _Group(
            label: 'Order',
            child: Align(
              alignment: AlignmentDirectional.centerStart,
              child: route.selectorBuilder<LogsOrder>(
                selector: (queries) => LogsQuery.fromQueries(queries).order,
                builder: (context, picked) => SegmentedButton<LogsOrder>(
                  key: const ValueKey('order'),
                  showSelectedIcon: false,
                  segments: const [
                    ButtonSegment(
                      value: LogsOrder.newest,
                      icon: Icon(LucideIcons.arrowDownWideNarrow),
                      label: Text('Newest first'),
                    ),
                    ButtonSegment(
                      value: LogsOrder.oldest,
                      icon: Icon(LucideIcons.arrowUpNarrowWide),
                      label: Text('As written'),
                    ),
                  ],
                  selected: {picked},
                  onSelectionChanged: (order) =>
                      _write((query) => query.copyWith(order: order.first)),
                ),
              ),
            ),
          ),
        ],
      ),
      actions: [
        route.selectorBuilder<int>(
          selector: (queries) =>
              LogsFiltersSheetRoute.changed(LogsQuery.fromQueries(queries)),
          builder: (context, changed) => TextButton(
            onPressed: changed == 0
                ? null
                : () => _write(LogsFiltersSheetRoute.reset),
            child: const Text('Reset'),
          ),
        ),
        FilledButton(
          onPressed: () => unawaited(DI.coordinator.pop()),
          child: const Text('Done'),
        ),
      ],
    ),
  );
}

/// A choice and how many lines it has, the count in `data` style.
class _Counted extends StatelessWidget {
  const new(this.name, this.count);

  final String name;
  final int count;

  @override
  Widget build(BuildContext context) => Text.rich(
    TextSpan(
      text: name,
      children: [
        TextSpan(
          text: '  ${groupDigits(count)}',
          style: AppTypography.of(context).data,
        ),
      ],
    ),
  );
}

/// A group of the sheet: its name as an eyebrow, then its choices.
class _Group extends StatelessWidget {
  const new({required this.label, required this.child});

  final String label;
  final Widget child;

  @override
  Widget build(BuildContext context) => Semantics(
    container: true,
    label: label,
    child: Column(
      crossAxisAlignment: .stretch,
      children: [
        Text(
          label.toUpperCase(),
          style: AppTypography.of(context).eyebrow
              .copyWith(color: AppColors.of(context).inkMuted),
        ),
        const SizedBox(height: AppTokens.spaceSm),
        child,
      ],
    ),
  );
}
