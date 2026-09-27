import 'package:web_socket_channel/web_socket_channel.dart';

/// A browser sets no headers on a WebSocket and pings by itself: [headers]
/// and [pingInterval] are ignored here. Sign in with the query instead.
WebSocketChannel connectWebSocket(
  Uri url, {
  Map<String, String> headers = const {},
  Duration? pingInterval,
}) => WebSocketChannel.connect(url);
