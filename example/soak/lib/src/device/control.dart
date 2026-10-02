import 'dart:async';
import 'dart:convert';
import 'dart:io';

/// The device's line to the CLI that started it: a WebSocket to the CLI's
/// control server, JSON both ways. The device says hello, sends samples and
/// results; the CLI sends commands (`pause`, `drain`, `settle`, `rows`,
/// `resume`, `stop`).
final class ControlLink {
  new _(this._socket) {
    _socket.listen(
      (message) {
        if (message is! String) return;
        final decoded = jsonDecode(message);
        if (decoded is Map<String, Object?>) _commands.add(decoded);
      },
      onDone: () {
        _closed = true;
        _commands.add(const {'type': 'stop', 'reason': 'control closed'});
        unawaited(_commands.close());
      },
      onError: (Object _) {},
      cancelOnError: false,
    );
  }

  final WebSocket _socket;
  final _commands = StreamController<Map<String, Object?>>.broadcast();
  var _closed = false;

  /// What the CLI asks; a lost connection is a `stop`.
  Stream<Map<String, Object?>> get commands => _commands.stream;

  static Future<ControlLink> connect(Uri url) async =>
      ControlLink._(await WebSocket.connect(url.toString()));

  void send(Map<String, Object?> message) {
    if (_closed) return;
    _socket.add(jsonEncode(message));
  }

  Future<void> close() async {
    _closed = true;
    await _socket.close();
  }
}
