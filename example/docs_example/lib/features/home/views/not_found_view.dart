import 'dart:async';

import 'package:docs_example/config/di.dart';
import 'package:docs_example/config/router/app_route.dart';
import 'package:docs_example/config/router/coordinator.dart';
import 'package:docs_example/config/router/route_seo.dart';
import 'package:docs_example/design/design.dart';
import 'package:docs_example/features/home/views/landing_view.dart';
import 'package:docs_example/features/search/model/docs_search_query.dart';
import 'package:docs_example/features/search/views/search_view.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';
import 'package:zenrouter/zenrouter.dart';

/// A URL no pattern of the manifest matches. It keeps the URL — a refresh
/// shows the same page, and the address bar says what was asked for — and
/// shows it inside the site's frame, so the way out is one tap.
final class NotFoundRoute extends AppRoute with RouteNotFound, RouteSeo {
  new(this.uri);

  /// What was asked for.
  final Uri uri;

  @override
  Type? get layout => HomeLayout;

  @override
  Uri toUri() => uri;

  @override
  List<Object?> get props => [uri];

  @override
  String get title => 'Page not found';

  @override
  String get description =>
      'Nothing lives at ${uri.path}: the address may be mistyped, or the '
      'page may have moved.';

  /// Not a page: a search engine that finds the URL leaves it out.
  @override
  String get robots => 'noindex';

  @override
  Uri? get canonicalUrl => null;

  @override
  Widget build(covariant AppCoordinator coordinator, BuildContext context) =>
      NotFoundView(uri: uri);
}

/// A URL no route matches: what was asked for, and the ways on.
final class NotFoundView extends StatelessWidget {
  const new({super.key, required this.uri});

  final Uri uri;

  @override
  Widget build(BuildContext context) => AppEmptyState(
    icon: LucideIcons.compass,
    title: 'Nothing lives at ${uri.path}',
    message: 'The address may be mistyped, or the page may have moved.',
    action: Wrap(
      spacing: AppTokens.spaceSm,
      runSpacing: AppTokens.spaceSm,
      alignment: .center,
      children: [
        FilledButton(
          onPressed: () => unawaited(DI.coordinator.navigate(LandingRoute())),
          child: const Text('Home'),
        ),
        OutlinedButton(
          onPressed: () => unawaited(
            DI.coordinator.pushOrMoveToTop(
              SearchRoute.withSearch(DocsSearchQuery(text: _searchable(uri))),
            ),
          ),
          child: const Text('Search the docs for it'),
        ),
      ],
    ),
  );

  /// The last word of the path, as a search.
  static String _searchable(Uri uri) {
    final last = uri.pathSegments.where((s) => s.isNotEmpty).lastOrNull ?? '';
    return last.replaceAll(RegExp('[-_]'), ' ');
  }
}
