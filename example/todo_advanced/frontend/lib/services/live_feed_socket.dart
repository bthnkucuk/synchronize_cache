/// Opening the live feed's socket the way each platform allows: with client
/// pings where dart:io can send them, and as a browser keeps it alive by
/// itself everywhere else — what the wake listener does when it opens one.
library;

export 'live_feed_socket_native.dart'
    if (dart.library.js_interop) 'live_feed_socket_web.dart';
