import 'dart:async';
import 'dart:ui' show AppLifecycleState;

import 'package:flutter/foundation.dart' show ValueListenable, ValueNotifier;
import 'package:flutter/widgets.dart'
    show WidgetsBinding, WidgetsBindingObserver;
import 'package:offline_first_sync_drift/offline_first_sync_drift.dart'
    show SyncDatabaseMixin, SyncEngine, SyncTrigger;
import 'package:sync_socket_wake_listener/src/callbacks.dart';
import 'package:sync_socket_wake_listener/src/internal/backoff.dart';
import 'package:sync_socket_wake_listener/src/internal/foreground.dart';
import 'package:sync_socket_wake_listener/src/internal/wake_coalescer.dart';
import 'package:sync_socket_wake_listener/src/socket_io_wake_channel.dart';
import 'package:sync_socket_wake_listener/src/wake_channel.dart';
import 'package:sync_socket_wake_listener/src/wake_link_status.dart';

/// Pulls when the server says a kind changed.
///
/// The policy half of this package; the wire is a [WakeChannel]:
///
/// - **When to connect.** While started, signed in ([authStateChanges]) and
///   on screen. `inactive` counts as on screen — a Control Center glance or
///   the app switcher must not cost a handshake and a sync; `hidden`,
///   `paused` and `detached` close the connection, and showing the app opens
///   it again. A sign-in event opens a fresh connection even while one is
///   up, so the handshake carries a new user's credentials or a refreshed
///   token.
/// - **Catching up.** Every connect and reconnect runs `catchUp` (default
///   `engine.sync(trigger: SyncTrigger.wake)`): what was sent while the app was
///   not connected is not sent again, by socket.io or by a plain WebSocket
///   feed.
/// - **Wakes.** Collected for [debounce] after the first one, then one
///   `onWake` per kind with what woke it: the record and the device of each
///   wake, when the server says (default: push and pull that kind, as a
///   `SyncTrigger.wake` run — nothing for a kind the engine does not sync,
///   `SyncEngine.pullableKinds`). A kind never runs twice at once; wakes that
///   arrive during its run cause one more run after it — the engine joins a
///   caller to a run of that kind that is already going, and that run may
///   have pulled before the change.
/// - **Reconnecting.** A dropped transport that the channel retries by
///   itself (socket.io) is left to it. A kick by the server, refused
///   credentials, an auth provider that throws and a closed WebSocket are
///   retried by the listener: from `reconnectionDelay`, doubling up to
///   `reconnectionDelayMax`, with jitter, and back to the start once a
///   connection has held for `reconnectionDelayMax`. In the background
///   nothing is retried.
/// - **Refused credentials.** A refusal — a `4401`, a `4403`, a refused
///   handshake — is an expired or revoked sign-in, not a network blip: asking
///   again with the same token gets the same answer. Give `onRefused` and the
///   listener calls it — renew the credentials there — and connects again as
///   soon as it returns, asking the auth provider for what it hands out
///   then. A refusal that follows a renewal without a connection that held
///   in between waits for the backoff before it renews again, so a server
///   that keeps refusing is not asked every few milliseconds (nor the
///   sign-in). Without `onRefused` a refusal is retried with backoff, which
///   helps when something else renews the token the auth provider reads;
///   [retryNow] connects at once when the app knows it did.
/// - **Telling the app.** [status] — state, reason, next retry — the
///   `logger`, and `onError`, where a refusal arrives as a
///   [WakeRefusedException].
///
/// The listener stops by itself when it finds its engine disposed. Call [stop]
/// to pause and restart with [start], and [dispose] once permanently done.
///
/// The default constructor speaks socket.io, through [SocketIoWakeChannel]:
/// `sync:wake` events carrying `{"kind": "<kind>"}`, typically emitted to a
/// room per user such as `uid:{user_id}`. [SocketWakeListener.channel] takes
/// any channel, such as a `WebSocketWakeChannel` for a plain WebSocket feed.
final class SocketWakeListener<DB extends SyncDatabaseMixin>
    with WidgetsBindingObserver {
  /// A listener on a socket.io server.
  ///
  /// [urlProvider] and [pathProvider] are asked before every connection,
  /// [authProvider] on every handshake (socket.io's own reconnects included)
  /// — include whatever your server's connection middleware reads. The
  /// socket is open while [authStateChanges] last said `true`; give a stream
  /// that emits the current state to a new listener, or the listener waits
  /// for the next change. [onWake] defaults to a sync of that kind on
  /// [engine]; `engine.sync()` is the catch-up after every connect.
  ///
  /// [reconnectionDelay] and [reconnectionDelayMax] bound socket.io's backoff
  /// and the listener's own. [onRefused]: see [SocketWakeListener.channel].
  SocketWakeListener({
    required SocketUrlProvider urlProvider,
    required SocketPathProvider pathProvider,
    required SocketAuthProvider authProvider,
    required Stream<bool> authStateChanges,
    required SyncEngine<DB> engine,
    Future<void> Function(WakeEvent event)? onWake,
    Future<void> Function(String reason)? onRefused,
    Duration reconnectionDelay = const Duration(seconds: 2),
    Duration reconnectionDelayMax = const Duration(seconds: 20),
    List<String> transports = const ['websocket'],
    Duration debounce = const Duration(milliseconds: 300),
    SocketLog? logger,
    WakeErrorHandler? onError,
  }) : this.channel(
         channel: SocketIoWakeChannel(
           urlProvider: urlProvider,
           pathProvider: pathProvider,
           authProvider: authProvider,
           transports: transports,
           reconnectionDelay: reconnectionDelay,
           reconnectionDelayMax: reconnectionDelayMax,
         ),
         engine: engine,
         authStateChanges: authStateChanges,
         onWake: onWake,
         onRefused: onRefused,
         debounce: debounce,
         reconnectionDelay: reconnectionDelay,
         reconnectionDelayMax: reconnectionDelayMax,
         logger: logger,
         onError: onError,
       );

  /// A listener on any [channel].
  ///
  /// Without [authStateChanges] the listener counts as signed in: right for
  /// an app that builds one listener per signed-in user. [onWake] runs for a
  /// woken kind — handed a [WakeEvent] with the wakes of the burst, including
  /// the record and the device that wrote it when the server says
  /// ([WakeMessage.id], [WakeMessage.device]), so that an app can skip the
  /// wake of its own write by the device ([WakeEvent.onlyFrom]) — and
  /// [catchUp] runs after every connect; both default to syncs on [engine], so
  /// without an engine both must be given. A wake that arrives before the
  /// catch-up starts counts as part of it, so a [catchUp] of your own should
  /// pull every kind. [randomizationFactor] spreads the listener's retry
  /// delays, 0 to 1.
  ///
  /// [onRefused] is called with the server's words when it refuses the
  /// credentials: renew them there (the app's session, a token refresh). The
  /// listener connects again as soon as it returns — also when it throws,
  /// which is reported to [onError] — and asks the auth provider anew. Keep
  /// it quick and let it fail rather than hang: nothing connects while it
  /// runs.
  SocketWakeListener.channel({
    required this.channel,
    this.engine,
    this.authStateChanges,
    this._onWake,
    this._catchUp,
    this._onRefused,
    this.debounce = const Duration(milliseconds: 300),
    Duration reconnectionDelay = const Duration(seconds: 2),
    Duration reconnectionDelayMax = const Duration(seconds: 20),
    double randomizationFactor = 0.5,
    SocketLog? logger,
    this._onError,
  }) : _log = logger,
       _stableAfter = reconnectionDelayMax,
       _backoff = Backoff(
         min: reconnectionDelay,
         max: reconnectionDelayMax,
         randomizationFactor: randomizationFactor,
       ) {
    if (engine == null && (_onWake == null || _catchUp == null)) {
      throw ArgumentError(
        'Without an engine both onWake and catchUp are needed: they are what '
        'a wake and a reconnect run.',
      );
    }
    _wakes = WakeCoalescer(
      window: debounce,
      runKind: _runKind,
      runAll: _runAll,
      onError: (error, stackTrace) =>
          _onError?.call(error, stackTrace, 'SocketWakeListener'),
    );
  }

  /// The connection this listener drives.
  final WakeChannel channel;

  /// The sync engine a wake and a reconnect sync, unless `onWake` and
  /// `catchUp` say otherwise.
  final SyncEngine<DB>? engine;

  /// Emits `true` when a user signs in and `false` when they sign out; the
  /// connection is open only in between. `null`: always signed in.
  final Stream<bool>? authStateChanges;

  /// How long wakes are collected before a run starts.
  final Duration debounce;

  final Future<void> Function(WakeEvent event)? _onWake;
  final Future<void> Function()? _catchUp;
  final Future<void> Function(String reason)? _onRefused;
  final SocketLog? _log;
  final WakeErrorHandler? _onError;
  final Backoff _backoff;
  final Duration _stableAfter;
  late final WakeCoalescer _wakes;

  final _status = ValueNotifier<WakeLinkStatus>(WakeLinkStatus.off);

  bool _started = false;
  bool _disposed = false;
  bool _signedIn = false;
  bool _visible = true;

  /// Whether the channel was asked to connect and has not given up since.
  bool _open = false;

  /// Whether `onRefused` is running: nothing else connects meanwhile, and
  /// the listener connects when it returns.
  bool _renewing = false;

  /// Whether the server refused the credentials since the last connection
  /// that held for `reconnectionDelayMax`: the next refusal renews only
  /// after the backoff. Not reset by a connection that is merely accepted:
  /// a feed that finishes the handshake and then closes with 4401 (the
  /// example backend's) would be renewed in a tight loop.
  bool _refusedSinceConnected = false;

  /// Moves on whenever the listener lets go of its connection, so that a
  /// renewal that returns afterwards connects nothing.
  int _epoch = 0;

  StreamSubscription<bool>? _authSubscription;
  StreamSubscription<WakeChannelEvent>? _channelSubscription;
  Timer? _retryTimer;
  Timer? _stableTimer;

  // ---------------------------------------------------------------------------
  // Public API
  // ---------------------------------------------------------------------------

  /// Where the connection stands, for a status line.
  ValueListenable<WakeLinkStatus> get status => _status;

  /// Start the listener. Calling it again while started does nothing. Throws
  /// a [StateError] after [dispose].
  Future<void> start() {
    if (_disposed) {
      throw StateError(
        'This SocketWakeListener was disposed; create a new one to keep '
        'listening.',
      );
    }
    if (_started) return Future<void>.value();
    _started = true;
    _signedIn = authStateChanges == null;
    _visible = isForeground(WidgetsBinding.instance.lifecycleState);
    WidgetsBinding.instance.addObserver(this);
    _channelSubscription = channel.events.listen(_onChannelEvent);
    _authSubscription = authStateChanges?.listen(
      _onAuthState,
      onError: (Object error, StackTrace stackTrace) => _onError?.call(
        error,
        stackTrace,
        'SocketWakeListener authStateChanges',
      ),
    );
    _reconcile();
    return Future<void>.value();
  }

  /// Handles [kind] as if the channel had woken it: for a wake that arrives
  /// some other way, such as a push message the app receives in the
  /// foreground. Ignored unless started and signed in.
  void wake(String kind) {
    if (!_started || !_signedIn) return;
    _wakes.wake(kind);
  }

  /// Connects now instead of waiting for the retry that is due — after the
  /// app renewed the credentials the server refused ([WakeLinkState
  /// .unauthorized]), say, or when the network is back. The auth provider
  /// is asked anew.
  ///
  /// Does nothing while connected or connecting, while `onRefused` runs, and
  /// while the connection is not wanted: not started, signed out, or the app
  /// in the background.
  void retryNow() {
    if (!_started || !_signedIn || !_visible) return;
    if (_open || _renewing) return;
    _retryTimer?.cancel();
    _retryTimer = null;
    _log?.call('SocketWakeListener: retrying now');
    _connect();
  }

  /// Stops the listener: closes the connection and drops pending timers and
  /// wakes. [start] makes it listen again.
  Future<void> stop() async {
    if (!_started) return;
    _started = false;
    WidgetsBinding.instance.removeObserver(this);
    // Everything is set going before the first await: a start() in the
    // meantime must find nothing of this listener's left to undo.
    final authCancelled = _authSubscription?.cancel();
    final eventsCancelled = _channelSubscription?.cancel();
    _authSubscription = null;
    _channelSubscription = null;
    final disconnected = _close();
    await authCancelled;
    await eventsCancelled;
    await disconnected;
  }

  /// Permanently stops the listener and releases [status]. Cannot be restarted
  /// with [start] afterwards; calling [dispose] more than once is a no-op.
  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    await stop();
    _status.dispose();
  }

  // ---------------------------------------------------------------------------
  // WidgetsBindingObserver
  // ---------------------------------------------------------------------------

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final visible = isForeground(state);
    if (visible == _visible) return;
    _visible = visible;
    if (!_started) return;
    _log?.call(
      'SocketWakeListener: app ${visible ? 'shown' : 'hidden'} ($state)',
    );
    _reconcile();
  }

  // ---------------------------------------------------------------------------
  // Internal
  // ---------------------------------------------------------------------------

  /// Brings the connection in line with what is wanted: open while signed
  /// in and on screen, closed otherwise. Only ever called when one of those
  /// changed, so a retry that is due waits for its timer.
  void _reconcile() {
    if (!_started) return;
    final linked = _open || _retryTimer != null || _renewing;
    if (_signedIn && _visible) {
      if (!linked) _connect();
    } else if (linked) {
      unawaited(_close());
    }
  }

  void _onAuthState(bool signedIn) {
    if (!_started) return;
    _signedIn = signedIn;
    _log?.call('SocketWakeListener: signed ${signedIn ? 'in' : 'out'}');
    unawaited(signedIn ? _reopen() : _close());
  }

  /// A fresh connection, so the handshake carries what the auth provider
  /// says now.
  Future<void> _reopen() async {
    if (_open || _retryTimer != null || _renewing) await _close();
    _reconcile();
  }

  void _connect() {
    if (_engineGone()) return;
    _open = true;
    final epoch = _epoch;
    final previous = _status.value;
    _status.value = switch (previous.state) {
      // Still the reason it went down; the retry is now under way.
      WakeLinkState.reconnecting || WakeLinkState.unauthorized =>
        WakeLinkStatus(previous.state, reason: previous.reason),
      _ => const WakeLinkStatus(WakeLinkState.connecting),
    };
    if (!_stillActive(epoch)) return;
    unawaited(
      Future<void>.sync(channel.connect)
          .catchError((Object error, StackTrace stackTrace) {
            if (!_stillActive(epoch)) return;
            _onError?.call(error, stackTrace, 'SocketWakeListener connect');
            if (!_stillActive(epoch)) return;
            _onChannelEvent(WakeChannelDisconnected('$error'));
          }),
    );
  }

  /// Everything of closing that happens at once.
  ///
  /// Disconnects [channel] before notifying [status] so a listener reacting to
  /// [WakeLinkState.off] (e.g. calling [start] after [stop]) sees the channel
  /// already closed and cannot have its new connection torn down by a trailing
  /// disconnect.
  Future<void> _close() {
    _open = false;
    _epoch++;
    _renewing = false;
    _refusedSinceConnected = false;
    _retryTimer?.cancel();
    _retryTimer = null;
    _stableTimer?.cancel();
    _stableTimer = null;
    _backoff.reset();
    _wakes.cancelPending();
    final disconnected = Future<void>.sync(channel.disconnect).catchError(
      (Object error, StackTrace stackTrace) =>
          _onError?.call(error, stackTrace, 'SocketWakeListener disconnect'),
    );
    _status.value = WakeLinkStatus.off;
    return disconnected;
  }

  void _onChannelEvent(WakeChannelEvent event) {
    // A late event of a connection this listener has closed.
    if (!_started || !_open) return;
    final epoch = _epoch;
    switch (event) {
      case WakeChannelConnected():
        _log?.call('SocketWakeListener: connected');
        _status.value = const WakeLinkStatus(WakeLinkState.connected);
        if (!_stillActive(epoch)) return;
        _stableTimer?.cancel();
        _stableTimer = null;
        // Only a connection that holds earns the short delays back: a
        // server that kicks every client right after the handshake must not
        // be asked again every [reconnectionDelay].
        if (_backoff.attempts > 0 || _refusedSinceConnected) {
          _stableTimer = Timer(_stableAfter, () {
            _stableTimer = null;
            _backoff.reset();
            _refusedSinceConnected = false;
          });
        }
        // Catch up on what was sent while the app was not connected;
        // collected like a wake, so a flapping connection catches up once.
        _wakes.wakeAll();
      case WakeReceived(:final message):
        _log?.call(
          'SocketWakeListener: wake kind=${message.kind}'
          '${message.device == null ? '' : ' device=${message.device}'}',
        );
        _wakes.wake(message.kind, message);
      case WakeChannelDisconnected(:final reason, :final retrying):
        _stableTimer?.cancel();
        _stableTimer = null;
        final state = event.refused
            ? WakeLinkState.unauthorized
            : WakeLinkState.reconnecting;
        if (event.refused) {
          _onError?.call(
            WakeRefusedException(reason),
            StackTrace.current,
            'SocketWakeListener: the server refused the connection',
          );
          if (!_stillActive(epoch)) return;
        }
        if (retrying) {
          _log?.call(
            'SocketWakeListener: disconnected ($reason); reconnecting',
          );
          _status.value = WakeLinkStatus(state, reason: reason);
          return;
        }
        final onRefused = _onRefused;
        if (event.refused && onRefused != null) {
          _open = false;
          _renewAfterRefusal(onRefused, reason);
          return;
        }
        final delay = _backoff.next();
        _log?.call(
          'SocketWakeListener: disconnected ($reason); retrying in '
          '${delay.inMilliseconds} ms',
        );
        _open = false;
        _scheduleRetry(delay, state, reason, () {
          if (_started && _signedIn && _visible) _connect();
        });
      case WakeChannelError(:final error, :final stackTrace, :final context):
        _onError?.call(error, stackTrace, 'SocketWakeListener: $context');
    }
  }

  /// The server refused the credentials and the app renews them: calls
  /// [onRefused], then connects — at once for the first refusal since a
  /// connection, after the backoff for one that follows a renewal that did
  /// not help.
  void _renewAfterRefusal(
    Future<void> Function(String reason) onRefused,
    String reason,
  ) {
    final delay = _refusedSinceConnected ? _backoff.next() : null;
    _refusedSinceConnected = true;
    final epoch = _epoch;

    Future<void> renew() async {
      if (!_started || epoch != _epoch) return;
      _renewing = true;
      _status.value = WakeLinkStatus(
        WakeLinkState.unauthorized,
        reason: reason,
      );
      if (!_started || epoch != _epoch) return;
      _log?.call(
        'SocketWakeListener: refused ($reason); renewing the credentials',
      );
      try {
        await onRefused(reason);
      } on Object catch (error, stackTrace) {
        _onError?.call(error, stackTrace, 'SocketWakeListener onRefused');
      }
      // Let go of meanwhile — signed out, hidden, stopped: nothing to do.
      if (!_started || epoch != _epoch) return;
      _renewing = false;
      if (_signedIn && _visible) _connect();
    }

    if (delay == null) {
      unawaited(renew());
      return;
    }
    _log?.call(
      'SocketWakeListener: refused again ($reason); renewing in '
      '${delay.inMilliseconds} ms',
    );
    _scheduleRetry(
      delay,
      WakeLinkState.unauthorized,
      reason,
      () => unawaited(renew()),
    );
  }

  void _scheduleRetry(
    Duration delay,
    WakeLinkState state,
    String reason,
    void Function() action,
  ) {
    _retryTimer?.cancel();
    _retryTimer = Timer(delay, () {
      _retryTimer = null;
      action();
    });
    _status.value = WakeLinkStatus(state, reason: reason, retryIn: delay);
  }

  Future<void> _runKind(WakeEvent event) async {
    if (_engineGone()) return;
    try {
      final onWake = _onWake;
      if (onWake != null) {
        await onWake(event);
      } else {
        final engine = this.engine!;
        // A kind the server tells about and the engine does not sync —
        // another engine's on the same database, a feature this app does not
        // have: nothing of it to pull here, and naming it to the engine is a
        // mistake (an ArgumentError) since it syncs only its own kinds.
        if (!engine.pullableKinds.contains(event.kind)) {
          _log?.call(
            'SocketWakeListener: wake kind=${event.kind} is not a pullable '
            'kind of the engine; nothing to pull',
          );
          return;
        }
        await engine.sync(
          pushKinds: {event.kind},
          pullKinds: {event.kind},
          trigger: SyncTrigger.wake,
        );
      }
    } on Object catch (error, stackTrace) {
      _onError?.call(
        error,
        stackTrace,
        'SocketWakeListener onWake kind=${event.kind}',
      );
    }
  }

  Future<void> _runAll() async {
    if (_engineGone()) return;
    try {
      final catchUp = _catchUp;
      if (catchUp != null) {
        await catchUp();
      } else {
        await engine!.sync(trigger: SyncTrigger.wake);
      }
    } on Object catch (error, stackTrace) {
      _onError?.call(error, stackTrace, 'SocketWakeListener catch-up sync');
    }
  }

  bool _stillActive(int epoch) => _started && _open && epoch == _epoch;

  /// Whether the engine was disposed. It syncs nothing any more, and neither
  /// does a listener built for it: the listener stops — no socket, no
  /// retries.
  bool _engineGone() {
    final engine = this.engine;
    if (engine == null || !engine.isDisposed) return false;
    _log?.call('SocketWakeListener: the engine was disposed; stopping');
    unawaited(stop());
    return true;
  }
}
