import 'package:docs_example/design/src/page_focus_native.dart'
    if (dart.library.js_interop) 'package:docs_example/design/src/page_focus_web.dart';
import 'package:flutter/foundation.dart';

/// Whether the page the app runs in still has the browser's focus while
/// the Flutter view lost it — the focus went *inside* the page: the element
/// that had it was removed or covered (a route opened over it, a route
/// closed with it), which with the accessibility tree on happens at every
/// click. Then the app puts it back where it belongs (`AppRouteFocusTrap`,
/// `AppFocusReturn`). When the reader went elsewhere — the address bar,
/// another window, the developer tools — it is theirs, and the app leaves
/// it there.
///
/// Off the web a view that lost the focus is a window the system
/// deactivated: never the app's to take back.
abstract final class AppPageFocus {
  /// Whether the page has the browser's focus now.
  static bool get has => debugHas?.call() ?? pageHasFocus();

  /// What a test says instead — a browser's page, in a test that plays one.
  @visibleForTesting
  static bool Function()? debugHas;
}
