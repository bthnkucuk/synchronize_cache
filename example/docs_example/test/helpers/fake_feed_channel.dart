import 'dart:async';

import 'package:web_socket_channel/web_socket_channel.dart';

/// A WebSocket the test drives by hand, standing in for the backend's `/ws`.
final class FakeFeedChannel implements WebSocketChannel {
  final _incoming = StreamController<dynamic>();

  /// What the app sent.
  final sent = <dynamic>[];

  /// Whether the app hung up.
  bool closed = false;

  /// Delivers a frame. A closed socket swallows it, as a real one does once
  /// the app has hung up.
  void emit(Object frame) {
    if (!_incoming.isClosed) _incoming.add(frame);
  }

  /// Drops the connection from the server's side.
  void drop() => _incoming.close();

  /// Closes the connection from the server's side with [code]: `4401`, the
  /// backend's "Sign in first" — a token it does not know.
  void refuse({int code = 4401, String reason = 'Sign in first'}) {
    _closeCode = code;
    _closeReason = reason;
    unawaited(_incoming.close());
  }

  int? _closeCode;
  String? _closeReason;

  @override
  Stream<dynamic> get stream => _incoming.stream;

  @override
  WebSocketSink get sink => _FakeSink(this);

  @override
  Future<void> get ready => Future.value();

  @override
  int? get closeCode => _closeCode;

  @override
  String? get closeReason => _closeReason;

  @override
  String? get protocol => null;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

final class _FakeSink implements WebSocketSink {
  new(this._channel);

  final FakeFeedChannel _channel;

  @override
  void add(dynamic data) => _channel.sent.add(data);

  @override
  Future<void> close([int? closeCode, String? closeReason]) async {
    _channel.closed = true;
    if (!_channel._incoming.isClosed) await _channel._incoming.close();
  }

  @override
  Future<void> addStream(Stream<dynamic> stream) async {}

  @override
  void addError(Object error, [StackTrace? stackTrace]) {}

  @override
  Future<void> get done => Future.value();
}
