import 'package:flutter/foundation.dart' show immutable, listEquals;

/// One page as `assets/docs/manifest.json` lists it.
@immutable
final class DocsManifestEntry {
  const new({
    required this.slug,
    required this.title,
    this.description = '',
    required this.label,
    required this.group,
    required this.order,
    required this.hash,
  });

  factory fromJson(Map<String, Object?> json) => DocsManifestEntry(
    slug: json['slug']! as String,
    title: json['title']! as String,
    description: json['description'] as String? ?? '',
    label: json['label'] as String? ?? json['title']! as String,
    group: json['group'] as String? ?? '',
    order: json['order']! as int,
    hash: json['hash']! as String,
  );

  /// The file name without `.md`: `/docs/<slug>`.
  final String slug;

  /// The page's first `#` heading.
  final String title;

  /// What a search engine shows under the page's title: its front matter's
  /// `description`, or its first paragraph, cut to 160 characters — written
  /// by `tool/sync_docs.dart`. Empty in a manifest written before there was
  /// one.
  final String description;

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
    'description': description,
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
      other.description == description &&
      other.label == label &&
      other.group == group &&
      other.order == order &&
      other.hash == hash;

  @override
  int get hashCode =>
      Object.hash(slug, title, description, label, group, order, hash);

  @override
  String toString() => 'DocsManifestEntry($slug, #$order)';
}

/// What pages there are, in the sidebar's order: `assets/docs/manifest.json`,
/// written by `tool/sync_docs.dart` from the repository's `docs/`.
@immutable
final class DocsManifest {
  new(List<DocsManifestEntry> pages) : pages = List.unmodifiable(pages);

  factory fromJson(Map<String, Object?> json) => DocsManifest([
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
  late final List<(String group, List<DocsManifestEntry> pages)> groups = () {
    final byGroup = <String, List<DocsManifestEntry>>{};
    for (final page in pages) {
      byGroup.putIfAbsent(page.group, () => []).add(page);
    }
    return List<(String, List<DocsManifestEntry>)>.unmodifiable([
      for (final MapEntry(:key, :value) in byGroup.entries)
        (key, List<DocsManifestEntry>.unmodifiable(value)),
    ]);
  }();

  /// The rows of a list of the pages — each group's name, then its pages —
  /// as data: the sidebar, the contents sheet and the index build a row
  /// when they show it, not every row whenever they build.
  late final List<DocsListRow> rows = List.unmodifiable([
    for (final (group, pages) in groups) ...[
      DocsGroupRow(group, pages: pages.length),
      for (final page in pages) DocsPageRow(page),
    ],
  ]);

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

/// A row of a list of the docs' pages ([DocsManifest.rows]).
sealed class DocsListRow {
  const new();
}

/// A group's name, over its pages.
final class DocsGroupRow extends DocsListRow {
  const new(this.name, {required this.pages});

  final String name;

  /// How many pages the group has.
  final int pages;
}

/// A page.
final class DocsPageRow extends DocsListRow {
  const new(this.page);

  final DocsManifestEntry page;
}
