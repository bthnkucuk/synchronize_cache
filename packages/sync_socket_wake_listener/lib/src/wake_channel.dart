import 'package:meta/meta.dart';

/// "Records of [kind] changed on the server; pull them."
///
/// A wake is a hint, never data: the listener answers it with a normal pull,
/// so paging, tombstones and conflicts keep going through the one code path
/// that knows about them.
@immutable
final class WakeMessage {
  const WakeMessage(this.kind);

  /// The kind to pull, as the engine's tables name it (`todos`).
  final String kind;

  @override
  bool operator ==(Object other) => other is WakeMessage && other.kind == kind;

  @override
  int get hashCode => kind.hashCode;

  @override
  String toString() => 'WakeMessage($kind)';
}

/// Turns one message from the server into a wake: `null` for a message that
/// is not one — a greeting, a count, another feature's frame.
///
/// It may throw; the channel reports the error and keeps listening.
typedef WakeMessageParser = WakeMessage? Function(Object? message);

/// What a [WakeChannel] reports, in the order it happened.
@immutable
sealed class WakeChannelEvent {
  const WakeChannelEvent();
}

/// The server accepted the connection; wakes can arrive from now on.
final class WakeChannelConnected extends WakeChannelEvent {
  const WakeChannelConnected();
}

/// The server sent a wake.
final class WakeReceived extends WakeChannelEvent {
  const WakeReceived(this.message);

  final WakeMessage message;
}

/// The connection is gone, or never came up.
final class WakeChannelDisconnected extends WakeChannelEvent {
  const WakeChannelDisconnected(
    this.reason, {
    this.retrying = false,
    this.refused = false,
  });

  /// Why, in the channel's words: `io server disconnect`, `transport close`,
  /// the close code of a WebSocket.
  final String reason;

  /// Whether the channel is already trying again by itself — socket.io after
  /// a transport drop, with its own backoff. When `false` nothing happens
  /// until the listener connects again, which it does with its backoff.
  final bool retrying;

  /// Whether the server refused the credentials. The listener asks its
  /// `onRefused` to renew them and connects again, or retries with backoff
  /// without one — the auth provider is asked again on every attempt, so a
  /// refreshed token gets through — and says so in its status.
  final bool refused;
}

/// Something went wrong that the channel survived: a message it could not
/// read, an auth provider that threw.
final class WakeChannelError extends WakeChannelEvent {
  const WakeChannelError(this.error, this.stackTrace, this.context);

  final Object error;
  final StackTrace stackTrace;

  /// What the channel was doing, for the log.
  final String context;
}

/// The server refused the credentials of a wake channel.
///
/// Reported to the listener's `onError` for every refusal, besides the
/// `unauthorized` status; the listener renews through its `onRefused`, or
/// keeps retrying with backoff without one.
final class WakeRefusedException implements Exception {
  const WakeRefusedException(this.reason);

  /// What the server answered.
  final String reason;

  @override
  String toString() => 'WakeRefusedException: $reason';
}

/// One connection to a server that tells the app when to pull.
///
/// The transport half of `SocketWakeListener`: a channel opens and closes the
/// connection and turns what arrives into [WakeChannelEvent]s. Everything
/// else — when to connect, collecting wakes, backing off, the app lifecycle,
/// the catch-up sync — belongs to the listener, so a channel for another
/// transport (server-sent events, a push service) is a small class.
///
/// Two ship with this package: `SocketIoWakeChannel` for a socket.io server
/// and `WebSocketWakeChannel` for a plain WebSocket feed.
abstract interface class WakeChannel {
  /// Everything the channel has to report, as a broadcast stream: the
  /// listener subscribes when it starts and cancels when it is disposed.
  Stream<WakeChannelEvent> get events;

  /// Opens the connection. Does nothing while it is open or opening.
  ///
  /// Does not throw: a connection that fails is a [WakeChannelDisconnected],
  /// with a [WakeChannelError] before it when there is an exception to show.
  Future<void> connect();

  /// Closes the connection and stops any retry of the channel's own; a
  /// connection still being set up is abandoned. Nothing is reported for a
  /// disconnect asked for here.
  Future<void> disconnect();
}
