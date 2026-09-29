/// The windows' last tabs, in memory.
abstract final class WindowTabMemory {
  static final Map<String, String> _tabs = {};

  /// The last tab kept under [key], as a URL.
  static String? recall(String key) => _tabs[key];

  /// Keeps [location] under [key].
  static void remember(String key, String location) => _tabs[key] = location;

  /// Forgets every window's tab — a test's fresh page.
  static void clear() => _tabs.clear();
}
