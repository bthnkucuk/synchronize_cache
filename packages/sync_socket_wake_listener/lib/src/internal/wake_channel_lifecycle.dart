import 'dart:async';

import 'package:meta/meta.dart';
import 'package:sync_socket_wake_listener/src/wake_channel.dart';

/// Shared connection-generation, open-guard, and event-stream lifecycle
/// composed privately inside concrete [WakeChannel] implementations so none of
/// these mechanics leak onto their public API.
@internal
final class WakeChannelLifecycle<T extends Object> {
  final _events = StreamController<WakeChannelEvent>.broadcast();

  /// The live connection, `null` while disconnected or still opening.
  T? current;

  /// Bumped by [disconnect]: a setup that was waiting for a provider when it
  /// happened finds a different number and gives up instead of opening a
  /// connection nobody tracks.
  int _generation = 0;

  /// The generation a setup is under way for. Cleared before that setup
  /// reports anything, so a connect() in answer to its report is not taken
  /// for a second one.
  int? _opening;

  /// Broadcast stream forwarded by `WakeChannel.events`.
  Stream<WakeChannelEvent> get events => _events.stream;

  /// Guards concurrent opens and runs [open] for the current generation.
  Future<void> connect(Future<void> Function(int generation) open) async {
    if (current != null || _opening == _generation) return;
    final generation = _opening = _generation;
    try {
      await open(generation);
    } finally {
      clearOpening(generation);
    }
  }

  /// Advances the generation and closes [current] via [close] if present.
  Future<void> disconnect(void Function(T connection) close) {
    _generation++;
    _opening = null;
    final connection = current;
    if (connection != null) {
      current = null;
      close(connection);
    }
    return Future<void>.value();
  }

  /// Disconnects and permanently closes the event stream.
  Future<void> dispose(void Function(T connection) close) async {
    await disconnect(close);
    await _events.close();
  }

  /// Whether [disconnect] ran since [generation] started.
  bool isStale(int generation) => generation != _generation;

  /// Whether [connection] is still the active connection.
  bool isCurrent(T connection) => identical(current, connection);

  /// Clears the in-flight open marker for [generation].
  void clearOpening(int generation) {
    if (_opening == generation) _opening = null;
  }

  /// Emits [event] unless the stream is already closed.
  void emit(WakeChannelEvent event) {
    if (!_events.isClosed) _events.add(event);
  }

  /// Reports an open-time failure for [generation] unless it is stale.
  void failOpen(
    int generation,
    Object error,
    StackTrace stackTrace, {
    required String context,
    String? reason,
  }) {
    if (isStale(generation)) return;
    clearOpening(generation);
    emit(WakeChannelError(error, stackTrace, context));
    emit(WakeChannelDisconnected(reason ?? '$error'));
  }
}
