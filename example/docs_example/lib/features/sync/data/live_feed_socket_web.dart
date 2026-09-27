import 'package:web_socket_channel/web_socket_channel.dart';

/// Opens the feed at [url]; a browser keeps the connection alive by itself.
WebSocketChannel openLiveFeedSocket(Uri url) => WebSocketChannel.connect(url);
