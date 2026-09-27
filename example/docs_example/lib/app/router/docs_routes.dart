import 'package:flutter/widgets.dart';
import 'package:search_engine/search_engine.dart';
import 'package:signals_core/signals_core.dart';
import 'package:zenrouter/zenrouter.dart';

import 'package:docs_example/features/docs/cubit/docs_index.dart';
import 'package:docs_example/docs/ui/docs_contents_sheet.dart';
import 'package:docs_example/docs/ui/docs_frame.dart';
import 'package:docs_example/docs/ui/docs_index_page.dart';
import 'package:docs_example/docs/ui/docs_page_view.dart';
import 'package:docs_example/docs/ui/docs_search_page.dart';
import 'package:docs_example/app/router/app_route.dart';
import 'package:docs_example/app/router/coordinator.dart';
import 'package:docs_example/app/router/route_id.dart';
import 'package:docs_example/app/router/sheet_route.dart';
import 'package:docs_example/app/router/shell.dart';

/// The ids of the documentation section.
enum DocsRouteId implements RouteId { layout, overview, page, contents, search }

/// `/docs`, `/docs/:slug`, `/docs/:slug/contents` and `/docs/search?q=`.
///
/// `/docs/search` is more specific than `/docs/:slug` — two literal segments
/// against one — so the manifest matches it first; no page is called
/// `search`.
final docsManifestFragment = RouteManifestFragment<RouteId>(
  name: 'docs',
  idCodec: routeIdCodec(DocsRouteId.values),
  layouts: [
    RouteManifestLayout<RouteId>.stack(
      id: DocsRouteId.layout,
      path: '/docs',
      parentId: ShellRouteId.shell,
    ),
  ],
  routes: [
    RouteManifestRoute<RouteId>(
      id: DocsRouteId.overview,
      path: '/docs',
      parentId: DocsRouteId.layout,
    ),
    RouteManifestRoute<RouteId>(
      id: DocsRouteId.page,
      path: '/docs/:slug',
      parentId: DocsRouteId.layout,
    ),
    RouteManifestRoute<RouteId>(
      id: DocsRouteId.contents,
      path: '/docs/:slug/contents',
      parentId: DocsRouteId.layout,
    ),
    RouteManifestRoute<RouteId>(
      id: DocsRouteId.search,
      path: '/docs/search',
      parentId: DocsRouteId.layout,
    ),
  ],
);

final docsRouteBindings = <RouteBinding<RouteId, AppRoute>>[
  RouteBinding(id: DocsRouteId.overview, create: (_) => DocsIndexRoute()),
  RouteBinding(
    id: DocsRouteId.page,
    create: (match) => DocsPageRoute(
      slug: match.pathParameters['slug']!,
      anchor: match.uri.fragment,
    ),
  ),
  RouteBinding(
    id: DocsRouteId.contents,
    create: (match) => DocsContentsRoute(slug: match.pathParameters['slug']!),
  ),
  RouteBinding(
    id: DocsRouteId.search,
    create: (match) => DocsSearchRoute.fromUrl(match.uri.queryParameters),
  ),
];

/// The documentation's frame: the sidebar, the search field, and the page.
class DocsLayout extends AppRoute with RouteLayout<AppRoute> {
  @override
  Type? get layout => SiteShellLayout;

  @override
  StackPath<RouteUnique> resolvePath(covariant AppCoordinator coordinator) =>
      coordinator.docsPath;

  @override
  Widget build(covariant AppCoordinator coordinator, BuildContext context) =>
      DocsFrame(coordinator: coordinator, body: buildPath(coordinator));
}

/// `/docs`: every page, in the sidebar's order.
class DocsIndexRoute extends AppRoute {
  @override
  Type? get layout => DocsLayout;

  @override
  Uri toUri() => appLocation(DocsRouteId.overview);

  @override
  Widget build(covariant AppCoordinator coordinator, BuildContext context) =>
      DocsIndexPage(coordinator: coordinator);
}

/// A request to show one heading of a page. Two requests for the same
/// heading are still two — a second click on a link scrolls again.
final class DocAnchorRequest {
  DocAnchorRequest(this.id);

  /// The heading's anchor, as the URL's fragment names it.
  final String id;
}

/// `/docs/:slug`, and `/docs/:slug#anchor` for one of its headings.
///
/// The anchor is not part of the route's identity: a link to another
/// heading of the page on screen is the same route — navigation merges it
/// into the one on the stack ([onUpdate]) and the page scrolls, instead of
/// stacking a second copy of the page.
class DocsPageRoute extends AppRoute {
  DocsPageRoute({required this.slug, String? anchor})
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
  void showAnchor(AppCoordinator coordinator, String id) {
    anchor.value = DocAnchorRequest(id);
    coordinator.markNeedRebuild(historyIntent: NavigationHistoryIntent.replace);
  }

  @override
  Type? get layout => DocsLayout;

  @override
  Widget build(covariant AppCoordinator coordinator, BuildContext context) =>
      DocsPageView(coordinator: coordinator, route: this);
}

/// `/docs/:slug/contents`: the sidebar and the page's headings, as a sheet
/// over the page — how a phone reaches them.
class DocsContentsRoute extends SheetRoute {
  DocsContentsRoute({required this.slug});

  /// The page the sheet is over.
  final String slug;

  @override
  List<Object?> get props => [slug];

  @override
  AppRoute get parent => DocsPageRoute(slug: slug);

  @override
  Uri toUri() =>
      appLocation(DocsRouteId.contents, pathParameters: {'slug': slug});

  @override
  Widget buildSheet(AppCoordinator coordinator, BuildContext context) =>
      DocsContentsSheet(coordinator: coordinator, slug: slug);
}

/// `/docs/search?q=&sort=`: the documentation's full-text search.
///
/// The whole search is in the URL — `q`, the text; `sort`, `recency` when
/// it is not by relevance — as zenrouter query parameters: typing and
/// picking a sort update the URL in place, without a new route or a history
/// entry per keystroke, and a shared link or a refresh shows the same
/// results. The page's cubit reads the search from here and nowhere else.
class DocsSearchRoute extends AppRoute with RouteQueryParameters {
  DocsSearchRoute({String text = '', SearchSort sort = SearchSort.relevance})
    : queryNotifier = ValueNotifier(queriesOf(text: text, sort: sort));

  /// The search a URL's query describes; parameters it does not know are
  /// left out.
  factory DocsSearchRoute.fromUrl(Map<String, String> query) =>
      DocsSearchRoute(text: query['q'] ?? '', sort: sortOf(query['sort']));

  @override
  final ValueNotifier<Map<String, String>> queryNotifier;

  /// What was typed.
  String get text => query('q') ?? '';

  /// How the hits are ordered.
  SearchSort get sort => sortOf(query('sort'));

  /// The search the URL describes, as the engine takes it.
  SearchQuery get searchQuery =>
      SearchQuery(text: text, kinds: const {DocsIndex.kind}, sort: sort);

  /// Changes the search in place — the URL follows, the history does not
  /// grow.
  void change(AppCoordinator coordinator, {String? text, SearchSort? sort}) =>
      updateQueries(
        coordinator,
        queries: queriesOf(text: text ?? this.text, sort: sort ?? this.sort),
      );

  /// The query parameters of a search: the defaults are left out, so the
  /// URL says only what is not obvious.
  static Map<String, String> queriesOf({
    required String text,
    required SearchSort sort,
  }) => {
    if (text.isNotEmpty) 'q': text,
    if (sort != SearchSort.relevance) 'sort': sort.name,
  };

  static SearchSort sortOf(String? name) =>
      SearchSort.values.asNameMap()[name] ?? SearchSort.relevance;

  @override
  Type? get layout => DocsLayout;

  @override
  Uri toUri() => appLocation(DocsRouteId.search, query: queries);

  @override
  Widget build(covariant AppCoordinator coordinator, BuildContext context) =>
      DocsSearchPage(coordinator: coordinator, route: this);
}
