import 'package:flutter/foundation.dart' show immutable;

import 'package:docs_example/features/docs/model/docs_manifest.dart';

/// Where a link inside a page leads.
@immutable
sealed class DocLink {
  const DocLink();

  /// Resolves [href], a link on the page [from].
  ///
  /// The pages link to each other the way GitHub renders them — `./x.md`,
  /// `x.md#anchor`, `#anchor` — and a few still the way the old VitePress
  /// site did (`/guide/…/x`, `/api/…`). Everything that is a page of
  /// [manifest] becomes a route of the app; a file of the repository that
  /// is not a page opens on GitHub, and an API symbol on pub.dev.
  factory DocLink.resolve(
    String href, {
    required String from,
    required DocsManifest manifest,
  }) {
    final trimmed = href.trim();
    if (trimmed.startsWith('#')) return InPageLink(trimmed.substring(1));
    final uri = Uri.tryParse(trimmed);
    if (uri == null) return ExternalLink(Uri.parse(repositoryBlob));
    if (uri.hasScheme) return ExternalLink(uri);
    final anchor = uri.hasFragment && uri.fragment.isNotEmpty
        ? uri.fragment
        : null;

    final path = uri.path;
    if (path.startsWith('/api/')) return ExternalLink(apiReference(path));

    final String repositoryPath;
    if (path.startsWith('/')) {
      // A route of the old site: /guide/<workspace>/<slug>, /comparison.
      final slug = uri.pathSegments.where((s) => s.isNotEmpty).lastOrNull;
      if (slug != null && manifest[_withoutMd(slug)] != null) {
        return PageLink(_withoutMd(slug), anchor: anchor);
      }
      repositoryPath = path.substring(1);
    } else {
      repositoryPath = Uri.parse('docs/$from.md').resolveUri(uri).path;
    }

    final segments = repositoryPath.split('/');
    if (segments.length == 2 &&
        segments.first == 'docs' &&
        segments.last.endsWith('.md')) {
      final slug = _withoutMd(segments.last);
      if (manifest[slug] != null) return PageLink(slug, anchor: anchor);
    }
    return ExternalLink(
      Uri.parse('$repositoryBlob$repositoryPath').replace(fragment: anchor),
    );
  }

  /// Where the repository's files are read on GitHub.
  static const repositoryBlob =
      'https://github.com/cherrypick-agency/synchronize_cache/blob/main/';

  /// The packages of the family, longest name first so that
  /// `offline_first_sync_drift_rest` is not read as
  /// `offline_first_sync_drift`.
  static const _packages = [
    'offline_first_sync_drift_rest',
    'sync_socket_wake_listener',
    'offline_first_sync_drift',
    'search_engine',
    'drift_helpers',
  ];

  /// A symbol page of the old site's API reference
  /// (`/api/package-<package>_<library>/<Symbol>`), which was not carried
  /// over: the library's page on pub.dev lists the same symbols, current.
  static Uri apiReference(String path) {
    final segments = path.split('/').where((s) => s.isNotEmpty).toList();
    final scope = segments.length > 1
        ? segments[1].replaceFirst('package-', '')
        : '';
    for (final package in _packages) {
      if (scope.startsWith('${package}_')) {
        final library = scope.substring(package.length + 1);
        return Uri.parse(
          'https://pub.dev/documentation/$package/latest/$library/'
          '$library-library.html',
        );
      }
    }
    return Uri.parse('https://pub.dev/packages/offline_first_sync_drift');
  }

  static String _withoutMd(String name) =>
      name.endsWith('.md') ? name.substring(0, name.length - 3) : name;
}

/// A heading of the page the link is on.
final class InPageLink extends DocLink {
  const InPageLink(this.anchor);

  final String anchor;

  @override
  bool operator ==(Object other) =>
      other is InPageLink && other.anchor == anchor;

  @override
  int get hashCode => anchor.hashCode;

  @override
  String toString() => 'InPageLink(#$anchor)';
}

/// Another page of the documentation, at [anchor] when there is one.
final class PageLink extends DocLink {
  const PageLink(this.slug, {this.anchor});

  final String slug;
  final String? anchor;

  @override
  bool operator ==(Object other) =>
      other is PageLink && other.slug == slug && other.anchor == anchor;

  @override
  int get hashCode => Object.hash(slug, anchor);

  @override
  String toString() => 'PageLink($slug${anchor == null ? '' : '#$anchor'})';
}

/// Anything outside the documentation, opened in a new tab.
final class ExternalLink extends DocLink {
  const ExternalLink(this.url);

  final Uri url;

  @override
  bool operator ==(Object other) => other is ExternalLink && other.url == url;

  @override
  int get hashCode => url.hashCode;

  @override
  String toString() => 'ExternalLink($url)';
}
