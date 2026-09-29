import 'dart:async';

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
import 'package:docs_example/features/lab/widgets/lab_generator_bar.dart';
import 'package:docs_example/features/notes/views/note_detail_view.dart';
import 'package:docs_example/features/search/cubit/search_cubit.dart';
import 'package:docs_example/features/search/cubit/search_field_cubit.dart';
import 'package:docs_example/features/search/data/app_search.dart';
import 'package:docs_example/features/search/model/app_search_query.dart';
import 'package:docs_example/features/search/model/search_kind.dart';
import 'package:docs_example/features/search/views/search_item_sheet_view.dart';
import 'package:docs_example/features/search/widgets/search_hit_row.dart';
import 'package:docs_example/features/session/cubit/session_cubit.dart';
import 'package:docs_example/features/session/data/session.dart';
import 'package:docs_example/features/todos/views/todo_detail_view.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:search_engine/search_engine.dart';
import 'package:super_sliver_list/super_sliver_list.dart';
import 'package:zenrouter/zenrouter.dart';

/// `/app/search?q=&kinds=&scopes=&sort=&page=`: one search box over
/// everything on this device — the todos, the notes and the Search lab's
/// rows — a pinned tab of the demo's window.
///
/// The whole search is in the URL, decoded and encoded by
/// [AppSearchQuery], the defaults left out: typing, a kind's chip, a
/// channel's chip, the order and "Show more" write it through [setSearch] —
/// `updateQueries`, so the URL changes in place, without a new route or a
/// history entry per keystroke — and a shared link or a refresh shows the
/// same results, as many pages of them as before. The tab's cubit reads the
/// search from here and nowhere else.
final class SearchTab extends AppRoute
    with RequiresSignIn, DemoTab, RouteQueryParameters, RouteSeo {
  new({Map<String, String> queries = const {}})
    : queryNotifier = ValueNotifier(queries);

  /// A tab for [search], and nothing else in its query.
  factory withSearch(AppSearchQuery search) =>
      SearchTab(queries: search.applyToQueries(const {}));

  @override
  final ValueNotifier<Map<String, String>> queryNotifier;

  /// The search the URL describes.
  AppSearchQuery get search => AppSearchQuery.fromQueries(queries);

  /// Changes the search in place — the URL follows, the history does not
  /// grow. The only way the search changes.
  ///
  /// Only the tab on screen writes the address bar: a search changed while
  /// another tab or a sheet is on top — a channel that arrived and turned
  /// a typed tag into a chip — changes the tab, and never takes the reader
  /// to it.
  void setSearch(Coordinator coordinator, AppSearchQuery next) {
    final queries = next.applyToQueries(this.queries);
    if (identical(coordinator.activePath.activeRoute, this)) {
      updateQueries(coordinator, queries: queries);
    } else {
      this.queries = queries;
    }
  }

  @override
  DemoSection get section => DemoSection.search;

  /// `Search · Demo`, or what is searched for — re-titled as it is typed.
  @override
  String get title {
    final text = search.text.trim();
    return text.isEmpty
        ? 'Search · Demo'
        : 'Search: ${asDescription(text, max: 60)} · Demo';
  }

  @override
  String get description =>
      "Full-text search over the demo's todos, notes, articles, quotes and "
      "messages with search_engine, on the device's own database.";

  @override
  Uri toUri() => locationOf(queries);

  /// The URL of the search tab with [queries] — the lists in it written
  /// with bare commas (`kinds=todos,notes`): a query needs no escape for
  /// them, and a list reads better without one.
  static Uri locationOf(Map<String, String> queries) {
    final uri = appLocation(DemoRouteId.search, query: queries);
    return uri.hasQuery
        ? uri.replace(query: uri.query.replaceAll('%2C', ','))
        : uri;
  }

  @override
  Widget build(covariant AppCoordinator coordinator, BuildContext context) =>
      SearchTabView(tab: this);
}

/// The search over the signed-in user's index.
///
/// The index is FTS5 inside the same SQLite file, so it works offline and
/// keeps up by itself: a row that arrives through a pull from another
/// device shows up here without a refresh, and so does one the Search lab
/// wrote a moment ago. Every kind has its own index table, so a kind's chip
/// is not a filter over everything but a search of that kind alone.
///
/// The channels of the messages are chips too, built from what the index
/// holds rather than from a list in the app. A channel can also be typed:
/// `#destek sunucu` is the word "sunucu" in #destek — once a space follows
/// the tag it becomes a picked chip and leaves the field
/// ([SearchFieldCubit]).
final class SearchTabView extends StatelessWidget {
  const new({super.key, required this.tab});

  final SearchTab tab;

  /// Opens the row behind [hit]: a todo or a note in its tab, one of the
  /// lab's rows in a sheet over the search. Which is the app's decision —
  /// the index only knows the kind and the id.
  static Future<void> open(SearchHit hit) async {
    switch (hit.kind) {
      case 'todos':
        await DemoTabs.open(TodoDetailRoute(id: hit.id));
      case 'notes':
        await DemoTabs.open(NoteDetailRoute(id: hit.id));
      default:
        await DI.coordinator.push(
          SearchItemSheetRoute(kind: hit.kind, id: hit.id),
        );
    }
  }

  @override
  Widget build(BuildContext context) {
    final session = DeviceScope.of(context).session.value.session;
    if (session == null) return const SizedBox.shrink();
    return BlocSignalProvider<SearchCubit>(
      create: (_) =>
          SearchCubit(queries: tab.queryNotifier, search: session.search),
      child: Builder(
        builder: (context) => BlocSignalProvider<SearchFieldCubit>(
          create: (_) {
            final search = context.read<SearchCubit>();
            return SearchFieldCubit(
              queries: tab.queryNotifier,
              write: (next) => tab.setSearch(DI.coordinator, next),
              channels: () => search.value.channels,
            );
          },
          // A new list of channels: a tag typed before its channel was
          // known becomes a chip now.
          child: BlocSignalListener<SearchCubit, AppSearchState>(
            listenWhen: (previous, current) =>
                !listEquals(previous.channels, current.channels),
            listener: (context, _) =>
                context.read<SearchFieldCubit>().takeTags(),
            child: _SearchPage(tab: tab, session: session),
          ),
        ),
      ),
    );
  }
}

/// The controls, then what they found — built as it scrolls into view.
class _SearchPage extends StatelessWidget {
  const new({required this.tab, required this.session});

  final SearchTab tab;
  final Session session;

  @override
  Widget build(BuildContext context) =>
      BlocSignalBuilder<SearchCubit, AppSearchState>(
        builder: (context, state) {
          final entries = _entries(state);
          void showMore() {
            final results = state.results;
            if (results == null || state.loadingMore) return;
            tab.setSearch(
              DI.coordinator,
              state.query.copyWith(page: results.pages + 1),
            );
          }

          return CustomScrollView(
            slivers: [
              SliverPadding(
                padding: const .fromLTRB(
                  AppTokens.spaceMd,
                  AppTokens.spaceMd,
                  AppTokens.spaceMd,
                  AppTokens.spaceSm,
                ),
                // Chips that come with a kind, the lab's line, the status:
                // what changes height here slides the results down or up.
                sliver: SliverToBoxAdapter(
                  child: AppAnimatedBody(
                    child: _Controls(tab: tab, session: session, state: state),
                  ),
                ),
              ),
              if (entries.isEmpty)
                SliverFillRemaining(
                  hasScrollBody: false,
                  child: _Nothing(state: state),
                )
              else
                SliverPadding(
                  padding: const .fromLTRB(
                    AppTokens.spaceMd,
                    0,
                    AppTokens.spaceMd,
                    AppTokens.space2xl,
                  ),
                  sliver: SuperSliverList.builder(
                    itemCount: entries.length,
                    itemBuilder: (context, index) => switch (entries[index]) {
                      _GroupHead(:final group) => _GroupHeader(group: group),
                      _HitEntry(:final hit) => SearchHitRow(
                        key: ValueKey('${hit.kind}/${hit.id}'),
                        hit: hit,
                        onOpen: () => unawaited(SearchTabView.open(hit)),
                      ),
                      _MoreEntry() => _ShowMore(
                        loading: state.loadingMore,
                        onPressed: showMore,
                      ),
                    },
                  ),
                ),
            ],
          );
        },
      );

  /// The rows of the list: a head over each kind and a "Show more" under
  /// each kind with more when several kinds answer in order of relevance —
  /// what the engine's groups are for — else one flat list with one "Show
  /// more" at its end. None while there is nothing to list.
  static List<_Entry> _entries(AppSearchState state) {
    final results = state.results;
    if (state.error != null ||
        results == null ||
        results.query.text.trim().isEmpty ||
        results.tooShort ||
        results.isEmpty) {
      return const [];
    }
    final kinds = state.query.kinds;
    final grouped =
        (kinds == null || kinds.length > 1) &&
        results.query.sort == SearchSort.relevance;
    if (!grouped) {
      return [
        for (final hit in results.hits) _HitEntry(hit),
        if (results.hasMore) const _MoreEntry(),
      ];
    }
    return [
      for (final group in results.groups)
        if (group.hits.isNotEmpty) ...[
          _GroupHead(group),
          for (final hit in group.hits) _HitEntry(hit),
          if (group.hasMore) const _MoreEntry(),
        ],
    ];
  }
}

/// A row of the result list.
sealed class const _Entry();

/// The head of one kind's hits.
final class const _GroupHead(final SearchGroup group) extends _Entry;

/// One hit.
final class const _HitEntry(final SearchHit hit) extends _Entry;

/// The button that asks for the next page.
final class const _MoreEntry() extends _Entry;

/// The field, the kinds, the order, the channels and the line that says
/// what was found.
class _Controls extends StatelessWidget {
  const new({required this.tab, required this.session, required this.state});

  final SearchTab tab;
  final Session session;
  final AppSearchState state;

  void _set(AppSearchQuery next) => tab.setSearch(DI.coordinator, next);

  @override
  Widget build(BuildContext context) {
    final query = state.query;
    final kinds = query.kinds;
    // The channels the index knows, and a picked one it does not — so it
    // can be unpicked.
    final channels = [
      ...state.channels,
      ...[
        for (final scope in query.scopes)
          if (!state.channels.contains(scope)) scope,
      ]..sort(),
    ];
    return Column(
      crossAxisAlignment: .stretch,
      children: [
        const _SearchField(),
        const SizedBox(height: AppTokens.spaceSmPlus),
        Wrap(
          spacing: AppTokens.spaceSm,
          runSpacing: AppTokens.spaceSm,
          children: [
            ChoiceChip(
              avatar: const Icon(LucideIcons.layers),
              label: const Text('Everything'),
              selected: kinds == null,
              onSelected: (_) => _set(query.copyWith(everyKind: true)),
            ),
            for (final kind in SearchKind.values)
              ChoiceChip(
                avatar: Icon(kind.icon),
                label: Text(kind.label),
                selected: kinds?.contains(kind.id) ?? false,
                onSelected: (_) => _set(query.toggleKind(kind.id)),
              ),
          ],
        ),
        const SizedBox(height: AppTokens.spaceSmPlus),
        Wrap(
          spacing: AppTokens.spaceSm,
          runSpacing: AppTokens.spaceSm,
          crossAxisAlignment: .center,
          children: [
            SegmentedButton<SearchSort>(
              showSelectedIcon: false,
              segments: const [
                ButtonSegment(
                  value: SearchSort.relevance,
                  label: Text('Best match'),
                ),
                ButtonSegment(value: SearchSort.recency, label: Text('Newest')),
              ],
              selected: {query.sort},
              onSelectionChanged: (sort) =>
                  _set(query.copyWith(sort: sort.single)),
            ),
            // The channels the messages are in, as the index has them —
            // offered while the messages can answer at all.
            if (query.reachesScopes)
              for (final channel in channels)
                FilterChip(
                  label: Text('#$channel'),
                  selected: query.scopes.contains(channel),
                  onSelected: (_) => _set(query.toggleScope(channel)),
                ),
          ],
        ),
        // The lab's sizes sit here too: filling the index is only
        // interesting if a query can be typed straight afterwards, and the
        // difference felt.
        const SizedBox(height: AppTokens.spaceSmPlus),
        LabGeneratorBar(session: session, dense: true),
        const SizedBox(height: AppTokens.spaceMd),
        _Status(state: state),
      ],
    );
  }
}

/// The search field: its text is the URL's, what is typed goes to it.
class _SearchField extends StatelessWidget {
  const new();

  @override
  Widget build(BuildContext context) {
    final field = context.read<SearchFieldCubit>();
    return BlocSignalBuilder<SearchFieldCubit, String>(
      builder: (context, text) => TextField(
        controller: field.controller,
        autocorrect: false,
        textInputAction: TextInputAction.search,
        onSubmitted: (_) => field.submitted(),
        decoration: InputDecoration(
          hintText: 'Search everything on this device',
          prefixIcon: const Icon(LucideIcons.search),
          suffixIcon: text.isEmpty
              ? null
              : IconButton(
                  tooltip: 'Clear',
                  icon: const Icon(LucideIcons.x),
                  onPressed: field.clear,
                ),
        ),
      ),
    );
  }
}

/// The line between the controls and the results: how many, how long it
/// took, how many are on screen — or why there is nothing yet.
///
/// "Searching…" is a transient state ([AppSettled]): an answer that comes
/// within the design's delay replaces the last one's line with nothing
/// between, as a keystroke's does.
class _Status extends StatelessWidget {
  const new({required this.state});

  final AppSearchState state;

  static bool _searching(AppSearchState state) => state.searching;

  @override
  Widget build(BuildContext context) => AppSettled<AppSearchState>(
    value: state,
    isPending: _searching,
    builder: _line,
  );

  Widget _line(BuildContext context, AppSearchState state) {
    final colors = AppColors.of(context);
    final results = state.results;
    final String line;
    if (state.query.text.trim().isEmpty) {
      line = 'Type to search';
    } else if (state.error != null) {
      line = 'The search failed';
    } else if (results == null || state.searching) {
      line = 'Searching…';
    } else if (results.tooShort) {
      line = 'Type at least $minQueryLength characters';
    } else {
      final total = results.total;
      final failed = results.failedKinds.map(SearchKind.labelOf).toList();
      line =
          '${groupDigits(total)} ${total == 1 ? 'result' : 'results'} · '
          '${(results.took.inMicroseconds / 1000).toStringAsFixed(1)} ms'
          // What is on screen, because a limit that counts per kind means
          // "51,024 results", and twenty rows would otherwise look like a
          // bug.
          '${total == results.shown ? '' : ' · showing ${groupDigits(results.shown)}'}'
          // A kind whose index could not be read is not in the results:
          // saying nothing would make "no notes" look like an answer.
          '${failed.isEmpty ? '' : ' · ${failed.join(', ')} left out: their '
                    'index is being repaired'}';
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

/// The shortest word the index can match: a query whose words are all
/// shorter is not run at all — the engine says so with
/// `SearchResults.tooShort`, without touching the database.
int get minQueryLength => appSearchConfig.minQueryLength;

/// What the list shows when there is nothing to list.
///
/// A search on its way is a transient state ([AppPending]): what was there
/// stays through the design's delay — a keystroke's answer replaces it with
/// nothing between — and a search that lasts shows the loading stamp.
class _Nothing extends StatelessWidget {
  const new({required this.state});

  final AppSearchState state;

  @override
  Widget build(BuildContext context) => AppPending(
    pending: state.searching,
    label: 'Searching',
    builder: _nothing,
  );

  Widget _nothing(BuildContext context) {
    final results = state.results;
    final query = state.query;
    if (state.error case final error?) {
      return AppEmptyState.error(
        key: const ValueKey<Symbol>(#error),
        title: 'The search failed',
        message: '$error',
      );
    }
    if (query.text.trim().isEmpty) {
      return const AppEmptyState(
        key: ValueKey<Symbol>(#prompt),
        icon: LucideIcons.search,
        title: 'Search everything on this device',
        message:
            'Turkish letters fold both ways: "isik" finds "ışık", "igdir" '
            'finds "Iğdır", and a hit still shows the word as it was '
            'written. A channel can be typed: "#destek sunucu" looks for '
            '"sunucu" in the messages of #destek.',
      );
    }
    if (results == null) return const SizedBox.shrink();
    if (results.tooShort) {
      return AppEmptyState(
        key: const ValueKey<Symbol>(#short),
        icon: LucideIcons.textCursorInput,
        title: 'Keep typing',
        message:
            'The index is built from $minQueryLength-letter sequences and '
            'has nothing shorter to match.',
      );
    }
    return AppEmptyState(
      key: const ValueKey<Symbol>(#none),
      icon: LucideIcons.searchX,
      title: 'Nothing matches “${results.query.text.trim()}”',
      message: query.reachesScopes && query.scopes.isNotEmpty
          ? 'Only the messages in '
                '${[for (final scope in query.scopes) '#$scope'].join(', ')} '
                'are searched: unpick a channel to search everything.'
          : null,
    );
  }
}

/// The head of one kind's hits: its name, how many matched, and how many
/// of them are on screen.
class _GroupHeader extends StatelessWidget {
  const new({required this.group});

  final SearchGroup group;

  @override
  Widget build(BuildContext context) => AppSectionHeader(
    title: SearchKind.labelOf(group.kind),
    count: group.total,
    dense: true,
    trailing: group.hasMore
        ? Text(
            'showing ${groupDigits(group.hits.length)}',
            style: AppTypography.of(context).data
                .copyWith(color: AppColors.of(context).inkMuted),
          )
        : null,
  );
}

/// The button that asks for the page after the last one.
///
/// However many groups show it, it fetches the next page of every kind,
/// because that is what `SearchQuery.limit` means — a page is a page of
/// each kind — and it writes it to the URL: `page=2`. A page that takes
/// the design's delay shows its progress in the button, in place
/// ([AppPendingBuilder]); its words never change.
class _ShowMore extends StatelessWidget {
  const new({required this.loading, required this.onPressed});

  final bool loading;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const .symmetric(vertical: AppTokens.spaceSm),
    child: Align(
      alignment: AlignmentDirectional.centerStart,
      child: AppPendingBuilder(
        pending: loading,
        builder: (context, loading) => OutlinedButton.icon(
          onPressed: loading ? null : onPressed,
          icon: AppButtonProgress(
            busy: loading,
            child: const Icon(LucideIcons.chevronsDown),
          ),
          label: const Text('Show more'),
        ),
      ),
    ),
  );
}
