import 'package:collection/collection.dart' show ListEquality;
import 'package:meta/meta.dart';

/// "Records of [kind] changed on the server; pull them."
///
/// A wake is a hint, never data: the listener answers it with a normal pull,
/// so paging, tombstones and conflicts keep going through the one code path
/// that knows about them.
///
/// What else the server said about the change travels with it, for an app
/// that looks ([WakeEvent], `SocketWakeListener(onWake:)`): the record
/// ([id]) and the device that wrote it ([device]) — how an app knows the
/// wake of its own write.
@immutable
final class WakeMessage {
  const WakeMessage(this.kind, {this.id, this.device});

  /// The kind to pull, as the engine's tables name it (`todos`).
  final String kind;

  /// The record that changed, when the server said.
  final String? id;

  /// The device that wrote the change, when the server said — the example
  /// backend names the `X-Device-Id` of the request that stored it.
  final String? device;

  @override
  bool operator ==(Object other) =>
      other is WakeMessage &&
      other.kind == kind &&
      other.id == id &&
      other.device == device;

  @override
  int get hashCode => Object.hash(kind, id, device);

  @override
  String toString() => [
    'WakeMessage($kind',
    if (id != null) ', id: $id',
    if (device != null) ', device: $device',
    ')',
  ].join();
}

/// What a run of one kind was woken by: the wakes of [kind] that arrived
/// since its last run, collected for the listener's debounce — what
/// `SocketWakeListener(onWake:)` is handed.
///
/// An app skips the wake of its own write by it: when every wake names
/// this device as the writer ([onlyFrom]), nothing changed elsewhere.
@immutable
final class WakeEvent {
  const WakeEvent(this.kind, [this.messages = const []]);

  static const _messagesEquality = ListEquality<WakeMessage>();

  /// The kind to pull.
  final String kind;

  /// The wakes, in the order they arrived — several for a burst, none for a
  /// wake from elsewhere (`SocketWakeListener.wake`).
  final List<WakeMessage> messages;

  /// The record that changed, when every wake names the same one.
  String? get id => _same((message) => message.id);

  /// The device that wrote the change, when every wake names the same one.
  String? get device => _same((message) => message.device);

  /// Whether every wake names [device] as the writer — the wake of this
  /// device's own write, and nothing else. False without wakes: a wake that
  /// says nothing may be anybody's.
  bool onlyFrom(String device) =>
      messages.isNotEmpty &&
      messages.every((message) => message.device == device);

  String? _same(String? Function(WakeMessage message) field) {
    if (messages.isEmpty) return null;
    final first = field(messages.first);
    return messages.every((message) => field(message) == first) ? first : null;
  }

  @override
  bool operator ==(Object other) =>
      other is WakeEvent &&
      other.kind == kind &&
      _messagesEquality.equals(other.messages, messages);

  @override
  int get hashCode => Object.hash(kind, Object.hashAll(messages));

  @override
  String toString() => 'WakeEvent($kind, ${messages.length} wake(s))';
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

  /// The kind it names, and the record and the device when it says.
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

  /// What went wrong.
  final Object error;

  /// Where [error] was thrown.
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
  /// listener subscribes when it starts and cancels when it is stopped or
  /// disposed.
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
