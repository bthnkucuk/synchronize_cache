import 'package:flutter/foundation.dart' show immutable;

/// What the browser's tab and a crawler read of one page: the document's
/// title, and the `<meta>` and `<link>` tags of its head.
///
/// A route says what it is with `RouteSeo`; `RouteSeoSync` writes the page
/// on screen's — the title through Flutter's `SystemChrome`, the tags
/// through a `MetaSink`.
@immutable
final class SeoMeta {
  const new({
    required this.title,
    required this.description,
    this.keywords,
    this.image,
    this.type = 'website',
    this.robots,
    this.canonical,
  });

  /// The document's title, as the browser's tab shows it:
  /// `Quick Start · offline_first_sync_drift`.
  final String title;

  /// What a search engine shows under the title: `<meta name="description">`,
  /// and the Open Graph and Twitter descriptions.
  final String description;

  /// `<meta name="keywords">`, comma-separated; none when `null`.
  final String? keywords;

  /// The preview image of a shared link (`og:image`, `twitter:image`): a URL,
  /// absolute or relative to the site's base; none when `null`.
  final String? image;

  /// `og:type`: `website`, or `article` for a page of the docs.
  final String type;

  /// `<meta name="robots">`: `noindex` for a page that is not one — a URL
  /// nobody knows, search results. `null` leaves the default, index and
  /// follow, and writes no tag.
  final String? robots;

  /// The page's own URL inside the app — a path, without the query or the
  /// fragment: `<link rel="canonical">` and `og:url`, made absolute against
  /// the site's base where they are written. None when `null`.
  final Uri? canonical;

  @override
  bool operator ==(Object other) =>
      other is SeoMeta &&
      other.title == title &&
      other.description == description &&
      other.keywords == keywords &&
      other.image == image &&
      other.type == type &&
      other.robots == robots &&
      other.canonical == canonical;

  @override
  int get hashCode =>
      Object.hash(title, description, keywords, image, type, robots, canonical);

  @override
  String toString() => 'SeoMeta($title)';
}
