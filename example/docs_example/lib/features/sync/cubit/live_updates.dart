import 'dart:async';
import 'dart:convert';

import 'package:bloc_signals/bloc_signals.dart';
import 'package:docs_example/core/logging/logging.dart';
import 'package:docs_example/features/sync/cubit/sync_log.dart';
import 'package:docs_example/features/sync/data/live_feed_socket.dart';
import 'package:flutter/foundation.dart' show ValueListenable, immutable;
import 'package:offline_first_sync_drift/offline_first_sync_drift.dart'
    show SyncDatabaseMixin;
import 'package:signals_core/signals_core.dart' show SignalOptions;
import 'package:sync_socket_wake_listener/sync_socket_wake_listener.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

/// How the app is doing on the backend's live change feed.
enum LiveUpdatesState {
  /// Switched off.
  off,

  /// Opening the socket.
  connecting,

  /// Connected: a change on the server reaches this device in about a
  /// second.
  connected,

  /// The socket dropped; a retry is scheduled.
  reconnecting,

  /// The server refused the sign-in (`4401`): the token expired, or the
  /// server forgot it. The session signs in again and the feed reconnects
  /// at once; until then other devices' changes arrive at the next sync.
  refused,
}

/// Where the live feed stands, for the sync panel.
@immutable
final class LiveUpdatesStatus {
  const new({
    this.enabled = false,
    this.state = LiveUpdatesState.off,
    this.clients,
  });

  /// Whether the user wants live updates at all.
  final bool enabled;

  final LiveUpdatesState state;

  /// How many apps of this user the server said were listening, this one
  /// included — from its `hello` frame.
  final int? clients;

  /// A sentence for the sync panel.
  String get description => switch (state) {
    LiveUpdatesState.off =>
      'Live updates: off — other devices reach you at the next sync',
    LiveUpdatesState.connecting => 'Live updates: on — connecting…',
    LiveUpdatesState.connected =>
      'Live updates: on — connected'
          '${clients == null || clients! < 2 ? '' : ', $clients apps online'}',
    LiveUpdatesState.reconnecting => 'Live updates: on — reconnecting…',
    LiveUpdatesState.refused =>
      'Live updates: off for now — the sign-in expired; signing in again…',
  };

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is LiveUpdatesStatus &&
          other.enabled == enabled &&
          other.state == state &&
          other.clients == clients;

  @override
  int get hashCode => Object.hash(enabled, state, clients);

  @override
  String toString() => 'LiveUpdatesStatus(${state.name}, clients: $clients)';
}

/// Follows the backend's `GET /ws` feed, and pulls when it says so — one
/// connection per session.
///
/// Sync is a pull: without this, a change made on device A reaches device B
/// at B's next sync. The feed carries no data, only "kind X moved on", and
/// the answer is the normal pull, so nothing about paging, tombstones or
/// conflicts is duplicated here.
///
/// The connection is `sync_socket_wake_listener`'s, the one any app of the
/// library would use: a [WebSocketWakeChannel] reads the frames and a
/// [SocketWakeListener] decides what they cause — a burst becomes one pull
/// per kind, frames that arrive while a pull runs cause one more, every
/// (re)connect catches up (a frame sent while the app was not listening is
/// not sent again), the backend being down is met with backoff, and the
/// socket closes while the app is not on screen. What is left here is this
/// feed's own: reading its frames, the count of apps online, and the lines
/// for the sync log.
///
/// The feed is signed in: the handshake carries the user's token
/// ([WebSocketWakeChannel]'s `authProvider` — in the address, `?token=`,
/// since a browser's WebSocket carries no headers), and the backend puts
/// the app in its user's room. Its `hello` counts that user's apps, and its
/// frames are that user's changes; a frame that names somebody else is
/// dropped all the same.
///
/// A token the backend does not know is refused (close code 4401): an
/// expired sign-in, not a network blip (QA 2026-09-28 F4). The feed signs
/// in again at once — [renewToken], the session's `credentials.renew` — and
/// reconnects with the new token, rather than retrying the stale one with
/// backoff until some request of the sync happens to renew it (23 refusals
/// in 11 minutes, silently, with automatic sync off). Until it is back the
/// status says so ([LiveUpdatesState.refused]). One renewal per refusal: a
/// server that refuses the renewed token too is left to the listener's
/// backoff.
final class LiveUpdates extends CubitSignal<LiveUpdatesStatus> {
  /// [onChanged] pulls a kind the server said changed — and, after a
  /// (re)connect, every one of [kinds]. [token] signs the socket in: the
  /// user's token, or `null` while there is none. [connect] opens the
  /// socket — through the device's network switch, in the app; a fake, in
  /// tests.
  new({
    required Uri backendUrl,
    required this.kinds,
    required this._onChanged,
    required this._log,
    Future<void> Function(Set<String> kinds)? onCatchUp,
    this.userId,
    this.device,
    Future<String?> Function()? token,
    this.renewToken,
    WebSocketChannel Function(Uri url)? connect,
    this.debounce = const Duration(milliseconds: 300),
    this.heldAfter = const Duration(seconds: 5),
  }) : _connect = connect ?? openLiveFeedSocket,
       _onCatchUp =
           onCatchUp ??
           ((kinds) =>
               Future.wait([for (final kind in kinds) _onChanged(kind)])),
       super(
         initialState: const LiveUpdatesStatus(),
         options: const SignalOptions(name: 'LiveUpdates'),
       ) {
    _channel = WebSocketWakeChannel(
      url: feedUrl(backendUrl),
      parse: _readChange,
      // Asked before every handshake: a token renewed meanwhile is the one
      // the next one carries.
      authProvider: token == null
          ? null
          : () async => switch (_handedOut = await token()) {
              final token? when token.isNotEmpty => WebSocketAuth(
                query: {'token': token},
                headers: {'Authorization': 'Bearer $token'},
              ),
              _ => WebSocketAuth.none,
            },
      connector: (url, _) => _socket = _connect(url),
    );
    _listener = SocketWakeListener<SyncDatabaseMixin>.channel(
      channel: _channel,
      onWake: (event) => _oneAtATime(event.kind, () => _pull(event)),
      catchUp: _catchUp,
      debounce: debounce,
      reconnectionDelay: const Duration(seconds: 1),
      reconnectionDelayMax: _backoffMax,
      logger: (message) => log(LogTopic.sync, message, level: LogLevel.debug),
      onError: (error, _, [_]) => _log.add(
        error is WakeRefusedException
            ? 'Live updates: the server refused the sign-in ($error)'
            : 'Live updates: $error',
        level: SyncLogLevel.warning,
      ),
      // Refused (4401 — an expired sign-in): the listener asks for a new
      // token through this, and connects again as soon as it returns, with
      // the token as it is then.
      onRefused: (_) async {
        await _renewAfterRefusal();
      },
    );
  }

  /// Signs the user in again after the feed was refused, and says whether
  /// there is a token to try — `credentials.renewAfterRejecting`: given the
  /// token the refused handshake carried, it renews only when that one is
  /// still the session's (the sync's own requests may have renewed it
  /// already). `null`: nothing renews; the listener retries with backoff.
  final Future<bool> Function(String? rejected)? renewToken;

  /// How long a connection has to hold before a later refusal may renew
  /// the token again: a server that accepts the handshake and then refuses
  /// the renewed token as well must not be renewed in a loop.
  final Duration heldAfter;

  /// The longest the listener waits between two attempts.
  static const _backoffMax = Duration(seconds: 30);

  /// The token the last handshake carried.
  String? _handedOut;

  /// When the token was last renewed after a refusal, and whether a
  /// connection has held since.
  DateTime? _renewedAt;
  bool _heldSinceRenewal = false;
  bool _renewing = false;
  Timer? _holding;

  /// `http://host` → `ws://host/ws`, `https` → `wss`.
  static Uri feedUrl(Uri backendUrl) => backendUrl.replace(
    scheme: backendUrl.scheme == 'https' ? 'wss' : 'ws',
    path: '/ws',
  );

  /// The signed-in user. A `changed` frame that names somebody else is
  /// dropped — the backend sends none, and their records are not in this
  /// user's pull anyway. `null` follows every frame.
  final String? userId;

  /// This device (`X-Device-Id`). The backend's `changed` frame names the
  /// device that wrote the change: a run woken by frames that all name this
  /// one is this device's own write coming back, and pulls nothing
  /// (`WakeEvent.onlyFrom`).
  final String? device;

  /// What a (re)connect pulls: everything may have changed meanwhile.
  final Set<String> kinds;

  /// How long several `changed` frames are collected before one pull runs:
  /// a burst of five writes elsewhere is one pull, not five.
  final Duration debounce;

  final Future<void> Function(String kind) _onChanged;

  /// The pull of every kind after (re)connecting, in one call — each kind
  /// pulled with [_onChanged] unless told otherwise: the sync names it apart
  /// ("Live updates connected").
  final Future<void> Function(Set<String> kinds) _onCatchUp;
  final SyncLog _log;
  final WebSocketChannel Function(Uri url) _connect;

  late final WebSocketWakeChannel _channel;
  late final SocketWakeListener<SyncDatabaseMixin> _listener;

  /// The socket opened last.
  WebSocketChannel? _socket;
  StreamSubscription<Object?>? _frames;

  /// The pulls this feed set off, one after the other for each kind — and
  /// each kind on its own: a pull that waits (for a todo's conflict to be
  /// answered) holds up the pulls of its kind, never another kind's.
  final Map<String, Future<void>> _pulls = {};

  /// How the connection stands — the app bar's status reads it.
  ValueListenable<WakeLinkStatus> get link => _listener.status;

  bool get enabled => value.enabled;

  /// Switches the feed on or off.
  Future<void> setEnabled({required bool enabled}) async {
    if (this.enabled == enabled || isClosed) return;
    if (enabled) {
      _emitStatus(value.copyWith(enabled: true));
      _frames = _channel.messages.listen(_readGreeting);
      _listener.status.addListener(_linkChanged);
      await _listener.start();
    } else {
      await _stop();
      _emitStatus(const LiveUpdatesStatus());
      _log.add('Live updates switched off');
    }
  }

  /// Closes the socket that is open — what losing the network does. The
  /// listener notices and retries with backoff.
  void dropConnection() {
    final socket = _socket;
    _socket = null;
    unawaited(socket?.sink.close());
  }

  Future<void> _stop() async {
    _listener.status.removeListener(_linkChanged);
    _holding?.cancel();
    _holding = null;
    await _listener.stop();
    unawaited(_frames?.cancel());
    _frames = null;
  }

  /// The server refused the feed's sign-in: sign in again — once per
  /// refusal streak — and say whether the feed may connect with the new
  /// token now. The sync log says what happened.
  Future<bool> _renewAfterRefusal() async {
    final renew = renewToken;
    if (renew == null || _renewing || isClosed || !enabled) return false;
    final renewedAt = _renewedAt;
    if (renewedAt != null &&
        !_heldSinceRenewal &&
        DateTime.now().difference(renewedAt) < _backoffMax) {
      _log.add(
        'Live updates: refused again right after signing in again — the '
        'next try is the listener\'s own',
        level: SyncLogLevel.warning,
      );
      return false;
    }
    _renewing = true;
    try {
      _log.add(
        'Live updates: the sign-in expired — signing in again',
        level: SyncLogLevel.warning,
      );
      final renewed = await renew(_handedOut);
      _renewedAt = DateTime.now();
      _heldSinceRenewal = false;
      if (!renewed) {
        _log.add(
          'Live updates: could not sign in again — the listener tries '
          'later',
          level: SyncLogLevel.warning,
        );
      }
      return renewed && enabled && !isClosed;
    } on Object catch (error) {
      _log.add(
        'Live updates: signing in again failed: $error',
        level: SyncLogLevel.warning,
      );
      return false;
    } finally {
      _renewing = false;
    }
  }

  /// `hello` says how many apps are listening, this one included.
  void _readGreeting(Object? message) {
    final frame = _decode(message);
    if (frame == null || frame['type'] != 'hello') return;
    final clients = frame['clients'];
    final count = clients is int ? clients : null;
    _log.add('Live updates connected (${count ?? 1} app(s) online)');
    _emitStatus(value.copyWith(clients: count));
  }

  /// `changed` wakes its kind — unless it is another user's record — with
  /// the record and the device that wrote it, as the backend names them:
  /// what [_pull] tells this device's own writes by.
  WakeMessage? _readChange(Object? message) {
    final frame = _decode(message);
    if (frame == null || frame['type'] != 'changed') return null;
    final kind = frame['kind'];
    if (kind is! String || kind.isEmpty) return null;
    // A frame that names nobody comes from a server without users, and is
    // everybody's business.
    final owner = frame['userId'];
    if (userId != null && owner is String && owner != userId) return null;
    final id = frame['id'];
    final writer = frame['device'];
    _log.add(
      device != null && writer == device
          ? 'Woken by this device\'s own change of $kind'
          : 'Woken by the server: $kind changed',
      verbose: true,
    );
    return WakeMessage(
      kind,
      id: id is String ? id : null,
      device: writer is String ? writer : null,
    );
  }

  static Map<String, Object?>? _decode(Object? message) {
    if (message is! String) return null;
    try {
      final json = jsonDecode(message);
      return json is Map<String, Object?> ? json : null;
    } on FormatException {
      return null;
    }
  }

  Future<void> _oneAtATime(String kind, Future<void> Function() pull) =>
      _pulls[kind] = (_pulls[kind] ?? Future.value()).then((_) => pull());

  /// Pulls the kind of [event] — unless every wake of it names this device
  /// as the writer: its own write coming back, nothing changed elsewhere
  /// (QA 2026-09-28 F11: every push cost a pull of its own row, told as a
  /// change "elsewhere"). A wake that names no device may be anybody's.
  Future<void> _pull(WakeEvent event) async {
    final kind = event.kind;
    final self = device;
    if (self != null && event.onlyFrom(self)) {
      _log.add(
        'Woken by this device\'s own change of $kind: nothing to pull',
        verbose: true,
      );
      return;
    }
    try {
      await _onChanged(kind);
    } on Object catch (error) {
      _log.add(
        'Pull after a server wake failed: $error',
        level: SyncLogLevel.warning,
      );
    }
  }

  /// After a (re)connect: one pull of every kind, once each kind's pull
  /// under way is done — one call, so the sync log tells one run, "Live
  /// updates connected", and says it once (QA round 3's N4: a call per kind,
  /// each started when its kind was free, a few milliseconds apart, made two
  /// or three identical runs and nine lines; the listener catches up once
  /// per connect — package round C pinned it).
  ///
  /// Not waited for: the listener holds every wake while a catch-up runs.
  /// A wake that comes meanwhile is pulled after the catch-up — every
  /// kind's next pull waits for it — so nothing is pulled before a change
  /// and then missed. A pull does not wait for the user (only a push asks),
  /// so one kind cannot hold the others for long.
  Future<void> _catchUp() async {
    final kinds = {...this.kinds};
    final under = [
      for (final kind in kinds)
        (_pulls[kind] ?? Future.value()).then<void>(
          (_) {},
          onError: (Object _) {},
        ),
    ];
    final catchUp = Future.wait(under).then((_) async {
      try {
        await _onCatchUp(kinds);
      } on Object catch (error) {
        _log.add(
          'Catching up after a reconnect failed: $error',
          level: SyncLogLevel.warning,
        );
      }
    });
    for (final kind in kinds) {
      _pulls[kind] = catchUp;
    }
  }

  void _linkChanged() {
    final status = _listener.status.value;
    final retryIn = status.retryIn;
    if (retryIn != null && status.state != WakeLinkState.unauthorized) {
      _log.add(
        'Live updates lost (${status.reason}); retrying in '
        '${retryIn.inSeconds}s',
        level: SyncLogLevel.warning,
      );
    }
    // A connection that holds lets a later refusal renew the token again.
    _holding?.cancel();
    _holding = status.state == WakeLinkState.connected
        ? Timer(heldAfter, () => _heldSinceRenewal = true)
        : null;
    _emitStatus(
      value.copyWith(
        state: switch (status.state) {
          WakeLinkState.off => LiveUpdatesState.off,
          WakeLinkState.connecting => LiveUpdatesState.connecting,
          WakeLinkState.connected => LiveUpdatesState.connected,
          WakeLinkState.reconnecting => LiveUpdatesState.reconnecting,
          // A token the backend does not know any more: signing in again.
          WakeLinkState.unauthorized => LiveUpdatesState.refused,
        },
      ),
    );
  }

  void _emitStatus(LiveUpdatesStatus status) {
    if (!isClosed) emit(status);
  }

  @override
  Future<void> close() async {
    if (isClosed) return;
    await _stop();
    await _listener.dispose();
    // Released once the listener let go of it; nothing waits for its
    // streams to wind down.
    unawaited(_channel.dispose());
    await super.close();
  }
}

extension on LiveUpdatesStatus {
  LiveUpdatesStatus copyWith({
    bool? enabled,
    LiveUpdatesState? state,
    int? clients,
  }) => LiveUpdatesStatus(
    enabled: enabled ?? this.enabled,
    state: state ?? this.state,
    clients: clients ?? this.clients,
  );
}
