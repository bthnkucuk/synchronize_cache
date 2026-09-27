import 'package:web_socket_channel/io.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

/// On dart:io the handshake carries [headers], and [pingInterval] lets the
/// client notice a connection that died without a close frame — a laptop
/// that slept, a network that changed under it.
WebSocketChannel connectWebSocket(
  Uri url, {
  Map<String, String> headers = const {},
  Duration? pingInterval,
}) => IOWebSocketChannel.connect(
  url,
  headers: headers,
  pingInterval: pingInterval,
);
