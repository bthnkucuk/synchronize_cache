import 'dart:async';

import 'package:docs_example/config/di.dart';
import 'package:docs_example/config/router/app_route.dart';
import 'package:docs_example/config/router/coordinator.dart';
import 'package:docs_example/config/router/route_seo.dart';
import 'package:docs_example/core/deferred_part.dart';
import 'package:docs_example/design/design.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';
import 'package:zenrouter/zenrouter.dart';

/// A page that could not open because a part of the app did not arrive —
/// the demo, the log's page or the design gallery, which the web build
/// downloads the first time they are opened: why ([failure], a `Message`),
/// and the way to try again.
///
/// The binding of the route asked for makes it in the route's place (the
/// route module's `_inPart`). Like the not-found page it keeps the URL that
/// was asked for — the address bar says what did not open, and a refresh
/// tries again — and it stands in the section that URL opens in ([layout]).
final class PartFailedRoute extends AppRoute
    with RouteSeo
    implements RouteDeepLink {
  new({required this.uri, required this.failure, required this.layout});

  /// What was asked for.
  final Uri uri;

  /// Why it did not open.
  final PartLoadFailure failure;

  /// The layout of the section [uri] opens in.
  @override
  final Type layout;

  @override
  Uri toUri() => uri;

  @override
  List<Object?> get props => [uri];

  @override
  DeeplinkStrategy get deeplinkStrategy => .custom;

  /// Made by a binding whose part did not arrive, the page is shown. Opened
  /// again — "Try again", or its section opened again from the site — it
  /// tries again: the page asked for, in this one's place, or this page
  /// once more when the part does not arrive this time either.
  @override
  Future<void> deeplinkHandler(
    covariant AppCoordinator coordinator,
    Uri _,
  ) async {
    final path = stackPath;
    if (path is! NavigationPath<AppRoute>) return coordinator.navigate(this);
    final route = (await coordinator.parseRouteFromUri(uri))!;
    if (route is PartFailedRoute) return coordinator.navigate(this);
    path.remove(this);
    await coordinator.recover(route);
  }

  @override
  String get title => 'Download failed';

  @override
  String get description =>
      '${failure.localized} The connection may be down, or the site was '
      'updated while this page was open.';

  /// Not the page that was asked for: nothing a search engine should list.
  @override
  String get robots => 'noindex';

  @override
  Uri? get canonicalUrl => null;

  @override
  Widget build(covariant AppCoordinator coordinator, BuildContext context) =>
      PartFailedView(route: this);
}

/// The failure in the design's error state, and "Try again": the part,
/// then the page asked for, in this one's place and its history entry.
final class PartFailedView extends StatelessWidget {
  const new({super.key, required this.route});

  final PartFailedRoute route;

  @override
  Widget build(BuildContext context) => AppEmptyState.error(
    icon: LucideIcons.cloudOff,
    title: route.failure.localized,
    message:
        'The connection may be down, or the site was updated while this '
        'page was open. Try again, or reload the page.',
    action: FilledButton(
      onPressed: () {
        final coordinator = DI.coordinator;
        unawaited(
          coordinator.runNavigationTransaction(
            () => coordinator.recover(route),
            historyIntent: .replace,
          ),
        );
      },
      child: const Text('Try again'),
    ),
  );
}
