import 'dart:async';

import 'package:web_socket_channel/web_socket_channel.dart';

/// A channel the test drives by hand, standing in for the backend's `/ws`.
class FakeFeedChannel implements WebSocketChannel {
  FakeFeedChannel();

  final _incoming = StreamController<dynamic>();
  final sent = <dynamic>[];
  bool closed = false;

  /// Delivers a frame. A closed socket silently swallows it, exactly as a
  /// real one would once the app has hung up.
  void emit(Object frame) {
    if (!_incoming.isClosed) _incoming.add(frame);
  }

  void drop() => _incoming.close();

  @override
  Stream<dynamic> get stream => _incoming.stream;

  @override
  WebSocketSink get sink => _FakeSink(this);

  @override
  Future<void> get ready => Future.value();

  @override
  noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);

  @override
  int? get closeCode => null;

  @override
  String? get closeReason => null;

  @override
  String? get protocol => null;
}

class _FakeSink implements WebSocketSink {
  _FakeSink(this._channel);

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
