import 'dart:async';

import 'package:sync_socket_wake_listener/src/wake_channel.dart';

/// A [WakeChannel] the test drives by hand, keeping the contract: connect is
/// a no-op while open, and a channel that is not retrying is closed.
final class FakeWakeChannel implements WakeChannel {
  final _events = StreamController<WakeChannelEvent>.broadcast();

  /// How often the listener asked for a connection that was not open.
  int connects = 0;

  /// How often the listener asked to disconnect.
  int disconnects = 0;

  /// Whether the listener asked for a connection and nothing ended it.
  bool open = false;

  @override
  Stream<WakeChannelEvent> get events => _events.stream;

  @override
  Future<void> connect() async {
    if (open) return;
    open = true;
    connects++;
  }

  @override
  Future<void> disconnect() async {
    disconnects++;
    open = false;
  }

  /// The server accepted the connection.
  void accept() => _events.add(const WakeChannelConnected());

  /// The server woke [kind] — about the record [id], written by [device],
  /// when it says.
  void wake(String kind, {String? id, String? device}) =>
      _events.add(WakeReceived(WakeMessage(kind, id: id, device: device)));

  /// The connection ended. Unless [retrying], the channel is closed now and
  /// only the listener can open it again.
  void drop(String reason, {bool retrying = false, bool refused = false}) {
    if (!retrying) open = false;
    _events.add(
      WakeChannelDisconnected(reason, retrying: retrying, refused: refused),
    );
  }

  /// Something went wrong that the channel survived.
  void fail(Object error) =>
      _events.add(WakeChannelError(error, StackTrace.current, 'fake'));

  Future<void> close() => _events.close();
}
