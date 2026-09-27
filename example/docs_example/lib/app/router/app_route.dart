import 'package:flutter/widgets.dart';
import 'package:zenrouter/zenrouter.dart';

import 'package:docs_example/app/router/coordinator.dart';
import 'package:docs_example/app/router/route_id.dart';

/// Every screen of the app: a URL, and what it builds.
abstract class AppRoute extends RouteTarget with RouteUnique {
  @override
  Widget build(covariant AppCoordinator coordinator, BuildContext context);
}

/// The query parameters every URL of the app carries along.
///
/// `?device=B` names the device a tab pretends to be (see `Device`). In a
/// hash URL it usually sits before the `#`, where the browser keeps it
/// whatever the app does; opened as `#/app?device=B` — or with path URLs —
/// it is part of the route instead, and every route has to hand it on, or
/// the next navigation would quietly turn the tab into device A.
abstract final class StickyQuery {
  static Map<String, String> _values = const {};

  /// What every route adds to its query.
  static Map<String, String> get values => _values;

  /// Set once at startup, from the route the app was opened at.
  static void configure(Map<String, String> values) =>
      _values = Map.unmodifiable(values);

  /// [query] without the sticky parameters — what a route itself is about.
  static Map<String, String> strip(Map<String, String> query) => {
    for (final MapEntry(:key, :value) in query.entries)
      if (!_values.containsKey(key)) key: value,
  };
}

/// The URL of the route [id]: the manifest's pattern, the route's own
/// [query], [anchor] as the fragment, and the sticky query.
///
/// The one way a route builds its URL, so matching and reverse routing can
/// never disagree.
Uri appLocation(
  RouteId id, {
  Map<String, String> pathParameters = const {},
  Map<String, String> query = const {},
  String? anchor,
}) => AppCoordinator.manifest.location(
  id,
  pathParameters: pathParameters,
  queryParameters: {...query, ...StickyQuery.values},
  fragment: anchor == null || anchor.isEmpty ? null : anchor,
);
