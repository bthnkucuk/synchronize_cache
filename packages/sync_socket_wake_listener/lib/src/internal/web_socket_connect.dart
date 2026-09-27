// The default way to open a WebSocket: with headers and client pings where
// dart:io is there to send them, as the browser allows everywhere else.
export 'package:sync_socket_wake_listener/src/internal/web_socket_connect_web.dart'
    if (dart.library.io) 'package:sync_socket_wake_listener/src/internal/web_socket_connect_io.dart';
