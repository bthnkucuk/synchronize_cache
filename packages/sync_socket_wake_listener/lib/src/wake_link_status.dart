import 'package:meta/meta.dart';

/// Where a wake listener's connection stands.
enum WakeLinkState {
  /// Not wanted: not started, signed out, or the app is in the background.
  off,

  /// Opening the connection.
  connecting,

  /// Connected: a change on the server reaches this device in about a
  /// second.
  connected,

  /// The connection dropped; a retry is under way or scheduled.
  reconnecting,

  /// The server refused the credentials. With the listener's `onRefused`
  /// they are renewed and the connection is tried again at once; without
  /// it, retried with backoff, asking the auth provider again every time
  /// (`SocketWakeListener.retryNow` tries at once).
  unauthorized,
}

/// A wake listener's connection, for a status line: the state, why it is
/// not connected, and when the listener tries again.
@immutable
final class WakeLinkStatus {
  const WakeLinkStatus(this.state, {this.reason, this.retryIn});

  /// Not wanted; nothing to explain.
  static const off = WakeLinkStatus(WakeLinkState.off);

  /// Where the connection stands.
  final WakeLinkState state;

  /// Why the last connection ended or was refused, in the channel's words.
  final String? reason;

  /// How long the listener waits before its next attempt. `null` when no
  /// attempt of its own is due — also while the channel retries by itself
  /// (socket.io after a transport drop).
  final Duration? retryIn;

  @override
  bool operator ==(Object other) =>
      other is WakeLinkStatus &&
      other.state == state &&
      other.reason == reason &&
      other.retryIn == retryIn;

  @override
  int get hashCode => Object.hash(state, reason, retryIn);

  @override
  String toString() => [
    'WakeLinkStatus(${state.name}',
    if (reason != null) ', reason: $reason',
    if (retryIn != null) ', retryIn: $retryIn',
    ')',
  ].join();
}
