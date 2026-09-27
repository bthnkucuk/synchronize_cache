import 'package:flutter/widgets.dart';
import 'package:zenrouter/zenrouter.dart';

import 'package:docs_example/home/not_found_page.dart';
import 'package:docs_example/app/router/app_route.dart';
import 'package:docs_example/app/router/coordinator.dart';
import 'package:docs_example/app/router/home_routes.dart';

/// A URL no pattern of the manifest matches. It keeps the URL — a refresh
/// shows the same page, and the address bar says what was asked for — and
/// shows it inside the shell, so the way out is one tap.
class NotFoundRoute extends AppRoute with RouteNotFound {
  NotFoundRoute(this.uri);

  /// What was asked for.
  final Uri uri;

  @override
  Type? get layout => HomeLayout;

  @override
  Uri toUri() => uri;

  @override
  List<Object?> get props => [uri];

  @override
  Widget build(covariant AppCoordinator coordinator, BuildContext context) =>
      NotFoundPage(coordinator: coordinator, uri: uri);
}
