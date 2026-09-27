/// Opening the live feed's socket the way each platform allows: with client
/// pings where dart:io can send them, as a browser keeps it alive by itself
/// everywhere else.
library;

export 'package:docs_example/features/sync/data/live_feed_socket_native.dart'
    if (dart.library.js_interop) 'live_feed_socket_web.dart';
