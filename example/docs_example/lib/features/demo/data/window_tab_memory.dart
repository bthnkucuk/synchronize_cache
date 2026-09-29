/// The tab each window of the demo was last on, for a refresh of the page:
/// the address bar says the focused window's route, and the others used to
/// come back at their first tab (multi-window review 2026-09-29).
///
/// A browser keeps it in the tab's `sessionStorage` — gone with the tab,
/// kept through a refresh; elsewhere a map in memory, since a native build
/// has Flutter's restoration for a restart.
library;

export 'package:docs_example/features/demo/data/window_tab_memory_native.dart'
    if (dart.library.js_interop) 'window_tab_memory_web.dart';

/// The key a window's last tab is kept under: its device, and who is
/// signed in there — another user's items are not this one's.
String windowTabKey(String deviceId, String userId) =>
    'docs_example.window-tab.$deviceId.$userId';
