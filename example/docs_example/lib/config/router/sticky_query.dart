/// The query parameters every URL of the app carries along.
///
/// `?device=B` names the device a tab pretends to be (see `Device`). In a
/// hash URL it usually sits before the `#`, where the browser keeps it
/// whatever the app does; opened as `#/app?device=B` — or with path URLs —
/// it is part of the route instead, and every route has to hand it on, or
/// the next navigation would quietly turn the tab into device A.
///
/// It belongs to no route's query codec: `appLocation` adds it to every URL
/// the app writes, and a codec's `applyToQueries` leaves a key it does not
/// own where it was.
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
