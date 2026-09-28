import 'dart:async';

import 'package:docs_example/config/di.dart';
import 'package:docs_example/config/router/app_route.dart';
import 'package:docs_example/config/router/coordinator.dart';
import 'package:docs_example/config/router/module.dart';
import 'package:docs_example/config/router/route_seo.dart';
import 'package:docs_example/core/deferred_part.dart';
import 'package:docs_example/design/design.dart';
import 'package:docs_example/features/demo/views/demo_layout.dart';
import 'package:docs_example/features/docs/views/docs_view.dart';
import 'package:docs_example/features/home/views/landing_view.dart';
import 'package:docs_example/features/logs/views/logs_layout.dart';
import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

/// A page that could not open because a part of the app did not arrive —
/// the demo, the log's page or the design gallery, which the web build
/// downloads the first time they are opened: why ([failure], a `Message`),
/// and the way to try again.
///
/// Like the not-found page it keeps the URL that was asked for — the
/// address bar says what did not open, and a refresh tries again — and it
/// stands in the section that URL opens in.
final class PartFailedRoute extends AppRoute with RouteSeo {
  new({required this.uri, required this.failure});

  /// What was asked for.
  final Uri uri;

  /// Why it did not open.
  final PartLoadFailure failure;

  @override
  Type? get layout => switch (AppRouteModule.sectionOf(uri)) {
    AppSection.docs => DocsLayout,
    AppSection.demo => DemoLayout,
    AppSection.logs => LogsLayout,
    AppSection.home || null => HomeLayout,
  };

  @override
  Uri toUri() => uri;

  @override
  List<Object?> get props => [uri];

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
/// then the page asked for, in this one's place.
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
      onPressed: () =>
          unawaited(DI.coordinator.openUri(route.uri, instead: route)),
      child: const Text('Try again'),
    ),
  );
}
