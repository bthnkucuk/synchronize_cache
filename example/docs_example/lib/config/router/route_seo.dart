import 'package:docs_example/config/router/app_route.dart';
import 'package:docs_example/core/seo/description.dart';
import 'package:docs_example/core/seo/seo_meta.dart';
import 'package:flutter/foundation.dart';
import 'package:zenrouter/zenrouter.dart';

export 'package:docs_example/core/seo/description.dart';
export 'package:docs_example/core/seo/seo_meta.dart';

/// The site every page belongs to: the name its titles end with, and what
/// it is about.
///
/// The one place the name is written for a title: `MaterialApp.title` and
/// the landing page read it, and `web/index.html` — what a browser shows
/// before the app runs, and all a link preview ever reads — says the same
/// (a test compares them).
abstract final class Site {
  /// `offline_first_sync_drift`: the end of every page's title.
  static const name = 'offline_first_sync_drift';

  /// What the site is, after its name in the landing page's title.
  static const tagline = 'offline-first sync for Dart & Flutter';

  /// The landing page's description, and the site's.
  static const description =
      'Offline-first data sync for Dart and Flutter on drift: an outbox, '
      'field-level conflict resolution, full-text search and live wake-ups. '
      'Docs and a demo app.';

  /// What a page that says nothing of itself shows: the site.
  static const meta = SeoMeta(title: name, description: description);
}

/// A page with a title and a description of its own — zenrouter's
/// `RouteSeo` recipe (`doc/recipes/url-strategies.md`, "SEO Meta Tags"),
/// with what a page says about itself and nothing of how it is written.
///
/// The route says what it is ([title], [description] and what else it has)
/// and `RouteSeoSync` writes it while the route is the page on screen:
/// from the coordinator, once per navigation — not from `build`, which runs
/// for every section and every open tab of the demo, on screen or not, and
/// again on each rebuild. A sheet or a dialog has none: it lies over a page
/// and leaves the page's title as it was.
///
/// The routes of a part of the app the web build downloads later — the
/// demo, the log, the design gallery — say it in their part: the main
/// bundle only knows this mixin. Until such a route is on screen, the tab
/// keeps the title of the page it was opened from, or `web/index.html`'s on
/// a first visit, just as the address bar keeps its URL: the route that is
/// coming may still redirect (the demo's sign-in), and a title is only
/// right for a page that is there.
mixin RouteSeo on AppRoute {
  /// What the page is — the first part of the document's title:
  /// `Quick Start` in `Quick Start · offline_first_sync_drift`.
  String get title;

  /// What a search engine shows under the title: a sentence or two, cut to
  /// [maxDescriptionLength] characters where it is written.
  String get description;

  /// Comma-separated keywords; none by default.
  String? get keywords => null;

  /// The preview image of a shared link; none by default — the site has no
  /// card image of its own yet (`web/icons` are Flutter's logo).
  String? get ogImage => null;

  /// `og:type`: a page of the docs is an `article`.
  String get ogType => 'website';

  /// `noindex` for a page a search engine should not list: a URL nobody
  /// knows, a search. `null` for every other.
  String? get robots => null;

  /// The page's own URL — its path, without the query, the anchor or the
  /// sticky `?device=` — which search engines list it under. `null` for a
  /// page with no URL of its own worth listing.
  Uri? get canonicalUrl => Uri(path: toUri().path);

  /// The browser tab's title: `<page> · <site>`.
  String get documentTitle => '$title · ${Site.name}';

  /// What else changes this page's meta while it is on screen. A route with
  /// query parameters is re-titled as its query changes — typed into, or
  /// merged into it by zenrouter's `onUpdate` — without a navigation.
  Listenable? get seoUpdates => switch (this) {
    final RouteQueryParameters withQueries => withQueries.queryNotifier,
    _ => null,
  };

  /// All of it, as the document's head gets it.
  SeoMeta get seo => SeoMeta(
    title: documentTitle,
    description: asDescription(description),
    keywords: keywords,
    image: ogImage,
    type: ogType,
    robots: robots,
    canonical: canonicalUrl,
  );
}
