import 'package:flutter/foundation.dart' show immutable, listEquals;

/// One page as `assets/docs/manifest.json` lists it.
@immutable
final class DocsManifestEntry {
  const DocsManifestEntry({
    required this.slug,
    required this.title,
    required this.label,
    required this.group,
    required this.order,
    required this.hash,
  });

  factory DocsManifestEntry.fromJson(Map<String, Object?> json) =>
      DocsManifestEntry(
        slug: json['slug']! as String,
        title: json['title']! as String,
        label: json['label'] as String? ?? json['title']! as String,
        group: json['group'] as String? ?? '',
        order: json['order']! as int,
        hash: json['hash']! as String,
      );

  /// The file name without `.md`: `/docs/<slug>`.
  final String slug;

  /// The page's first `#` heading.
  final String title;

  /// The short title the sidebar shows.
  final String label;

  /// The sidebar group the page is listed under.
  final String group;

  /// The page's place in the sidebar, from 0.
  final int order;

  /// The hash of the page's source: a different one means the page changed.
  final String hash;

  Map<String, Object?> toJson() => {
    'slug': slug,
    'title': title,
    'label': label,
    'group': group,
    'order': order,
    'hash': hash,
  };

  @override
  bool operator ==(Object other) =>
      other is DocsManifestEntry &&
      other.slug == slug &&
      other.title == title &&
      other.label == label &&
      other.group == group &&
      other.order == order &&
      other.hash == hash;

  @override
  int get hashCode => Object.hash(slug, title, label, group, order, hash);

  @override
  String toString() => 'DocsManifestEntry($slug, #$order)';
}

/// What pages there are, in the sidebar's order: `assets/docs/manifest.json`,
/// written by `tool/sync_docs.dart` from the repository's `docs/`.
@immutable
final class DocsManifest {
  DocsManifest(List<DocsManifestEntry> pages)
    : pages = List.unmodifiable(pages);

  factory DocsManifest.fromJson(Map<String, Object?> json) => DocsManifest([
    for (final page in json['pages']! as List<Object?>)
      DocsManifestEntry.fromJson(page! as Map<String, Object?>),
  ]);

  /// Every page, in the sidebar's order.
  final List<DocsManifestEntry> pages;

  late final Map<String, DocsManifestEntry> _bySlug = {
    for (final page in pages) page.slug: page,
  };

  /// The page [slug], or `null` when there is none.
  DocsManifestEntry? operator [](String slug) => _bySlug[slug];

  /// The pages grouped the way the sidebar lists them, groups in the order
  /// their first page comes.
  List<(String group, List<DocsManifestEntry> pages)> get groups {
    final byGroup = <String, List<DocsManifestEntry>>{};
    for (final page in pages) {
      byGroup.putIfAbsent(page.group, () => []).add(page);
    }
    return [for (final MapEntry(:key, :value) in byGroup.entries) (key, value)];
  }

  /// The page before [slug] in the sidebar, for "previous" at the bottom of
  /// a page.
  DocsManifestEntry? before(String slug) {
    final index = pages.indexWhere((page) => page.slug == slug);
    return index > 0 ? pages[index - 1] : null;
  }

  /// The page after [slug].
  DocsManifestEntry? after(String slug) {
    final index = pages.indexWhere((page) => page.slug == slug);
    return index >= 0 && index < pages.length - 1 ? pages[index + 1] : null;
  }

  Map<String, Object?> toJson() => {
    'pages': [for (final page in pages) page.toJson()],
  };

  @override
  bool operator ==(Object other) =>
      other is DocsManifest && listEquals(other.pages, pages);

  @override
  int get hashCode => Object.hashAll(pages);
}
