import 'dart:async';

import 'package:meta/meta.dart';
import 'package:sync_socket_wake_listener/src/internal/web_socket_connect.dart';
import 'package:sync_socket_wake_listener/src/wake_channel.dart';
import 'package:web_socket_channel/status.dart' as status;
import 'package:web_socket_channel/web_socket_channel.dart';

/// What a WebSocket handshake carries to sign in.
@immutable
final class WebSocketAuth {
  const WebSocketAuth({this.query = const {}, this.headers = const {}});

  /// Signs in nobody.
  static const none = WebSocketAuth();

  /// Added to the URL's query: the one way to sign in a browser's
  /// WebSocket.
  ///
  /// A URL is written down where a header is not — in the access logs of
  /// the server and of every proxy on the way, in a browser's history of
  /// network requests. Where the server can hand out a ticket that is good
  /// for one connection and a minute, put that here rather than the token
  /// every request carries; off the web, sign in with [headers] alone. The
  /// channel leaves these values out of the reasons it reports.
  final Map<String, String> query;

  /// Sent with the handshake on dart:io platforms. A browser cannot set
  /// headers on a WebSocket, so there they are ignored.
  final Map<String, String> headers;
}

/// Provides the credentials of the next handshake; asked on every attempt.
typedef WebSocketAuthProvider = FutureOr<WebSocketAuth> Function();

/// Opens a WebSocket to [url] with [headers]. A seam for tests; the default
/// uses `IOWebSocketChannel` on dart:io and `WebSocketChannel.connect` in a
/// browser.
typedef WebSocketConnector = WebSocketChannel Function(
  Uri url,
  Map<String, String> headers,
);

/// A [WakeChannel] over a plain WebSocket, for a server that says what
/// changed in a frame format of its own: [parse] turns each message into a
/// wake, or into `null` for a message that is not one.
///
/// Connected is a finished handshake. A closed connection, a failed
/// handshake and an auth provider that throws end the connection and the
/// listener retries — a WebSocket does not reconnect by itself. A close with
/// code 1008 (policy violation), 4401 or 4403 counts as the server refusing
/// the credentials, and on dart:io so does a handshake answered with HTTP 401
/// or 403. A browser does not tell the page why a handshake failed: there a
/// refused handshake is a lost connection, so a server that refuses should
/// accept the upgrade and close with one of those codes.
///
/// The example backend's `GET /ws` feed, for instance, is read by:
///
/// ```dart
/// WebSocketWakeChannel(
///   url: Uri.parse('ws://localhost:8080/ws'),
///   parse: (message) {
///     final frame = jsonDecode(message! as String) as Map<String, Object?>;
///     final kind = frame['kind'];
///     return frame['type'] == 'changed' && kind is String
///         ? WakeMessage(
///             kind,
///             id: frame['id'] as String?,
///             device: frame['device'] as String?,
///           )
///         : null;
///   },
/// )
/// ```
final class WebSocketWakeChannel implements WakeChannel {
  WebSocketWakeChannel({
    required this.url,
    required this._parse,
    this._authProvider,
    this.pingInterval,
    this._connector,
  });

  /// Where the feed is: `ws://` or `wss://`.
  final Uri url;

  /// How often the client pings on dart:io, so that a connection which died
  /// without a close is noticed; `null` sends no pings. Ignored in a
  /// browser, which keeps the connection alive by itself.
  final Duration? pingInterval;

  final WakeMessageParser _parse;
  final WebSocketAuthProvider? _authProvider;
  final WebSocketConnector? _connector;

  final _events = StreamController<WakeChannelEvent>.broadcast();
  final _messages = StreamController<Object?>.broadcast();

  WebSocketChannel? _channel;
  StreamSubscription<Object?>? _subscription;
  bool _announced = false;

  /// What the last handshake carried in its URL: the values of
  /// [WebSocketAuth.query], a token typically. See [_withoutSecrets].
  Iterable<String> _secrets = const [];

  /// Bumped by [disconnect], so a handshake that was still being prepared
  /// gives up instead of opening a connection nobody tracks.
  int _generation = 0;

  /// The generation a handshake is being prepared for. Cleared before that
  /// attempt reports anything, so a connect() in answer to its report is not
  /// taken for a second one.
  int? _opening;

  @override
  Stream<WakeChannelEvent> get events => _events.stream;

  /// Every message the server sent, as it arrived — a `String` for a text
  /// frame, a `List<int>` for a binary one — wakes included. For an app that
  /// shows more of the feed than wakes, such as a count of connected apps;
  /// nothing is kept for a listener that subscribes later.
  Stream<Object?> get messages => _messages.stream;

  @override
  Future<void> connect() async {
    if (_channel != null || _opening == _generation) return;
    final generation = _opening = _generation;
    await _open(generation);
  }

  @override
  Future<void> disconnect() {
    _generation++;
    _opening = null;
    final channel = _channel;
    if (channel != null) _release(channel);
    return Future<void>.value();
  }

  /// Releases the streams; the channel cannot be used afterwards.
  Future<void> dispose() async {
    await disconnect();
    await _events.close();
    await _messages.close();
  }

  Future<void> _open(int generation) async {
    var auth = WebSocketAuth.none;
    final authProvider = _authProvider;
    if (authProvider != null) {
      try {
        final result = authProvider();
        auth = result is Future<WebSocketAuth> ? await result : result;
      } on Object catch (error, stackTrace) {
        if (generation != _generation) return;
        _opening = null;
        _emit(
          WakeChannelError(error, stackTrace, 'the WebSocket auth provider'),
        );
        _emit(WakeChannelDisconnected('the auth provider failed: $error'));
        return;
      }
      if (generation != _generation) return;
    }

    final target = auth.query.isEmpty
        ? url
        : url.replace(queryParameters: {...url.queryParameters, ...auth.query});
    _secrets = [
      for (final value in auth.query.values)
        if (value.isNotEmpty) value,
    ];
    // From here on the attempt is this channel's: connect() sees _channel.
    _opening = null;
    final WebSocketChannel channel;
    try {
      final connector = _connector;
      channel = connector != null
          ? connector(target, auth.headers)
          : connectWebSocket(
              target,
              headers: auth.headers,
              pingInterval: pingInterval,
            );
      _channel = channel;
      _announced = false;
      // Listened to at once: without a subscription a channel never notices
      // that it was closed.
      _subscription = channel.stream.listen(
        (message) => _onMessage(channel, message),
        onDone: () => _onClosed(channel),
        onError: (Object error) => _onFailed(channel, error),
        cancelOnError: true,
      );
    } on Object catch (error) {
      // Not left behind as the current connection: connect() would take it
      // for an open one and never try again.
      _channel = null;
      _emit(
        WakeChannelDisconnected(
          _withoutSecrets(error),
          refused: _refusedBy(error),
        ),
      );
      return;
    }
    try {
      await channel.ready;
    } on Object catch (error) {
      _onFailed(channel, error);
      return;
    }
    _announce(channel);
  }

  /// Reports the connection once: when the handshake completes, or with the
  /// first message if that is delivered first.
  void _announce(WebSocketChannel channel) {
    if (!_isCurrent(channel) || _announced) return;
    _announced = true;
    _emit(const WakeChannelConnected());
  }

  void _onMessage(WebSocketChannel channel, Object? message) {
    if (!_isCurrent(channel)) return;
    _announce(channel);
    if (!_messages.isClosed) _messages.add(message);
    final WakeMessage? wake;
    try {
      wake = _parse(message);
    } on Object catch (error, stackTrace) {
      _emit(WakeChannelError(error, stackTrace, 'parsing a WebSocket message'));
      return;
    }
    if (wake != null) _emit(WakeReceived(wake));
  }

  void _onClosed(WebSocketChannel channel) {
    if (!_isCurrent(channel)) return;
    final code = channel.closeCode;
    final reason = channel.closeReason;
    final why = reason == null || reason.isEmpty ? '' : ' $reason';
    _release(channel);
    _emit(
      WakeChannelDisconnected(
        code == null ? 'connection closed' : 'connection closed ($code$why)',
        refused: const {1008, 4401, 4403}.contains(code),
      ),
    );
  }

  void _onFailed(WebSocketChannel channel, Object error) {
    if (!_isCurrent(channel)) return;
    _release(channel);
    _emit(
      WakeChannelDisconnected(
        _withoutSecrets(error),
        refused: _refusedBy(error),
      ),
    );
  }

  /// A handshake answered with 401 or 403 — dart:io says so in the message.
  static bool _refusedBy(Object error) =>
      RegExp(r'status code:? (401|403)\b').hasMatch('$error');

  /// [error] as a reason, without the values the handshake carried in its
  /// URL.
  ///
  /// dart:io names the URL of a handshake that was not upgraded — "Connection
  /// to 'http://host/ws?token=…' was not upgraded to websocket" — and the
  /// reason goes to the listener's status, its log and `onError`: the token
  /// of every feed signed in with the query (the one way a browser can) was
  /// in all three whenever a proxy or the server answered the upgrade with
  /// an error (security pass, 2026-10-02). Each value is cut out as it was
  /// given and as a URL encodes it.
  String _withoutSecrets(Object error) {
    final reason = '$error';
    if (_secrets.isEmpty) return reason;
    // Match every secret form against the original reason and merge spans so
    // a shorter query value (e.g. "2") can never mutate or split a longer
    // token before it is redacted.
    final spans = <(int, int)>[];
    for (final secret in _secrets) {
      for (final form in {
        secret,
        Uri.encodeQueryComponent(secret),
        Uri.encodeComponent(secret),
      }) {
        for (final match in form.allMatches(reason)) {
          spans.add((match.start, match.end));
        }
      }
    }
    if (spans.isEmpty) return reason;
    spans.sort((a, b) => a.$1 != b.$1 ? a.$1 - b.$1 : b.$2 - a.$2);
    final out = StringBuffer();
    var cursor = 0;
    var (start, end) = spans.first;
    for (var i = 1; i < spans.length; i++) {
      final (nextStart, nextEnd) = spans[i];
      if (nextStart <= end) {
        if (nextEnd > end) end = nextEnd;
      } else {
        out
          ..write(reason.substring(cursor, start))
          ..write('<redacted>');
        cursor = end;
        start = nextStart;
        end = nextEnd;
      }
    }
    out
      ..write(reason.substring(cursor, start))
      ..write('<redacted>')
      ..write(reason.substring(end));
    return out.toString();
  }

  void _release(WebSocketChannel channel) {
    if (identical(_channel, channel)) _channel = null;
    unawaited(_subscription?.cancel());
    _subscription = null;
    unawaited(
      channel.sink.close(status.normalClosure).catchError((Object _) {}),
    );
  }

  bool _isCurrent(WebSocketChannel channel) => identical(_channel, channel);

  void _emit(WakeChannelEvent event) {
    if (!_events.isClosed) _events.add(event);
  }
}
