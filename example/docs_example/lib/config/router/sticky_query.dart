/// The query parameters every URL of the app carries along.
///
/// `?device=B` names the device a tab pretends to be (see `Device`). In a
/// hash URL it usually sits before the `#`, where the browser keeps it
/// whatever the app does; opened as `#/app?device=B` — or with path URLs —
/// it is part of the route instead, and every route has to hand it on, or
/// the next navigation would quietly turn the tab into device A.
///
/// With several windows of the demo on the page, one device each
/// (`DemoWindows`), `device` names the window in focus — the one whose
/// route the URL is — and `devices=A,C` the others: a refresh, a link or the
/// browser's back brings every one of them back.
///
/// They belong to no route's query codec: `appLocation` adds them to every
/// URL the app writes, and a codec's `applyToQueries` leaves a key it does
/// not own where it was.
abstract final class StickyQuery {
  /// The parameters that are never a route's own.
  static const keys = {'device', 'devices'};

  static Map<String, String> _values = const {};
  static Map<String, String> Function()? _windows;

  /// What every route adds to its query: what the page was opened with,
  /// and the demo's windows when the page shows more than its own device's.
  static Map<String, String> get values {
    final windows = _windows?.call();
    if (windows == null || windows.isEmpty) return _values;
    return {..._values, ...windows};
  }

  /// Set once at startup, from the route the app was opened at.
  static void configure(Map<String, String> values) =>
      _values = Map.unmodifiable(values);

  /// What the demo's windows add to [values] from now on — `device` and
  /// `devices` — or nothing, with `null`.
  static void followWindows(Map<String, String> Function()? windows) =>
      _windows = windows;

  /// Whether [windows] is what [values] follows.
  static bool follows(Map<String, String> Function() windows) =>
      _windows == windows;

  /// [query] without the sticky parameters — what a route itself is about.
  static Map<String, String> strip(Map<String, String> query) => {
    for (final MapEntry(:key, :value) in query.entries)
      if (!keys.contains(key) && !_values.containsKey(key)) key: value,
  };
}
