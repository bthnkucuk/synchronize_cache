import 'dart:async';

import 'package:bloc_signals_flutter/bloc_signals_flutter.dart';
import 'package:docs_example/config/di.dart';
import 'package:docs_example/config/router/app_route.dart';
import 'package:docs_example/config/router/coordinator.dart';
import 'package:docs_example/config/router/module.dart';
import 'package:docs_example/config/router/overlay_route.dart';
import 'package:docs_example/config/router/route_seo.dart';
import 'package:docs_example/config/router/stacked_route.dart';
import 'package:docs_example/core/loadable.dart';
import 'package:docs_example/design/design.dart';
import 'package:docs_example/features/docs/cubit/docs_cubits.dart';
import 'package:docs_example/features/docs/cubit/docs_index.dart';
import 'package:docs_example/features/docs/data/docs_source.dart';
import 'package:docs_example/features/docs/views/docs_page_view.dart';
import 'package:docs_example/features/home/views/landing_view.dart';
import 'package:docs_example/features/search/cubit/docs_search_cubit.dart';
import 'package:docs_example/features/search/cubit/recent_searches_cubit.dart';
import 'package:docs_example/features/search/cubit/search_palette_cubit.dart';
import 'package:docs_example/features/search/model/docs_search_query.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';
import 'package:search_engine/search_engine.dart';
import 'package:super_sliver_list/super_sliver_list.dart';
import 'package:zenrouter/zenrouter.dart';

/// `/search?q=&sort=`: the site's search — a palette over the page on
/// screen, whichever section it is in. ire's `BookSearchRoute with
/// RouteQueryParameters`, shown as an overlay ([RouteOverlay]).
///
/// The whole search is in the URL, decoded and encoded by
/// [DocsSearchQuery]: typing and the order chips write it through
/// [setSearch] — `updateQueries`, so the URL changes in place, without a
/// history entry per keystroke — and a shared link or a refresh shows the
/// same search. Opening the palette is one history entry; closing it, or
/// the browser's back, returns to the page it was opened on. `/docs/search`,
/// where the search used to be a page, opens this palette too.
final class SearchRoute extends AppRoute
    with RouteQueryParameters, RouteOverlay, RouteSeo {
  new({Map<String, String> queries = const {}})
    : queryNotifier = ValueNotifier(queries) {
    queryNotifier.addListener(_remember);
  }

  /// A route for [search], and nothing else in its query.
  factory withSearch(DocsSearchQuery search) =>
      SearchRoute(queries: search.applyToQueries(const {}));

  /// The palette as it was left — the last search of this run, which the
  /// palette opens selected, so typing starts afresh and Enter opens its
  /// first answer again. What the masthead's trigger and the shortcuts
  /// open.
  factory reopen() => SearchRoute.withSearch(_last);

  static DocsSearchQuery _last = const DocsSearchQuery();

  /// Starts the next palette empty — a test's clean slate.
  @visibleForTesting
  static void forgetLast() => _last = const DocsSearchQuery();

  void _remember() => _last = search;

  @override
  final ValueNotifier<Map<String, String>> queryNotifier;

  bool _discarded = false;

  /// The search the URL describes.
  DocsSearchQuery get search => DocsSearchQuery.fromQueries(queries);

  /// Changes the search in place — the URL follows, the history does not
  /// grow. The only way the search changes. A palette on its way out —
  /// closed, and still fading — writes nothing: its URL is gone, and a
  /// write would open it again.
  void setSearch(Coordinator coordinator, DocsSearchQuery next) {
    if (_discarded) return;
    updateQueries(coordinator, queries: next.applyToQueries(queries));
  }

  /// Opens [route] — a result, a page — in the palette's place: the
  /// palette closes and [route] takes its history entry, so back returns
  /// to where the search was opened. A sheet over [route]'s stack is left
  /// the same way, as the sheet's own ways out leave it.
  static Future<void> open(AppCoordinator coordinator, AppRoute route) =>
      coordinator.runNavigationTransaction(() async {
        final root = coordinator.root;
        while (root.activeRoute is RouteOverlay) {
          if (await root.pop() != true) return;
        }
        final path = route
            .resolveParentLayout(coordinator)
            ?.resolvePath(coordinator);
        if (path is StackMutatable<AppRoute> &&
            path.activeRoute is RouteSheet) {
          await path.pop();
        }
        await coordinator.navigate(route);
      }, historyIntent: .replace);

  @override
  String get overlayName => 'SearchPalette';

  /// A link to `/search?q=…` opens the landing page beneath the palette.
  @override
  AppRoute get underneath => LandingRoute();

  @override
  Uri toUri() => appLocation(SearchRouteId.search, query: queries);

  @override
  void onDiscard() {
    _discarded = true;
    super.onDiscard();
  }

  /// `Search`, or what is searched for — `Search: cursor (newest first)`:
  /// re-titled as it is typed ([RouteSeo.seoUpdates] follows the query).
  @override
  String get title {
    final search = this.search;
    if (search.isEmpty) return 'Search';
    return 'Search: ${asDescription(search.text, max: 60)}${_order(search)}';
  }

  @override
  String get description {
    final search = this.search;
    if (search.isEmpty) {
      return 'Search every page of the documentation of ${Site.name}.';
    }
    return 'Pages of the documentation of ${Site.name} that match '
        '"${search.text.trim()}"${_order(search)}.';
  }

  static String _order(DocsSearchQuery search) =>
      search.sort == SearchSort.recency ? ' (newest first)' : '';

  /// Search results are not pages to list: a search engine leaves them out.
  @override
  String get robots => 'noindex';

  @override
  Uri? get canonicalUrl => null;

  @override
  Widget build(covariant AppCoordinator coordinator, BuildContext context) =>
      SearchView(route: this);
}

/// `/search`: the palette — the field, the order chips, the answers and a
/// line of keys — over the page on screen.
///
/// With nothing typed it offers the recent searches and the pages; with a
/// search, the pages that match, each with the section its snippet is in,
/// the matched words marked. The arrows move the active answer (kept in
/// view), Enter opens it, Esc closes the palette, and `/` brings the field
/// back from anywhere in it.
final class SearchView extends StatelessWidget {
  const new({super.key, required this.route});

  final SearchRoute route;

  @override
  Widget build(BuildContext context) => MultiBlocSignalProvider(
    providers: [
      BlocSignalProvider<DocsSearchCubit>(
        // The palette waits for the typing itself; the search runs as soon
        // as the URL says what it is.
        create: (_) => DocsSearchCubit(
          queries: route.queryNotifier,
          index: DI.docsIndex,
          library: DI.docs,
          debounce: Duration.zero,
        ),
      ),
      BlocSignalProvider<SearchPaletteCubit>(
        create: (_) => SearchPaletteCubit(
          queries: route.queryNotifier,
          write: (next) => route.setSearch(DI.coordinator, next),
        ),
      ),
      BlocSignalProvider<RecentSearchesCubit>(
        create: (_) => RecentSearchesCubit(DI.settings)..load(),
      ),
      BlocSignalProvider<DocsManifestCubit>(
        create: (_) => DocsManifestCubit(DI.docs)..load(),
      ),
    ],
    child: const _SearchPalette(),
  );
}

/// One answer of the palette: what the arrows move over and Enter opens.
sealed class _Answer {
  const new();

  /// The page it leads to, when it leads to one — prefetched while it is
  /// the active answer, so opening it is instant.
  String? get slug;

  /// Its row's key: the same answer keeps its row across searches.
  String get key;
}

/// A recent search: picking it searches for it again.
final class _RecentAnswer extends _Answer {
  const new(this.text);

  final String text;

  @override
  String? get slug => null;

  @override
  String get key => 'recent $text';
}

/// A page of the docs, offered before anything is typed.
final class _PageAnswer extends _Answer {
  const new(this.page);

  final DocsManifestEntry page;

  @override
  String get slug => page.slug;

  @override
  String get key => 'page ${page.slug}';
}

/// A page the search found, at the section its snippet is in.
final class _HitAnswer extends _Answer {
  const new(this.hit);

  final DocsSearchHit hit;

  @override
  String get slug => hit.slug;

  @override
  String get key => 'hit ${hit.slug}#${hit.anchor}';
}

/// A row of the palette's list: a group's head, or an answer.
sealed class _Item {
  const new();
}

final class _Heading extends _Item {
  const new(this.title, {this.count, this.onClear});

  final String title;
  final int? count;
  final VoidCallback? onClear;
}

final class _AnswerItem extends _Item {
  const new(this.answer, this.index);

  final _Answer answer;

  /// Its place among the answers.
  final int index;
}

class _SearchPalette extends StatelessWidget {
  const new();

  @override
  Widget build(BuildContext context) =>
      BlocSignalBuilder<DocsSearchCubit, DocsSearchState>(
        builder: (context, state) =>
            BlocSignalBuilder<RecentSearchesCubit, List<String>>(
              builder: (context, recent) =>
                  BlocSignalBuilder<DocsManifestCubit, Loadable<DocsManifest>>(
                    builder: (context, manifest) =>
                        BlocSignalBuilder<SearchPaletteCubit, int>(
                          builder: (context, active) => _build(
                            context,
                            state: state,
                            recent: recent,
                            manifest: switch (manifest) {
                              Loaded(:final value) => value,
                              _ => null,
                            },
                            active: active,
                          ),
                        ),
                  ),
            ),
      );

  Widget _build(
    BuildContext context, {
    required DocsSearchState state,
    required List<String> recent,
    required DocsManifest? manifest,
    required int active,
  }) {
    final palette = context.read<SearchPaletteCubit>();
    final recents = context.read<RecentSearchesCubit>();
    final text = state.query.text;
    final items = _items(
      state: state,
      recent: recent,
      manifest: manifest,
      onClearRecent: () => unawaited(recents.clear()),
    );
    final answers = [
      for (final item in items)
        if (item is _AnswerItem) item,
    ];
    final current = answers.isEmpty ? -1 : active.clamp(0, answers.length - 1);
    final keyboard =
        MediaQuery.sizeOf(context).width >= AppTokens.compactBreakpoint;

    void open(_Answer answer) {
      palette.settle();
      switch (answer) {
        case _RecentAnswer(text: final search):
          palette.searchFor(search);
        case _PageAnswer(:final page):
          unawaited(
            SearchRoute.open(DI.coordinator, DocsPageRoute(slug: page.slug)),
          );
        case _HitAnswer(:final hit):
          unawaited(recents.remember(text));
          unawaited(
            SearchRoute.open(
              DI.coordinator,
              DocsPageRoute(slug: hit.slug, anchor: hit.anchor),
            ),
          );
      }
    }

    void close() {
      palette.settle();
      unawaited(DI.coordinator.pop());
    }

    void moveBy(int delta) {
      palette.move(delta, count: answers.length);
      final index = palette.value;
      if (index < 0 || index >= answers.length) return;
      _prefetch(answers[index].answer);
      final item = items.indexOf(answers[index]);
      WidgetsBinding.instance.addPostFrameCallback((_) => palette.reveal(item));
    }

    KeyEventResult onKey(FocusNode node, KeyEvent event) {
      if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
        return KeyEventResult.ignored;
      }
      switch (event.logicalKey) {
        case LogicalKeyboardKey.escape:
          close();
          return KeyEventResult.handled;
        case LogicalKeyboardKey.arrowDown:
          moveBy(1);
          return KeyEventResult.handled;
        case LogicalKeyboardKey.arrowUp:
          moveBy(-1);
          return KeyEventResult.handled;
        case LogicalKeyboardKey.enter || LogicalKeyboardKey.numpadEnter:
          if (current >= 0) open(answers[current].answer);
          return KeyEventResult.handled;
      }
      if (event.character == '/' && !palette.focusNode.hasFocus) {
        palette.focusNode.requestFocus();
        return KeyEventResult.handled;
      }
      return KeyEventResult.ignored;
    }

    return Focus(
      canRequestFocus: false,
      skipTraversal: true,
      onKeyEvent: onKey,
      child: AppPalette(
        field: AppPaletteInput(
          controller: palette.controller,
          focusNode: palette.focusNode,
          hintText: 'Search the docs…',
          semanticsLabel: 'Search the docs',
          onChanged: palette.typed,
          onSubmitted: (_) {
            if (current >= 0) open(answers[current].answer);
          },
          onClose: close,
        ),
        filters: text.trim().isEmpty
            ? null
            : _OrderChips(sort: state.query.sort, onSort: palette.sortBy),
        body: items.isEmpty
            ? _Nothing(state: state)
            : SuperListView.builder(
                controller: palette.scrollController,
                listController: palette.listController,
                shrinkWrap: true,
                padding: const .symmetric(vertical: AppTokens.spaceXs),
                itemCount: items.length,
                itemBuilder: (context, index) => switch (items[index]) {
                  _Heading(:final title, :final count, :final onClear) =>
                    Padding(
                      key: ValueKey('heading $title'),
                      padding: const .symmetric(horizontal: AppTokens.spaceMd),
                      child: AppSectionHeader(
                        title: title,
                        count: count,
                        dense: true,
                        trailing: onClear == null
                            ? null
                            : TextButton(
                                onPressed: onClear,
                                child: const Text('Clear'),
                              ),
                      ),
                    ),
                  final _AnswerItem item => MouseRegion(
                    key: ValueKey(item.answer.key),
                    onHover: (_) {
                      if (palette.value == item.index) return;
                      palette.activate(item.index);
                      _prefetch(item.answer);
                    },
                    child: _AnswerRow(
                      answer: item.answer,
                      active: item.index == current,
                      keyboard: keyboard,
                      onOpen: () => open(item.answer),
                    ),
                  ),
                },
              ),
        footer: _Footer(state: state, keyboard: keyboard),
      ),
    );
  }

  /// What the list shows: with nothing typed, the recent searches and the
  /// pages; with a search, the pages it found.
  static List<_Item> _items({
    required DocsSearchState state,
    required List<String> recent,
    required DocsManifest? manifest,
    required VoidCallback onClearRecent,
  }) {
    final items = <_Item>[];
    var index = 0;
    void add(_Answer answer) => items.add(_AnswerItem(answer, index++));
    if (state.query.text.trim().isEmpty) {
      if (recent.isNotEmpty) {
        items.add(_Heading('Recent searches', onClear: onClearRecent));
        recent.map(_RecentAnswer.new).forEach(add);
      }
      if (manifest != null && manifest.pages.isNotEmpty) {
        items.add(_Heading('Pages', count: manifest.pages.length));
        manifest.pages.map(_PageAnswer.new).forEach(add);
      }
      return items;
    }
    state.hits.map(_HitAnswer.new).forEach(add);
    return items;
  }

  /// Reads [answer]'s page ahead, so opening it shows it at once. The docs'
  /// library keeps every page it read.
  static void _prefetch(_Answer answer) {
    final slug = answer.slug;
    if (slug == null) return;
    unawaited(DI.docs.page(slug).then((_) {}, onError: (Object _) {}));
  }
}

/// The order of the answers: the best matches, or the newest pages.
class _OrderChips extends StatelessWidget {
  const new({required this.sort, required this.onSort});

  final SearchSort sort;
  final ValueChanged<SearchSort> onSort;

  @override
  Widget build(BuildContext context) => Wrap(
    spacing: AppTokens.spaceSm,
    runSpacing: AppTokens.spaceXs,
    children: [
      for (final (value, label) in const [
        (SearchSort.relevance, 'Best match'),
        (SearchSort.recency, 'Newest first'),
      ])
        ChoiceChip(
          label: Text(label),
          selected: sort == value,
          showCheckmark: false,
          onSelected: (_) => onSort(value),
        ),
    ],
  );
}

/// An answer as a row: a recent search, a page, or a page the search found
/// — its title and section marked where they matched, and its snippet.
class _AnswerRow extends StatelessWidget {
  const new({
    required this.answer,
    required this.active,
    required this.keyboard,
    required this.onOpen,
  });

  final _Answer answer;
  final bool active;
  final bool keyboard;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = AppColors.of(context);
    // The keycap's room is kept on every answer, and the keycap shown on
    // the active one: the active answer moving — the arrows, the pointer —
    // never narrows a title into one more line, or moves a row.
    final trailing = keyboard
        ? Visibility(
            visible: active,
            maintainState: true,
            maintainAnimation: true,
            maintainSize: true,
            child: const AppKeyHint('↵'),
          )
        : null;
    return switch (answer) {
      _RecentAnswer(:final text) => AppListRow(
        dense: true,
        showDivider: false,
        selected: active,
        leading: const Icon(LucideIcons.history, size: AppTokens.iconMd),
        title: Text(text),
        trailing: trailing,
        onTap: onOpen,
      ),
      _PageAnswer(:final page) => AppListRow(
        dense: true,
        showDivider: false,
        selected: active,
        leading: const Icon(LucideIcons.fileText, size: AppTokens.iconMd),
        title: Text(page.label),
        subtitle: Text(page.group, maxLines: 1),
        trailing: trailing,
        onTap: onOpen,
      ),
      _HitAnswer(:final hit) => AppListRow(
        showDivider: false,
        selected: active,
        leading: const Icon(LucideIcons.fileSearch, size: AppTokens.iconMd),
        title: Text.rich(
          TextSpan(
            children: [
              AppSearchMark.span(
                context,
                hit.hit.title,
                style: theme.textTheme.titleMedium,
              ),
              if (hit.section case final section?)
                TextSpan(
                  text: ' › $section',
                  style: TextStyle(color: colors.inkMuted),
                ),
            ],
          ),
          style: theme.textTheme.titleMedium,
        ),
        subtitle: AppSearchMark(
          segments: hit.hit.snippet.isEmpty
              ? hit.hit.description
              : hit.hit.snippet,
          maxLines: 2,
          style: theme.textTheme.bodyMedium,
        ),
        trailing: trailing,
        onTap: onOpen,
      ),
    };
  }
}

/// Whether [state]'s search is on its way: something is typed, and its
/// answer has not come — what says "Searching…".
bool _searchingNow(DocsSearchState state) =>
    state.query.text.trim().isNotEmpty &&
    state.error == null &&
    (state.results == null || state.searching);

/// The list's place when there is nothing to list: why, in a sentence —
/// the search echoed back when it found nothing.
///
/// "Searching…" is a transient state ([AppSettled]): an answer that comes
/// within the design's delay replaces the last sentence with nothing
/// between — typing never flickers it.
class _Nothing extends StatelessWidget {
  const new({required this.state});

  final DocsSearchState state;

  @override
  Widget build(BuildContext context) => AppSettled<DocsSearchState>(
    value: state,
    isPending: _searchingNow,
    builder: _sentence,
  );

  Widget _sentence(BuildContext context, DocsSearchState state) {
    final colors = AppColors.of(context);
    final theme = Theme.of(context);
    final text = state.query.text.trim();
    final results = state.results;
    final String line;
    if (text.isEmpty) {
      line = 'Type to search every page: a word, a class name, an error.';
    } else if (state.error != null) {
      line = 'The search failed: ${state.error}';
    } else if (results == null || state.searching) {
      line = 'Searching…';
    } else if (results.tooShort) {
      line = 'Keep typing: a search needs three letters.';
    } else {
      line = 'Nothing found for “$text”.';
    }
    return Padding(
      padding: const .symmetric(
        horizontal: AppTokens.spaceLg,
        vertical: AppTokens.spaceXl,
      ),
      child: Text(
        line,
        textAlign: .center,
        style: theme.textTheme.bodyMedium?.copyWith(color: colors.inkMuted),
      ),
    );
  }
}

/// The line under the answers: the keys that work here, and what the
/// search found — said again to a screen reader whenever it changes.
///
/// "Searching…" is a transient state ([AppSettled]): what the last search
/// found stays until the next answer, unless that takes the design's delay.
class _Footer extends StatelessWidget {
  const new({required this.state, required this.keyboard});

  final DocsSearchState state;
  final bool keyboard;

  @override
  Widget build(BuildContext context) => AppSettled<DocsSearchState>(
    value: state,
    isPending: _searchingNow,
    builder: (context, state) => _FooterLine(state: state, keyboard: keyboard),
  );
}

/// The footer's line for the search state it is given.
class _FooterLine extends StatelessWidget {
  const new({required this.state, required this.keyboard});

  final DocsSearchState state;
  final bool keyboard;

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    final data = AppTypography.of(context).data
        .copyWith(color: colors.inkMuted);
    return BlocSignalBuilder<DocsIndex, DocsIndexState>(
      bloc: DI.docsIndex,
      builder: (context, index) => Row(
        children: [
          // The keys are for the eyes: a screen reader has its own.
          if (keyboard)
            ExcludeSemantics(
              child: Row(
                children: [
                  const AppKeyHint('↑'),
                  const SizedBox(width: AppTokens.space2xs),
                  const AppKeyHint('↓'),
                  Text(' move  ', style: data),
                  const AppKeyHint('↵'),
                  Text(' open  ', style: data),
                  const AppKeyHint('esc'),
                  Text(' close', style: data),
                  const SizedBox(width: AppTokens.spaceMd),
                ],
              ),
            ),
          Expanded(
            child: Semantics(
              container: true,
              liveRegion: true,
              child: Text(
                _status(index),
                textAlign: keyboard ? .end : .start,
                maxLines: 1,
                overflow: .ellipsis,
                style: data,
              ),
            ),
          ),
        ],
      ),
    );
  }

  String _status(DocsIndexState index) {
    if (index.phase == DocsIndexPhase.failed) {
      return 'Search is not available on this device';
    }
    final results = state.results;
    if (state.query.text.trim().isEmpty) {
      return index.phase == DocsIndexPhase.indexing
          ? 'Indexing the pages…'
          : 'Search every page of the docs';
    }
    if (state.error != null) return 'The search failed';
    if (results == null || state.searching) return 'Searching…';
    if (results.tooShort) return 'Three letters or more';
    final total = results.total;
    return '$total ${total == 1 ? 'page' : 'pages'} · '
        '${(results.took.inMicroseconds / 1000).toStringAsFixed(1)} ms';
  }
}
