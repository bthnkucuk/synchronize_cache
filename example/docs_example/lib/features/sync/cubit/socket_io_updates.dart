import 'dart:async';

import 'package:docs_example/core/logging/logging.dart';
import 'package:docs_example/database/database.dart';
import 'package:docs_example/features/sync/cubit/network_switch.dart';
import 'package:docs_example/features/sync/cubit/sync_log.dart';
import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:http/http.dart' as http;
import 'package:sync_socket_wake_listener/sync_socket_wake_listener.dart';

/// Follows the backend's live feed in socket.io's shape — `/socket_io/` —
/// for the kinds an engine of their own syncs, and pulls them when it says
/// so: one connection per session, beside `/ws`'s (`LiveUpdates`).
///
/// The connection is the wake listener's default one, a
/// [SocketIoWakeChannel]: a socket.io client on the websocket transport,
/// its CONNECT signed in with the user's token in the auth payload
/// (`{"token": …}`), `sync:wake` events that say the kind, the record and
/// the device that wrote it. A [SocketWakeListener] decides what they cause,
/// as it does for `/ws`: a burst of wakes is one pull, every (re)connect
/// catches up ([onCatchUp]), a dropped transport is socket.io's to retry, a
/// refused sign-in is renewed ([renewToken]) and connected again at once,
/// and the socket is closed while the app is off screen.
///
/// The server says every kind on both feeds; this one pulls its [kinds] —
/// `/ws` pulls the others, and leaves these alone: the session's engine
/// does not sync them. A wake of this device's own write pulls nothing
/// (`WakeEvent.onlyFrom`).
///
/// The device's airplane switch cuts it as it cuts `/ws`: while it is off a
/// handshake gets no address and no token — the listener tries again with
/// its backoff, in vain until it is on — and switching it off drops the
/// connection that is open ([dropConnection]).
final class SocketIoUpdates {
  /// [onChanged] pulls the kinds a wake named; [onCatchUp] pulls every one
  /// of [kinds] after a (re)connect. [token] signs the handshake in: the
  /// user's token, or `null` while there is none.
  new({
    required Uri backendUrl,
    required this.kinds,
    required this._onChanged,
    required this._onCatchUp,
    required this._log,
    required this._network,
    this.device,
    this._token,
    this.renewToken,
    this.debounce = const Duration(milliseconds: 300),
    this.reconnectionDelay = const Duration(seconds: 1),
  }) {
    _channel = SocketIoWakeChannel(
      // The backend's origin: a path in the address would be taken for a
      // socket.io namespace.
      urlProvider: () async {
        _requireNetwork();
        return backendUrl.origin;
      },
      pathProvider: () async => path,
      // Asked on every handshake, socket.io's own reconnects included: a
      // token renewed meanwhile is the one the next one carries — and while
      // the airplane switch is off, none is.
      authProvider: () async {
        _requireNetwork();
        final token = _handedOut = await _token?.call();
        return {if (token != null && token.isNotEmpty) 'token': token};
      },
      reconnectionDelay: reconnectionDelay,
      reconnectionDelayMax: _backoffMax,
    );
    _listener = SocketWakeListener<AppDatabase>.channel(
      channel: _channel,
      onWake: _pull,
      catchUp: _catchUp,
      debounce: debounce,
      reconnectionDelay: reconnectionDelay,
      reconnectionDelayMax: _backoffMax,
      logger: (message) => log(LogTopic.sync, message, level: LogLevel.debug),
      onError: (error, _, [_]) {
        // Switched off: the next line says so — "lost (no server address:
        // … switched off in the Sync lab)" — once a try, not twice.
        if (error is http.ClientException && !_network.online) return;
        _log.add(
          error is WakeRefusedException
              ? 'Live updates (socket.io): the server refused the sign-in '
                    '($error)'
              : 'Live updates (socket.io): $error',
          level: SyncLogLevel.warning,
        );
      },
      // Refused — an expired sign-in: the listener asks for a new token
      // through this, and connects again as soon as it returns.
      onRefused: (_) => _renewAfterRefusal(),
    );
  }

  /// Where the backend serves the feed: socket.io's `path` option. Not
  /// socket.io's usual `/socket.io` — the backend's router cannot have it.
  static const path = '/socket_io';

  /// The kinds this feed pulls — the readings, in the app.
  final Set<String> kinds;

  /// This device (`X-Device-Id`): a wake that names it as the writer of
  /// every change is this device's own write coming back.
  final String? device;

  /// Signs the user in again after the feed was refused, given the token
  /// the refused handshake carried — `credentials.renewAfterRejecting` — and
  /// says whether there is a new one to try. `null`: nothing renews; the
  /// listener tries again with the same token — at once the first time,
  /// then after its backoff.
  final Future<bool> Function(String? rejected)? renewToken;

  /// How long several wakes are collected before one pull runs.
  final Duration debounce;

  /// The listener's first retry; it doubles up to 30 s.
  final Duration reconnectionDelay;

  static const _backoffMax = Duration(seconds: 30);

  final Future<void> Function(Set<String> kinds) _onChanged;
  final Future<void> Function(Set<String> kinds) _onCatchUp;
  final SyncLog _log;
  final NetworkSwitch _network;
  final Future<String?> Function()? _token;

  late final SocketIoWakeChannel _channel;
  late final SocketWakeListener<AppDatabase> _listener;

  bool _enabled = false;
  bool _closed = false;

  /// The token the last handshake carried.
  String? _handedOut;

  /// How the connection stands.
  ValueListenable<WakeLinkStatus> get link => _listener.status;

  /// Whether the feed is followed.
  bool get enabled => _enabled;

  /// Follows the feed, or stops.
  Future<void> setEnabled({required bool enabled}) async {
    if (_enabled == enabled || _closed) return;
    _enabled = enabled;
    if (enabled) {
      _listener.status.addListener(_linkChanged);
      await _listener.start();
    } else {
      await _stop();
      _log.add('Live updates (socket.io) switched off');
    }
  }

  /// Drops the connection, as losing the network does: the listener lets go
  /// of it and connects again at once — which, while the airplane switch is
  /// off, finds no address — and then tries with its backoff.
  void dropConnection() {
    if (!_enabled || _closed) return;
    unawaited(() async {
      await _listener.stop();
      if (_enabled && !_closed) await _listener.start();
    }());
  }

  /// While the airplane switch is off, no handshake starts.
  void _requireNetwork() {
    if (!_network.online) {
      throw http.ClientException(
        'No connection (switched off in the Sync lab)',
      );
    }
  }

  /// Pulls the kind of [event] — when it is one of this feed's, and not
  /// only this device's own write coming back.
  Future<void> _pull(WakeEvent event) async {
    final kind = event.kind;
    // Another kind: `/ws` wakes it, for the session's engine.
    if (!kinds.contains(kind)) return;
    final self = device;
    if (self != null && event.onlyFrom(self)) {
      _log.add(
        "Woken by this device's own change of $kind over socket.io: nothing "
        'to pull',
        verbose: true,
      );
      return;
    }
    _log.add(
      'Woken by the server over socket.io: $kind changed',
      verbose: true,
    );
    try {
      await _onChanged({kind});
    } on Object catch (error) {
      _log.add(
        'Pull after a socket.io wake failed: $error',
        level: SyncLogLevel.warning,
      );
    }
  }

  /// After a (re)connect: one pull of every kind of this feed's, for what
  /// was said while it was not listening.
  Future<void> _catchUp() async {
    try {
      await _onCatchUp({...kinds});
    } on Object catch (error) {
      _log.add(
        'Catching up after socket.io connected failed: $error',
        level: SyncLogLevel.warning,
      );
    }
  }

  Future<void> _renewAfterRefusal() async {
    final renew = renewToken;
    if (renew == null || !_enabled || _closed) return;
    _log.add(
      'Live updates (socket.io): the sign-in expired — signing in again',
      level: SyncLogLevel.warning,
    );
    try {
      if (!await renew(_handedOut)) {
        _log.add(
          'Live updates (socket.io): could not sign in again — the listener '
          'tries later',
          level: SyncLogLevel.warning,
        );
      }
    } on Object catch (error) {
      _log.add(
        'Live updates (socket.io): signing in again failed: $error',
        level: SyncLogLevel.warning,
      );
    }
  }

  WakeLinkState? _lastState;

  void _linkChanged() {
    final status = _listener.status.value;
    final state = status.state;
    if (state == WakeLinkState.connected && _lastState != state) {
      _log.add('Live updates (socket.io) connected');
    }
    final retryIn = status.retryIn;
    if (retryIn != null && state != WakeLinkState.unauthorized) {
      _log.add(
        'Live updates (socket.io) lost (${status.reason}); retrying in '
        '${retryIn.inSeconds}s',
        level: SyncLogLevel.warning,
      );
    }
    _lastState = state;
  }

  Future<void> _stop() async {
    _listener.status.removeListener(_linkChanged);
    _lastState = null;
    await _listener.stop();
  }

  /// Stops following the feed, for good.
  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    _enabled = false;
    await _stop();
    await _listener.dispose();
    // Released once the listener let go of it.
    unawaited(_channel.dispose());
  }
}
