import 'package:web_socket_channel/io.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

/// Opens the feed at [url], pinging every 30 s: a connection that died
/// without a close — a laptop that slept — is noticed within a minute.
WebSocketChannel openLiveFeedSocket(Uri url) =>
    IOWebSocketChannel.connect(url, pingInterval: const Duration(seconds: 30));
