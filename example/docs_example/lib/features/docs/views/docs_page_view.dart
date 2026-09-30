import 'dart:async';

import 'package:bloc_signals_flutter/bloc_signals_flutter.dart';
import 'package:docs_example/config/di.dart';
import 'package:docs_example/config/router/app_route.dart';
import 'package:docs_example/config/router/coordinator.dart';
import 'package:docs_example/config/router/module.dart';
import 'package:docs_example/config/router/route_seo.dart';
import 'package:docs_example/core/deferred_part.dart';
import 'package:docs_example/core/links.dart';
import 'package:docs_example/core/loadable.dart';
import 'package:docs_example/design/design.dart';
import 'package:docs_example/features/docs/cubit/docs_cubits.dart';
import 'package:docs_example/features/docs/data/docs_source.dart';
import 'package:docs_example/features/docs/model/doc_link.dart';
import 'package:docs_example/features/docs/model/doc_page.dart';
import 'package:docs_example/features/docs/views/doc_blocks.dart'
    deferred as doc_blocks;
import 'package:docs_example/features/docs/views/docs_index_view.dart';
import 'package:docs_example/features/docs/views/docs_view.dart';
import 'package:docs_example/features/docs/widgets/doc_outline.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show ScrollCacheExtent;
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:signals_core/signals_core.dart';
import 'package:super_sliver_list/super_sliver_list.dart';
import 'package:zenrouter/zenrouter.dart';

/// A request to show one heading of a page. Two requests for the same
/// heading are still two — a second click on a link scrolls again.
final class DocAnchorRequest {
  new(this.id);

  /// The heading's anchor, as the URL's fragment names it.
  final String id;
}

/// `/docs/:slug`, and `/docs/:slug#anchor` for one of its headings.
///
/// The anchor is not part of the route's identity: a link to another
/// heading of the page on screen is the same route — navigation merges it
/// into the one on the stack ([onUpdate]) and the page scrolls, instead of
/// stacking a second copy of the page.
final class DocsPageRoute extends AppRoute with RouteSeo {
  new({required this.slug, String? anchor})
    : anchor = signal(
        anchor == null || anchor.isEmpty ? null : DocAnchorRequest(anchor),
      );

  /// The page: `docs/<slug>.md`.
  final String slug;

  /// The heading the page is asked to show; the page scrolls to each new
  /// request.
  final Signal<DocAnchorRequest?> anchor;

  /// The heading the reader is at, as the page reports it while it
  /// scrolls: what a table of contents marks.
  final Signal<String?> reading = signal(null);

  @override
  List<Object?> get props => [slug];

  @override
  Uri toUri() => appLocation(
    DocsRouteId.page,
    pathParameters: {'slug': slug},
    anchor: anchor.peek()?.id,
  );

  @override
  void onUpdate(covariant DocsPageRoute newRoute) {
    super.onUpdate(newRoute);
    final request = newRoute.anchor.peek();
    anchor.value = request == null ? null : DocAnchorRequest(request.id);
  }

  /// Shows the heading [id] and says so in the URL, replacing the history
  /// entry — reading down a page is not a trail of places to go back to.
  void showAnchor(CoordinatorCore coordinator, String id) {
    anchor.value = DocAnchorRequest(id);
    coordinator.markNeedRebuild(historyIntent: NavigationHistoryIntent.replace);
  }

  @override
  Type? get layout => DocsLayout;

  /// The docs' list of pages, once it has been read: where a page's title
  /// and description are ([DocsManifestEntry]). Until then the page reads
  /// as the documentation, and a page the list does not have as a missing
  /// one.
  DocsManifest? get _listed => DI.docs.loaded.value;

  @override
  String get title {
    final listed = _listed;
    if (listed == null) return 'Documentation';
    return listed[slug]?.title ?? 'Page not found';
  }

  @override
  String get description {
    final listed = _listed;
    if (listed == null) return DocsIndexRoute.summary;
    final page = listed[slug];
    if (page == null) {
      return 'There is no page "$slug" in the documentation of ${Site.name}.';
    }
    return page.description.isNotEmpty
        ? page.description
        : '${page.title}: a page of the documentation of ${Site.name}.';
  }

  @override
  String get ogType => 'article';

  bool get _missing => switch (_listed) {
    final listed? => listed[slug] == null,
    null => false,
  };

  /// A slug the docs do not have is a URL nobody should find.
  @override
  String? get robots => _missing ? 'noindex' : null;

  @override
  Uri? get canonicalUrl => _missing ? null : super.canonicalUrl;

  /// The list of pages arriving re-titles the page: asked for here — the
  /// library reads it once, whoever asks — for a page opened before
  /// anything else read it.
  @override
  Listenable get seoUpdates {
    unawaited(DI.docs.manifest().then((_) {}, onError: (Object _) {}));
    return DI.docs.loaded;
  }

  @override
  Widget build(covariant AppCoordinator coordinator, BuildContext context) =>
      DocsPageView(route: this);
}

/// `/docs/:slug`: a page of the documentation — loading, missing, or the
/// [DocArticle].
///
/// The page's text is rendered by markdown_widget, whose code blocks bring
/// a highlighter of 190 languages: a part of its own on the web
/// ([renderer]), asked for together with the page and waited for with it —
/// the first page opened downloads it, the others find it there.
final class DocsPageView extends StatelessWidget {
  const new({super.key, required this.route});

  final DocsPageRoute route;

  /// The pages' renderer ([doc_blocks]).
  static final renderer = DeferredPart(
    'the docs renderer',
    doc_blocks.loadLibrary,
  );

  /// Whether the page, or what shows it, is still on its way.
  static bool _pending(Loadable<DocPage> page) => switch (page) {
    Loading() => true,
    LoadFailed() => false,
    Loaded() => switch (renderer.state) {
      PartIdle() || PartLoading() => true,
      PartLoaded() || PartFailed() => false,
    },
  };

  @override
  Widget build(BuildContext context) => BlocSignalProvider<DocPageCubit>(
    create: (_) {
      renderer.request();
      return DocPageCubit(DI.docs, route.slug)..load();
    },
    child: BlocSignalBuilder<DocPageCubit, Loadable<DocPage>>(
      // The page and its renderer are on their way together: a page the
      // library has, with the renderer there, is simply shown; the loading
      // stamp only says a wait that lasts ([AppPending]).
      builder: (context, page) => ListenableBuilder(
        listenable: renderer,
        builder: (context, _) => AppPending(
          pending: _pending(page),
          label: 'Loading the page',
          builder: (context) => switch (page) {
            LoadFailed() => AppEmptyState.error(
              key: const ValueKey<Symbol>(#missing),
              title: 'There is no page "${route.slug}"',
              message:
                  'The address may be mistyped, or the page may have moved.',
              action: FilledButton(
                onPressed: () =>
                    unawaited(DI.coordinator.navigate(DocsIndexRoute())),
                child: const Text('All pages'),
              ),
            ),
            Loaded(value: final page) => switch (renderer.state) {
              PartFailed(:final failure) => AppEmptyState.error(
                key: const ValueKey<Symbol>(#renderer),
                title: failure.localized,
                message:
                    'The page is here; what shows it did not arrive. '
                    'Check the connection, and try again.',
                action: FilledButton(
                  onPressed: renderer.request,
                  child: const Text('Try again'),
                ),
              ),
              _ => BlocSignalBuilder<DocsManifestCubit, Loadable<DocsManifest>>(
                key: const ValueKey<Symbol>(#page),
                builder: (context, manifest) => DocArticle(
                  route: route,
                  page: page,
                  manifest: switch (manifest) {
                    Loaded(value: final manifest) => manifest,
                    _ => DocsManifest(const []),
                  },
                ),
              ),
            },
            // Never built: nothing is pending when the builder is called.
            Loading() => const SizedBox.shrink(),
          },
        ),
      ),
    ),
  );
}

/// A parsed page: its blocks in a sliver list — one block of the markdown
/// per item, so a jump to a heading on a 2 400-line page is a jump to an
/// index — the group above it, and the pages before and after it at the
/// bottom. Where the docs have no column for the page's headings, they fold
/// into "On this page" above the text.
///
/// A `StatefulWidget` on purpose (ire keeps one where signals do not cover
/// the lifecycle): it builds its blocks once per theme
/// (`didChangeDependencies`), owns the scroll and list controllers the jumps
/// need, and jumps after layout, in a post-frame callback.
final class DocArticle extends StatefulWidget {
  const new({
    super.key,
    required this.route,
    required this.page,
    required this.manifest,
  });

  final DocsPageRoute route;
  final DocPage page;
  final DocsManifest manifest;

  @override
  State<DocArticle> createState() => _DocArticleState();
}

class _DocArticleState extends State<DocArticle> {
  final _scroll = ScrollController();
  final _list = ListController();
  final _extents = _ArticleExtentPrecalculationPolicy();

  List<Widget> _blocks = const [];
  ThemeData? _builtWith;

  /// The block each anchor's heading is.
  Map<String, int> _blockOf = const {};

  /// The blocks that are headings.
  Set<int> _headingBlocks = const {};

  /// The `##` and `###` headings by block, in the order of the page: what
  /// the reader's position is told by.
  List<(int, String)> _outlineBlocks = const [];

  late final void Function() _stopFollowingAnchor;
  bool _readingScheduled = false;

  AppCoordinator get _coordinator => DI.coordinator;

  @override
  void initState() {
    super.initState();
    _stopFollowingAnchor = effect(() {
      final request = widget.route.anchor.value;
      if (request != null) _jumpAfterLayout(request.id);
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final theme = Theme.of(context);
    if (!identical(theme, _builtWith)) {
      _builtWith = theme;
      _buildBlocks();
    }
  }

  @override
  void didUpdateWidget(DocArticle oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.page, widget.page)) _buildBlocks();
  }

  @override
  void dispose() {
    _stopFollowingAnchor();
    _scroll.dispose();
    _list.dispose();
    super.dispose();
  }

  /// The page's blocks, from the renderer — which [DocsPageView] waited
  /// for before it built this.
  void _buildBlocks() {
    final (:blocks, headings: headingBlocks) = doc_blocks.buildDocBlocks(
      context,
      widget.page.markdown,
      onLinkTap: _openLink,
    );
    // The same parser made both lists, so the n-th heading on screen is the
    // n-th heading of the page.
    final headings = widget.page.headings;
    final blockOf = <String, int>{};
    final outline = <(int, String)>[];
    for (var i = 0; i < headingBlocks.length && i < headings.length; i++) {
      final heading = headings[i];
      final block = headingBlocks[i];
      blockOf[heading.anchor] = block;
      // A heading to a screen reader, at its level — `header` for the phones'
      // readers, the level for the web's <h1>…<h6>.
      blocks[block] = Semantics(
        container: true,
        header: true,
        headingLevel: heading.level.clamp(1, 6),
        child: blocks[block],
      );
      if (heading.level == 2 || heading.level == 3) {
        outline.add((block, heading.anchor));
        blocks[block] = _LinkableHeading(
          onLink: () => widget.route.showAnchor(_coordinator, heading.anchor),
          child: blocks[block],
        );
      }
    }
    _blocks = blocks;
    _blockOf = blockOf;
    _headingBlocks = blockOf.values.toSet();
    _outlineBlocks = outline;
  }

  void _jumpAfterLayout(String anchor) =>
      WidgetsBinding.instance.addPostFrameCallback((_) => _jumpTo(anchor));

  void _jumpTo(String anchor) {
    final block = _blockOf[anchor];
    if (!mounted || block == null || !_list.isAttached) return;
    if (!_scroll.hasClients) return;
    _list.jumpToItem(index: block, scrollController: _scroll, alignment: 0);
  }

  void _openLink(String href) {
    final link = DocLink.resolve(
      href,
      from: widget.page.slug,
      manifest: widget.manifest,
    );
    switch (link) {
      case InPageLink(:final anchor):
        widget.route.showAnchor(_coordinator, anchor);
      case PageLink(:final slug, :final anchor):
        unawaited(
          _coordinator.navigate(DocsPageRoute(slug: slug, anchor: anchor)),
        );
      case ExternalLink(:final url):
        unawaited(openExternal(url));
    }
  }

  /// Tells the route which heading the reader is at, once per frame at
  /// most, and never in the middle of a layout — for the page's own scroll,
  /// not a code block's sideways one.
  bool _scrolled(ScrollNotification notification) {
    if (notification.depth != 0 || _readingScheduled) return false;
    _readingScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _readingScheduled = false;
      if (!mounted || !_list.isAttached) return;
      final first = _list.visibleRange?.$1;
      if (first == null) return;
      String? current;
      for (final (block, anchor) in _outlineBlocks) {
        if (block > first) break;
        current = anchor;
      }
      widget.route.reading.value = current;
    });
    return false;
  }

  /// A heading is a line, anything else a paragraph or so — until the
  /// block is laid out and measured.
  double _estimateExtent(int? index, double crossAxisExtent) {
    if (index == null) return 0;
    return _headingBlocks.contains(index) ? 56 : 96;
  }

  @override
  Widget build(BuildContext context) {
    final entry = widget.manifest[widget.page.slug];
    final folded = !AppDocsColumns.of(context).showsToc;
    const gutter = EdgeInsets.symmetric(horizontal: AppTokens.spaceXl);
    // Selection covers the text of the page: the head, the folded outline
    // and the way to the next page are left out of it. The blocks are built
    // as they come into view; the keyboard reaches every stop of the page
    // all the same (`AppLazyTraversal`).
    Widget text(BuildContext _, ScrollCacheExtent? cache) => CustomScrollView(
      controller: _scroll,
      scrollCacheExtent: cache,
      slivers: [
        SliverPadding(
          padding: gutter.copyWith(top: AppTokens.spaceLg),
          sliver: SliverToBoxAdapter(
            child: SelectionContainer.disabled(
              child: Column(
                crossAxisAlignment: .stretch,
                children: [
                  if (entry != null)
                    Text(
                      entry.group.toUpperCase(),
                      style: AppTypography.of(context).eyebrow
                          .copyWith(color: AppColors.of(context).inkMuted),
                    ),
                  if (folded && widget.page.outline.isNotEmpty)
                    _FoldedOutline(
                      page: widget.page,
                      route: widget.route,
                      onSelect: (heading) =>
                          widget.route.showAnchor(_coordinator, heading.anchor),
                    ),
                ],
              ),
            ),
          ),
        ),
        SliverPadding(
          padding: gutter,
          sliver: SuperSliverList(
            listController: _list,
            // Every block is laid out ahead of the reader, a few
            // milliseconds a frame: the scrollbar stops jumping and a jump
            // to a heading lands where it aims.
            extentPrecalculationPolicy: _extents,
            extentEstimation: _estimateExtent,
            delegate: SliverChildBuilderDelegate(
              (context, index) => _blocks[index],
              childCount: _blocks.length,
            ),
          ),
        ),
        SliverPadding(
          padding: gutter,
          sliver: SliverToBoxAdapter(
            child: SelectionContainer.disabled(
              child: _PageFooter(
                slug: widget.page.slug,
                manifest: widget.manifest,
              ),
            ),
          ),
        ),
      ],
    );
    return NotificationListener<ScrollNotification>(
      onNotification: _scrolled,
      child: AppSelectionArea(
        child: AppLazyTraversal(controller: _scroll, builder: text),
      ),
    );
  }
}

/// Lays out every block of a page ahead of the reader — a page is a few
/// hundred blocks at most — within super_sliver_list's layout budget of a
/// few milliseconds a frame.
final class _ArticleExtentPrecalculationPolicy
    extends ExtentPrecalculationPolicy {
  @override
  bool shouldPrecalculateExtents(ExtentPrecalculationContext context) =>
      context.numberOfItems <= 600 &&
      context.numberOfItemsWithEstimatedExtent > 0;
}

/// "On this page", folded over the text where the docs have no column for
/// it.
class _FoldedOutline extends StatelessWidget {
  const new({required this.page, required this.route, required this.onSelect});

  final DocPage page;
  final DocsPageRoute route;
  final ValueChanged<DocHeading> onSelect;

  @override
  Widget build(BuildContext context) => ExpansionTile(
    tilePadding: .zero,
    childrenPadding: const .only(bottom: AppTokens.spaceSm),
    leading: const Icon(LucideIcons.listTree),
    title: const Text('On this page'),
    children: [
      DocOutline(
        page: page,
        route: route,
        shrinkWrap: true,
        onSelect: onSelect,
      ),
    ],
  );
}

/// A `##` or `###` heading, with a link to itself: a tap puts the heading's
/// anchor into the URL, to share or to come back to.
class _LinkableHeading extends StatelessWidget {
  const new({required this.onLink, required this.child});

  final VoidCallback onLink;
  final Widget child;

  @override
  Widget build(BuildContext context) => Row(
    crossAxisAlignment: .end,
    children: [
      Expanded(child: child),
      AppIconButton(
        tooltip: 'Link to this section',
        iconSize: AppTokens.iconSm,
        icon: const Icon(LucideIcons.hash),
        onPressed: onLink,
      ),
    ],
  );
}

/// The pages before and after this one, and where its source is.
class _PageFooter extends StatelessWidget {
  const new({required this.slug, required this.manifest});

  final String slug;
  final DocsManifest manifest;

  @override
  Widget build(BuildContext context) {
    final coordinator = DI.coordinator;
    final before = manifest.before(slug);
    final after = manifest.after(slug);
    final previous = before == null
        ? null
        : _Neighbour(
            label: 'Previous',
            page: before,
            icon: LucideIcons.arrowLeft,
            onTap: () => coordinator.navigate(DocsPageRoute(slug: before.slug)),
          );
    final next = after == null
        ? null
        : _Neighbour(
            label: 'Next',
            page: after,
            icon: LucideIcons.arrowRight,
            end: true,
            onTap: () => coordinator.navigate(DocsPageRoute(slug: after.slug)),
          );
    // Side by side where they fit; on a phone, one above the other.
    final neighbours = AppWindowSize.of(context) == AppWindowSize.compact
        ? Column(
            crossAxisAlignment: .stretch,
            children: [
              ?previous,
              if (previous != null && next != null)
                const SizedBox(height: AppTokens.spaceSm),
              ?next,
            ],
          )
        : Row(
            crossAxisAlignment: .start,
            children: [
              Expanded(child: previous ?? const SizedBox.shrink()),
              const SizedBox(width: AppTokens.spaceMd),
              Expanded(child: next ?? const SizedBox.shrink()),
            ],
          );
    return Padding(
      padding: const .only(top: AppTokens.spaceXl, bottom: AppTokens.space2xl),
      child: Column(
        crossAxisAlignment: .stretch,
        children: [
          neighbours,
          const SizedBox(height: AppTokens.spaceMd),
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: TextButton.icon(
              icon: const Icon(LucideIcons.externalLink),
              label: const Text('This page on GitHub'),
              onPressed: () => unawaited(
                openExternal(
                  Uri.parse('${DocLink.repositoryBlob}docs/$slug.md'),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _Neighbour extends StatelessWidget {
  const new({
    required this.label,
    required this.page,
    required this.icon,
    required this.onTap,
    this.end = false,
  });

  final String label;
  final DocsManifestEntry page;
  final IconData icon;
  final Future<void> Function() onTap;

  /// Whether the card sits at the end of the row, and reads from there.
  final bool end;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = AppColors.of(context);
    return AppCard(
      onTap: () => unawaited(onTap()),
      semanticLabel: '$label: ${page.label}',
      child: Column(
        crossAxisAlignment: end
            ? CrossAxisAlignment.end
            : CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisSize: .min,
            children: [
              if (!end) Icon(icon, size: AppTokens.iconSm),
              if (!end) const SizedBox(width: AppTokens.spaceXs),
              Flexible(
                child: Text(
                  label.toUpperCase(),
                  style: AppTypography.of(context).eyebrow
                      .copyWith(color: colors.inkMuted),
                  maxLines: 1,
                  overflow: .ellipsis,
                ),
              ),
              if (end) const SizedBox(width: AppTokens.spaceXs),
              if (end) Icon(icon, size: AppTokens.iconSm),
            ],
          ),
          const SizedBox(height: AppTokens.spaceXs),
          Text(
            page.label,
            style: theme.textTheme.titleMedium,
            textAlign: end ? TextAlign.end : TextAlign.start,
          ),
        ],
      ),
    );
  }
}
