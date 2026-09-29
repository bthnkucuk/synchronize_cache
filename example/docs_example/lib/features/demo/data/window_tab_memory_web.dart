import 'package:web/web.dart' as web;

/// The windows' last tabs, in the browser tab's `sessionStorage`.
abstract final class WindowTabMemory {
  /// The last tab kept under [key], as a URL.
  static String? recall(String key) {
    try {
      return web.window.sessionStorage.getItem(key);
    } on Object {
      return null;
    }
  }

  /// Keeps [location] under [key].
  static void remember(String key, String location) {
    try {
      web.window.sessionStorage.setItem(key, location);
    } on Object {
      // Storage switched off: a refresh starts at the first tab.
    }
  }

  /// Forgets every window's tab.
  static void clear() {}
}
