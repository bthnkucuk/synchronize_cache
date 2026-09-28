import 'package:docs_example/core/seo/meta_sink.dart';
import 'package:web/web.dart' as web;

/// The document's head of the page the app runs in.
MetaSink platformMetaSink() => const WebMetaSink();

/// Writes a page's tags into the document's head with `package:web` — the
/// same tags meta_seo writes (`description`, `og:*`, `twitter:*`,
/// `robots`), plus what it cannot: `<link rel="canonical">`, and removing a
/// tag the page on screen does not have, so a `noindex` or an image of the
/// page before never stays behind.
///
/// Each tag is found by its name ([HeadTag.selector]) and changed in place,
/// or added at the end of the head, or removed. The values are set as
/// attributes, never parsed as HTML.
final class WebMetaSink implements MetaSink {
  const new();

  @override
  void write(SeoMeta meta) {
    final head = web.document.head;
    if (head == null) return;
    final base = Uri.parse(web.document.baseURI);
    for (final tag in headTags(meta, base: base)) {
      final existing = head.querySelector(tag.selector);
      final value = tag.value;
      if (value == null) {
        existing?.remove();
        continue;
      }
      if (existing != null) {
        existing.setAttribute(tag.kind.valueAttribute, value);
        continue;
      }
      head.appendChild(
        web.document.createElement(tag.kind.element)
          ..setAttribute(tag.kind.keyAttribute, tag.key)
          ..setAttribute(tag.kind.valueAttribute, value),
      );
    }
  }
}
