import 'dart:async';
import 'dart:math' as math;

import 'package:bloc_signals_flutter/bloc_signals_flutter.dart';
import 'package:docs_example/config/di.dart';
import 'package:docs_example/config/router/app_route.dart';
import 'package:docs_example/config/router/coordinator.dart';
import 'package:docs_example/config/router/module.dart';
import 'package:docs_example/config/router/route_seo.dart';
import 'package:docs_example/design/design.dart';
import 'package:docs_example/features/logs/cubit/log_facets_cubit.dart';
import 'package:docs_example/features/logs/cubit/logs_cubit.dart';
import 'package:docs_example/features/logs/cubit/logs_field_cubit.dart';
import 'package:docs_example/features/logs/data/log_store.dart';
import 'package:docs_example/features/logs/model/logs_query.dart';
import 'package:docs_example/features/logs/views/clear_logs_dialog_view.dart';
import 'package:docs_example/features/logs/views/log_entry_sheet_view.dart';
import 'package:docs_example/features/logs/views/logs_download_sheet_view.dart';
import 'package:docs_example/features/logs/views/logs_filters_sheet_view.dart';
import 'package:docs_example/features/logs/views/logs_layout.dart';
import 'package:docs_example/features/search/widgets/search_shortcuts.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';
import 'package:super_sliver_list/super_sliver_list.dart';
import 'package:zenrouter/zenrouter.dart';

// The section's layout route is in the main bundle — the site's sections
// name it — and the log's sheets name it from here.
export 'package:docs_example/features/logs/views/logs_layout.dart'
    show LogsLayout;

/// `/logs?q=&levels=&types=&since=&order=&page=`: the app's log — every
/// line talker wrote, kept in the device's database and searched with the
/// device's search engine. ire's `BookSearchRoute with
/// RouteQueryParameters`: the whole view is in the URL ([LogsQuery]), so a
/// refresh or a shared link shows the same lines.
///
/// Typing and the type chips write the URL through [setLogs] —
/// `updateQueries`, in place, no history entry per keystroke. The levels,
/// how far back and the order are set in the filters sheet over the page
/// (`/logs/filters`, [LogsFiltersSheetRoute]), which edits the same queries
/// through [showBeneath]. `/` focuses the page's search field while the
/// page is on screen ([PageSearchField]).
final class LogsRoute extends AppRoute
    with RouteQueryParameters, PageSearchField, RouteSeo {
  new({Map<String, String> queries = const {}})
    : queryNotifier = ValueNotifier(queries);

  /// A route for [query], and nothing else in its URL.
  factory withQuery(LogsQuery query) =>
      LogsRoute(queries: query.applyToQueries(const {}));

  @override
  final ValueNotifier<Map<String, String>> queryNotifier;

  bool _discarded = false;
  FocusNode? _field;

  /// What the URL asks for.
  LogsQuery get logs => LogsQuery.fromQueries(queries);

  /// Changes what is shown in place — the URL follows, the history does
  /// not grow. A route on its way out writes nothing.
  void setLogs(Coordinator coordinator, LogsQuery next) {
    if (_discarded) return;
    updateQueries(coordinator, queries: next.applyToQueries(queries));
  }

  /// What the filters sheet over this page writes ([LogsFiltersSheetRoute]):
  /// [next] is shown at once, beneath the sheet. The URL is the sheet's to
  /// write while it is on screen — `updateQueries` from here would navigate
  /// back to this page, and close the sheet. A route on its way out shows
  /// nothing.
  void showBeneath(LogsQuery next) {
    if (_discarded) return;
    queryNotifier.value = next.applyToQueries(queries);
  }

  /// The page's search field hands its focus here while it is built.
  void attachField(FocusNode focus) => _field = focus;

  /// …and takes it back when it goes.
  void detachField(FocusNode focus) {
    if (identical(_field, focus)) _field = null;
  }

  @override
  void focusSearch() => _field?.requestFocus();

  @override
  void onDiscard() {
    _discarded = true;
    super.onDiscard();
  }

  @override
  Type? get layout => LogsLayout;

  @override
  Uri toUri() => appLocation(LogsRouteId.logs, query: queries);

  /// What the log is — the page's own words under its title.
  static const summary =
      'Every line talker wrote on this device, kept in its database and '
      'searched with search_engine — the engine the docs are searched with.';

  @override
  String get title => 'Log';

  @override
  String get description => summary;

  @override
  Widget build(covariant AppCoordinator coordinator, BuildContext context) =>
      LogsView(route: this);
}

/// `/logs`: what talker's own screen offered, on the app's own packages —
/// the lines in a drift table, searched and filtered by `search_engine`.
///
/// On top, the page's own masthead: how many lines of each level the log
/// keeps, and the actions — follow or pause the list, copy it, save it,
/// empty the log. Then the search field (`#error #sync` name a level and a
/// type) with the filter button at its end — the levels, how far back and
/// the order, in a sheet (`/logs/filters`), with a count of those that are
/// on — and under it only the types, as chips with their counts. Then the
/// lines, newest first — the level stamped, the time, the type, the head of
/// the message, the words the search found marked — as long as the log is
/// written, until it is paused. A line opens as a sheet (`/logs/:id`) with
/// all of its text.
final class LogsView extends StatelessWidget {
  const new({super.key, required this.route});

  final LogsRoute route;

  @override
  Widget build(BuildContext context) {
    final store = DI.logs;
    return MultiBlocSignalProvider(
      providers: [
        BlocSignalProvider<LogsCubit>(
          create: (_) => LogsCubit(queries: route.queryNotifier, store: store),
        ),
        BlocSignalProvider<LogFacetsCubit>(
          create: (_) =>
              LogFacetsCubit(store: store, engine: store.search.engine),
        ),
        BlocSignalProvider<LogsFieldCubit>(
          create: (_) => LogsFieldCubit(
            queries: route.queryNotifier,
            write: (next) => route.setLogs(DI.coordinator, next),
            attach: route.attachField,
            detach: route.detachField,
          ),
        ),
      ],
      child: _LogsPage(route: route),
    );
  }
}

class _LogsPage extends StatelessWidget {
  const new({required this.route});

  final LogsRoute route;

  @override
  Widget build(BuildContext context) => BlocSignalBuilder<LogsCubit, LogsState>(
    builder: (context, state) {
      final gutter = AppWindowSize.of(context) == AppWindowSize.compact
          ? AppTokens.spaceMd
          : AppTokens.spaceXl;
      final lines = state.lines;
      return CustomScrollView(
        slivers: [
          SliverPadding(
            padding: .fromLTRB(
              gutter,
              AppTokens.spaceLg,
              gutter,
              AppTokens.spaceSm,
            ),
            sliver: SliverToBoxAdapter(
              child: _Head(route: route, state: state),
            ),
          ),
          if (lines.isEmpty)
            SliverFillRemaining(
              hasScrollBody: false,
              child: _Nothing(state: state),
            )
          else
            SliverPadding(
              padding: .symmetric(horizontal: gutter - AppTokens.spaceMd),
              sliver: SuperSliverList.builder(
                itemCount: lines.length,
                // A line keeps its row as lines arrive above it — the live
                // log grows while a line's sheet is open — and with it the
                // focus a click gave it, which closing the sheet gives
                // back (QA round 4, N18).
                findChildIndexCallback: (key) => switch (key) {
                  ValueKey<String>(:final value) => _indexOf(
                    lines,
                    (line) => line.entry.id == value,
                  ),
                  _ => null,
                },
                itemBuilder: (context, index) {
                  final line = lines[index];
                  return _LogRow(
                    key: ValueKey(line.entry.id),
                    line: line,
                    onOpen: () => unawaited(
                      DI.coordinator.push(
                        LogEntrySheetRoute.over(route, id: line.entry.id),
                      ),
                    ),
                  );
                },
              ),
            ),
          if (state.hasMore)
            SliverToBoxAdapter(
              child: Padding(
                padding: const .only(top: AppTokens.spaceMd),
                child: Center(
                  child: OutlinedButton.icon(
                    onPressed: () => route.setLogs(
                      DI.coordinator,
                      state.query.copyWith(page: state.query.page + 1),
                    ),
                    icon: const Icon(LucideIcons.history),
                    label: const Text('Show ${LogsQuery.pageSize} older lines'),
                  ),
                ),
              ),
            ),
          const SliverToBoxAdapter(child: SizedBox(height: AppTokens.space2xl)),
        ],
      );
    },
  );
}

/// The top of the page: the counts and the actions, the search with its
/// filter button, the types, and what is shown.
class _Head extends StatelessWidget {
  const new({required this.route, required this.state});

  final LogsRoute route;
  final LogsState state;

  @override
  Widget build(BuildContext context) =>
      BlocSignalBuilder<LogFacetsCubit, LogFacets>(
        builder: (context, facets) => Column(
          crossAxisAlignment: .stretch,
          children: [
            const AppSectionHeader(
              eyebrow: 'Log',
              title: 'What the app did',
              subtitle: LogsRoute.summary,
            ),
            const SizedBox(height: AppTokens.spaceSm),
            Row(
              children: [
                Expanded(child: _LevelCounts(facets: facets)),
                const SizedBox(width: AppTokens.spaceSm),
                _Actions(route: route, state: state),
              ],
            ),
            const SizedBox(height: AppTokens.spaceSm),
            LayoutBuilder(
              builder: (context, constraints) => Align(
                alignment: AlignmentDirectional.centerStart,
                child: SizedBox(
                  width: math.min(constraints.maxWidth, 420),
                  child: _Field(
                    route: route,
                    changed: LogsFiltersSheetRoute.changed(state.query),
                  ),
                ),
              ),
            ),
            const SizedBox(height: AppTokens.spaceSm),
            _TypeChips(route: route, query: state.query, facets: facets),
            const SizedBox(height: AppTokens.spaceSm),
            _Summary(state: state, kept: facets.total),
          ],
        ),
      );
}

/// How many lines of each level the log keeps — the errors first: the
/// page's own masthead.
class _LevelCounts extends StatelessWidget {
  const new({required this.facets});

  final LogFacets facets;

  @override
  Widget build(BuildContext context) {
    final levels = facets.levels;
    if (levels.isEmpty) return const SizedBox.shrink();
    return Semantics(
      label: [
        for (final level in levels)
          '${groupDigits(facets.countOfLevel(level))} $level',
      ].join(', '),
      excludeSemantics: true,
      child: Wrap(
        spacing: AppTokens.spaceXs,
        runSpacing: AppTokens.spaceXs,
        children: [
          for (final level in levels)
            AppStamp(
              '${groupDigits(facets.countOfLevel(level))} $level',
              tone: toneOfLevel(level),
            ),
        ],
      ),
    );
  }
}

/// What can be done with the lines: follow or pause them, copy them, save
/// them, empty the log.
class _Actions extends StatelessWidget {
  const new({required this.route, required this.state});

  final LogsRoute route;
  final LogsState state;

  /// The format picker, a sheet route over the log; a pick saves the lines
  /// on screen, closing it saves nothing.
  static Future<void> _download(LogsCubit cubit, LogsRoute route) async {
    final format = await DI.coordinator.push<LogsFormat>(
      LogsDownloadSheetRoute.over(route),
    );
    if (format != null) await cubit.export(format);
  }

  @override
  Widget build(BuildContext context) {
    final cubit = context.read<LogsCubit>();
    return Row(
      mainAxisSize: .min,
      children: [
        AppIconButton(
          tooltip: state.paused
              ? 'Paused — follow the log again'
              : 'Live — pause the list',
          icon: Icon(state.paused ? LucideIcons.play : LucideIcons.pause),
          onPressed: state.paused ? cubit.resume : cubit.pause,
        ),
        AppIconButton(
          tooltip: 'Copy these lines',
          icon: const Icon(LucideIcons.copy),
          onPressed: () => unawaited(cubit.copyAll()),
        ),
        AppIconButton(
          tooltip: 'Download these lines',
          icon: const Icon(LucideIcons.download),
          onPressed: () => unawaited(_download(cubit, route)),
        ),
        AppIconButton(
          tooltip: 'Clear the log',
          icon: const Icon(LucideIcons.trash2),
          onPressed: () =>
              unawaited(DI.coordinator.push(ClearLogsDialogRoute.over(route))),
        ),
      ],
    );
  }
}

/// The search field: `/` gives it the focus, Esc clears it. At its end the
/// filter button opens the filters sheet over the page, with a count of
/// the filters that are on.
class _Field extends StatelessWidget {
  const new({required this.route, required this.changed});

  final LogsRoute route;

  /// How many of the sheet's filters are not their defaults.
  final int changed;

  @override
  Widget build(BuildContext context) {
    final field = context.read<LogsFieldCubit>();
    final filters = AppIconButton(
      key: const ValueKey('logs filters'),
      tooltip: changed == 0
          ? 'Filter the log — level, time, order'
          : 'Filter the log — $changed on',
      icon: AppIconBadge(
        count: changed,
        child: const Icon(LucideIcons.listFilter),
      ),
      onPressed: () =>
          unawaited(DI.coordinator.push(LogsFiltersSheetRoute.over(route))),
    );
    return BlocSignalBuilder<LogsFieldCubit, String>(
      builder: (context, text) => CallbackShortcuts(
        bindings: {
          const SingleActivator(LogicalKeyboardKey.escape): field.escape,
        },
        child: TextField(
          autofillHints: null,
          controller: field.controller,
          focusNode: field.focusNode,
          onChanged: field.typed,
          textInputAction: TextInputAction.search,
          decoration: InputDecoration(
            hintText: 'Search the log — #error #sync narrow it',
            prefixIcon: const Icon(LucideIcons.search),
            suffixIcon: Row(
              mainAxisSize: .min,
              children: [
                if (text.isNotEmpty)
                  AppIconButton(
                    tooltip: 'Clear the search',
                    icon: const Icon(LucideIcons.x),
                    onPressed: field.escape,
                  ),
                filters,
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Under the search, the types — each with how many lines it has, from the
/// search index's scopes — in a row that scrolls sideways on a narrow
/// window: the one filter that stays on the page.
class _TypeChips extends StatelessWidget {
  const new({required this.route, required this.query, required this.facets});

  final LogsRoute route;
  final LogsQuery query;
  final LogFacets facets;

  @override
  Widget build(BuildContext context) {
    // A picked chip stays, whether or not the log still has its lines: it
    // is how the filter is taken off again.
    final types = {...facets.types, ...query.types}.toList()..sort();
    if (types.isEmpty) return const SizedBox.shrink();
    final typo = AppTypography.of(context);
    return Row(
      children: [
        SizedBox(
          width: 56,
          child: Text(
            'TYPE',
            style: typo.eyebrow.copyWith(color: AppColors.of(context).inkMuted),
          ),
        ),
        Expanded(
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: const .only(
              right: AppTokens.shadowSm,
              bottom: AppTokens.shadowSm,
            ),
            child: Row(
              children: [
                for (final type in types)
                  Padding(
                    padding: const .only(right: AppTokens.spaceSm),
                    child: FilterChip(
                      key: ValueKey('type $type'),
                      label: Text.rich(
                        TextSpan(
                          text: type,
                          children: [
                            TextSpan(
                              text:
                                  '  ${groupDigits(facets.countOfType(type))}',
                              style: typo.data,
                            ),
                          ],
                        ),
                      ),
                      showCheckmark: false,
                      selected: query.types.contains(type),
                      onSelected: (_) =>
                          route.setLogs(DI.coordinator, query.toggleType(type)),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

/// Whether [state] waits for an answer with nothing to show meanwhile:
/// what says "Reading the log…" or "Searching…".
bool _reading(LogsState state) =>
    state.error == null && !state.answered && state.lines.isEmpty;

/// What is shown, said again to a screen reader whenever it changes.
///
/// "Reading the log…" and "Searching…" are transient ([AppSettled]): an
/// answer that comes within the design's delay — a keystroke's, the time
/// window's next read — replaces the last line with nothing between.
class _Summary extends StatelessWidget {
  const new({required this.state, required this.kept});

  final LogsState state;
  final int kept;

  @override
  Widget build(BuildContext context) =>
      AppSettled<LogsState>(value: state, isPending: _reading, builder: _line);

  Widget _line(BuildContext context, LogsState state) {
    final colors = AppColors.of(context);
    final shown = state.lines.length;
    final total =
        '${groupDigits(state.total)}${state.totalIsAtLeast ? '+' : ''}';
    final searching = state.query.text.trim().isNotEmpty;
    final String line;
    if (state.error != null) {
      line = 'The log could not be read: ${state.error}';
    } else if (!state.answered && shown == 0) {
      line = searching ? 'Searching…' : 'Reading the log…';
    } else if (state.tooShort) {
      line = 'Keep typing: a search needs three letters.';
    } else {
      final what = searching
          ? '$total ${state.total == 1 ? 'match' : 'matches'}'
          : '$total ${state.total == 1 ? 'line' : 'lines'}';
      final of = state.query.isFiltered || searching
          ? ' of ${groupDigits(kept)} kept'
          : '';
      final showing = shown < state.total ? ' · showing $shown' : '';
      line = '$what$of$showing · ${state.paused ? 'paused' : 'live'}';
    }
    return Semantics(
      liveRegion: true,
      child: Text(
        line,
        style: AppTypography.of(context).data.copyWith(color: colors.ink),
      ),
    );
  }
}

/// The list's place when it has no line: why.
///
/// A read on its way is a transient state ([AppPending]): what was said
/// stays through the design's delay, and a read that lasts shows the
/// loading stamp.
class _Nothing extends StatelessWidget {
  const new({required this.state});

  final LogsState state;

  @override
  Widget build(BuildContext context) => AppPending(
    pending: _reading(state),
    label: state.query.text.trim().isEmpty ? 'Reading the log' : 'Searching',
    builder: _nothing,
  );

  Widget _nothing(BuildContext context) {
    if (state.error != null) {
      return AppEmptyState.error(
        key: const ValueKey<Symbol>(#error),
        title: 'The log could not be read',
        message: '${state.error}',
      );
    }
    final searching = state.query.text.trim().isNotEmpty;
    return AppEmptyState(
      key: const ValueKey<Symbol>(#empty),
      icon: searching ? LucideIcons.fileSearch : LucideIcons.scrollText,
      title: searching
          ? 'Nothing found for “${state.query.text.trim()}”'
          : 'No line to show',
      message: state.query.isFiltered || searching
          ? 'Try fewer words, other chips, or a longer time.'
          : 'The log is empty. Everything the app does from now on is '
                'written here.',
    );
  }
}

/// A line of the log: its level stamped, its time and type, the head of
/// its message — marked where the search found it.
class _LogRow extends StatelessWidget {
  const new({super.key, required this.line, required this.onOpen});

  final LogLine line;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    final data = AppTypography.of(context).data;
    final entry = line.entry;
    final head = line.head;
    return AppListRow(
      dense: true,
      onTap: onOpen,
      leading: SizedBox(
        width: 84,
        child: Align(
          alignment: AlignmentDirectional.topStart,
          child: AppStamp(entry.level, tone: toneOfLevel(entry.level)),
        ),
      ),
      title: head == null
          ? Text(LogStore.headOf(entry.message))
          : AppSearchMark(segments: head),
      titleMaxLines: 3,
      subtitle: Text.rich(
        TextSpan(
          children: [
            TextSpan(
              text: '${logTime(entry.time)} · ${entry.type}',
              style: data.copyWith(color: colors.inkMuted),
            ),
            if (line.snippet.isNotEmpty) ...[
              const TextSpan(text: '\n'),
              AppSearchMark.span(context, line.snippet),
            ],
          ],
        ),
      ),
      subtitleMaxLines: 3,
    );
  }
}

/// A level's tone: errors are negative, warnings a caution, information
/// info, and the rest neutral.
AppTone toneOfLevel(String level) => switch (level) {
  'critical' || 'error' => AppTone.negative,
  'warning' => AppTone.caution,
  'info' => AppTone.info,
  _ => AppTone.neutral,
};

/// When a line was written: the time to the millisecond, and the day when
/// it was not today.
String logTime(DateTime time, {DateTime? now}) {
  String two(int value) => value.toString().padLeft(2, '0');
  final today = now ?? DateTime.now();
  final clock =
      '${two(time.hour)}:${two(time.minute)}:${two(time.second)}'
      '.${time.millisecond.toString().padLeft(3, '0')}';
  final sameDay =
      time.year == today.year &&
      time.month == today.month &&
      time.day == today.day;
  return sameDay
      ? clock
      : '${time.year}-${two(time.month)}-${two(time.day)} $clock';
}

/// Where the first of [items] that [matches] is, or `null`.
int? _indexOf<T>(List<T> items, bool Function(T) matches) {
  final index = items.indexWhere(matches);
  return index < 0 ? null : index;
}
