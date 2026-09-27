import 'dart:async';

import 'package:bloc_signals_flutter/bloc_signals_flutter.dart';
import 'package:docs_example/config/di.dart';
import 'package:docs_example/config/router/app_route.dart';
import 'package:docs_example/config/router/coordinator.dart';
import 'package:docs_example/config/router/module.dart';
import 'package:docs_example/design/design.dart';
import 'package:docs_example/features/docs/cubit/docs_index.dart';
import 'package:docs_example/features/docs/cubit/docs_search_cubit.dart';
import 'package:docs_example/features/docs/model/docs_search_query.dart';
import 'package:docs_example/features/docs/views/docs_page_view.dart';
import 'package:docs_example/features/docs/views/docs_view.dart';
import 'package:docs_example/features/docs/widgets/docs_sidebar.dart';
import 'package:flutter/material.dart';
import 'package:search_engine/search_engine.dart';
import 'package:super_sliver_list/super_sliver_list.dart';
import 'package:zenrouter/zenrouter.dart';

/// `/docs/search?q=&sort=`: the documentation's full-text search — ire's
/// `BookSearchRoute with RouteQueryParameters`.
///
/// The whole search is in the URL, decoded and encoded by
/// [DocsSearchQuery]: typing and picking a sort write it through
/// [setSearch] — `updateQueries`, so the URL changes in place, without a new
/// route or a history entry per keystroke — and a shared link or a refresh
/// shows the same results. The page's cubit reads the search from here and
/// nowhere else; nothing reads it back from the cubit.
final class DocsSearchRoute extends AppRoute with RouteQueryParameters {
  new({Map<String, String> queries = const {}})
    : queryNotifier = ValueNotifier(queries);

  /// A route for [search], and nothing else in its query.
  factory withSearch(DocsSearchQuery search) =>
      DocsSearchRoute(queries: search.applyToQueries(const {}));

  @override
  final ValueNotifier<Map<String, String>> queryNotifier;

  /// The search the URL describes.
  DocsSearchQuery get search => DocsSearchQuery.fromQueries(queries);

  /// Changes the search in place — the URL follows, the history does not
  /// grow. The only way the search changes.
  void setSearch(Coordinator coordinator, DocsSearchQuery next) =>
      updateQueries(coordinator, queries: next.applyToQueries(queries));

  /// The search route on screen, for a widget that does not own it — ire's
  /// `resolveFilterRoute`. The search is never a layout, so the active
  /// path's top route is the only place to look. [coordinator] is the app's
  /// unless a test hands in another.
  static DocsSearchRoute? resolveFilterRoute([CoordinatorCore? coordinator]) =>
      switch ((coordinator ?? DI.coordinator).activePath.activeRoute) {
        final DocsSearchRoute route => route,
        _ => null,
      };

  @override
  Type? get layout => DocsLayout;

  @override
  Uri toUri() => appLocation(DocsRouteId.search, query: queries);

  @override
  Widget build(covariant AppCoordinator coordinator, BuildContext context) =>
      DocsSearchView(route: this);
}

/// `/docs/search?q=&sort=`: what the search found.
///
/// What is searched for is in the URL; this view shows the answer, lets the
/// reader pick the order, and opens a hit at the heading it was found
/// under. Where the sidebar — and its field — is not shown, the view has the
/// docs' search field at its top.
final class DocsSearchView extends StatelessWidget {
  const new({super.key, required this.route});

  final DocsSearchRoute route;

  @override
  Widget build(BuildContext context) => BlocSignalProvider<DocsSearchCubit>(
    create: (_) => DocsSearchCubit(
      queries: route.queryNotifier,
      index: DI.docsIndex,
      library: DI.docs,
    ),
    child: BlocSignalBuilder<DocsSearchCubit, DocsSearchState>(
      builder: (context, state) {
        // The head of the page; the hits follow it, each built when it
        // scrolls into view.
        final head = <Widget>[
          if (!AppDocsColumns.of(context).showsSidebar)
            Padding(
              padding: const .only(bottom: AppTokens.spaceMd),
              child: DocsSearchField(autofocus: route.search.text.isEmpty),
            ),
          const AppSectionHeader(eyebrow: 'Docs', title: 'Search'),
          const SizedBox(height: AppTokens.spaceSm),
          _Summary(state: state),
          const SizedBox(height: AppTokens.spaceSm),
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: route.selectorBuilder<SearchSort>(
              selector: (queries) => DocsSearchQuery.fromQueries(queries).sort,
              builder: (context, sort) => SegmentedButton<SearchSort>(
                showSelectedIcon: false,
                segments: const [
                  ButtonSegment(
                    value: SearchSort.relevance,
                    label: Text('Best match'),
                  ),
                  ButtonSegment(
                    value: SearchSort.recency,
                    label: Text('Newest first'),
                  ),
                ],
                selected: {sort},
                onSelectionChanged: (choice) => route.setSearch(
                  DI.coordinator,
                  route.search.copyWith(sort: choice.single),
                ),
              ),
            ),
          ),
          const SizedBox(height: AppTokens.spaceMd),
        ];
        final hits = state.hits;
        return SuperListView.builder(
          padding: const .fromLTRB(
            AppTokens.spaceXl,
            AppTokens.spaceLg,
            AppTokens.spaceXl,
            AppTokens.space2xl,
          ),
          itemCount: head.length + hits.length,
          itemBuilder: (context, index) {
            if (index < head.length) return head[index];
            final hit = hits[index - head.length];
            return _HitRow(
              key: ValueKey('${hit.slug}#${hit.anchor}'),
              hit: hit,
              onOpen: () => unawaited(
                DI.coordinator.navigate(
                  DocsPageRoute(slug: hit.slug, anchor: hit.anchor),
                ),
              ),
            );
          },
        );
      },
    ),
  );
}

/// What the search found, in the `data` style — or why there is nothing
/// yet.
class _Summary extends StatelessWidget {
  const new({required this.state});

  final DocsSearchState state;

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    final typography = AppTypography.of(context);
    final results = state.results;
    final text = state.query.text.trim();
    final String line;
    if (text.isEmpty) {
      line = 'Type to search every page: a word, a class name, an error.';
    } else if (state.error != null) {
      line = 'The search failed: ${state.error}';
    } else if (results == null || state.searching) {
      line = 'Searching…';
    } else if (results.tooShort) {
      line = 'Keep typing: a search needs three letters.';
    } else if (results.isEmpty) {
      line = 'Nothing found for "$text".';
    } else {
      line =
          '${results.total} ${results.total == 1 ? 'page' : 'pages'} · '
          '${(results.took.inMicroseconds / 1000).toStringAsFixed(1)} ms';
    }
    return BlocSignalBuilder<DocsIndex, DocsIndexState>(
      bloc: DI.docsIndex,
      builder: (context, indexing) => Column(
        crossAxisAlignment: .start,
        children: [
          Text(line, style: typography.data.copyWith(color: colors.ink)),
          if (indexing.phase == DocsIndexPhase.indexing) ...[
            const SizedBox(height: AppTokens.spaceSm),
            const AppCallout(
              tone: AppTone.info,
              child: Text(
                'The pages are still being indexed; the list fills up as '
                'they are.',
              ),
            ),
          ],
          if (indexing.phase == DocsIndexPhase.failed) ...[
            const SizedBox(height: AppTokens.spaceSm),
            AppCallout(
              tone: AppTone.negative,
              title: 'Search is not available on this device',
              child: Text('${indexing.error}'),
            ),
          ],
        ],
      ),
    );
  }
}

class _HitRow extends StatelessWidget {
  const new({super.key, required this.hit, required this.onOpen});

  final DocsSearchHit hit;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final snippet = hit.hit.snippet.isEmpty
        ? hit.hit.description
        : hit.hit.snippet;
    final section = hit.section;
    return AppListRow(
      onTap: onOpen,
      title: Text.rich(
        TextSpan(
          children: [
            AppSearchMark.span(
              context,
              hit.hit.title,
              style: theme.textTheme.titleMedium,
            ),
            if (section != null) TextSpan(text: ' › $section'),
          ],
        ),
        style: theme.textTheme.titleMedium,
      ),
      subtitle: AppSearchMark(
        segments: snippet,
        maxLines: 3,
        style: theme.textTheme.bodyMedium,
      ),
    );
  }
}
