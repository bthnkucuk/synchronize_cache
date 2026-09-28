import 'package:docs_example/core/seo/seo_meta.dart';
import 'package:flutter/foundation.dart' show immutable;

export 'package:docs_example/core/seo/seo_meta.dart';

/// Where the meta of the page on screen goes — `message_sink.dart`'s shape:
/// the app says what, the sink knows where.
///
/// The document's title is not the sink's: `RouteSeoSync` sets it through
/// Flutter's `SystemChrome`, which works with any sink, or none.
abstract interface class MetaSink {
  /// Makes the document's tags say [meta] — every tag of [headTags]: a tag
  /// [meta] has no value for is removed, so nothing of the page before
  /// stays behind.
  void write(SeoMeta meta);
}

/// The sink of a platform with no document — Android, iOS, the tests; the
/// browser's is `platformMetaSink()` (`platform_meta_sink.dart`).
final class NoopMetaSink implements MetaSink {
  const new();

  @override
  void write(SeoMeta meta) {}
}

/// Which attribute names a [HeadTag], and which one holds its value.
enum HeadTagKind {
  /// `<meta name="…" content="…">`: the description, Twitter's tags.
  metaName('meta', 'name', 'content'),

  /// `<meta property="…" content="…">`: Open Graph's tags.
  metaProperty('meta', 'property', 'content'),

  /// `<link rel="…" href="…">`: the canonical URL.
  link('link', 'rel', 'href');

  const new(this.element, this.keyAttribute, this.valueAttribute);

  /// The element's tag name.
  final String element;

  /// The attribute that names the tag: [HeadTag.key] is its value.
  final String keyAttribute;

  /// The attribute that holds [HeadTag.value].
  final String valueAttribute;
}

/// One tag of the document's head: set to [value], or removed when [value]
/// is `null`.
@immutable
final class HeadTag {
  const new(this.kind, this.key, this.value);

  final HeadTagKind kind;

  /// `description`, `og:title`, `canonical`, …
  final String key;

  final String? value;

  /// The CSS selector of the tag in the head. [key] is always one of the
  /// app's own names ([headTags]), never text from a page.
  String get selector => '${kind.element}[${kind.keyAttribute}="$key"]';

  @override
  bool operator ==(Object other) =>
      other is HeadTag &&
      other.kind == kind &&
      other.key == key &&
      other.value == value;

  @override
  int get hashCode => Object.hash(kind, key, value);

  @override
  String toString() => 'HeadTag(${kind.name} $key: $value)';
}

/// The tags [meta] sets in the document's head, in the order they are
/// written, each with a value or `null` for a tag the page does not have.
///
/// A URL of the app — the canonical one, a relative image — is made
/// absolute against [base], the document's base URL (`<base href>`), so a
/// build served under a sub-path (`--base-href /sub/`) names its pages
/// there. What stays the same on every page — `og:site_name`, the Twitter
/// card's kind, the theme's color — is in `web/index.html` and not here.
List<HeadTag> headTags(SeoMeta meta, {required Uri base}) {
  String? absolute(String? url) {
    if (url == null) return null;
    final uri = Uri.parse(url);
    if (uri.hasScheme) return url;
    // A path of the app is relative to the base, not to the host's root.
    final path = url.startsWith('/') ? url.substring(1) : url;
    return base.resolve(path).toString();
  }

  final canonical = absolute(meta.canonical?.toString());
  final image = absolute(meta.image);
  return [
    HeadTag(.metaName, 'description', meta.description),
    HeadTag(.metaName, 'keywords', meta.keywords),
    HeadTag(.metaName, 'robots', meta.robots),
    HeadTag(.link, 'canonical', canonical),
    HeadTag(.metaProperty, 'og:title', meta.title),
    HeadTag(.metaProperty, 'og:description', meta.description),
    HeadTag(.metaProperty, 'og:type', meta.type),
    HeadTag(.metaProperty, 'og:url', canonical),
    HeadTag(.metaProperty, 'og:image', image),
    HeadTag(.metaName, 'twitter:title', meta.title),
    HeadTag(.metaName, 'twitter:description', meta.description),
    HeadTag(.metaName, 'twitter:image', image),
  ];
}
