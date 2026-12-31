import 'dart:async' show StreamSubscription, unawaited;

import 'package:connectivity_plus/connectivity_plus.dart'
    show Connectivity, ConnectivityResult;
import 'package:offline_first_sync_drift/offline_first_sync_drift.dart'
    show SyncDatabaseMixin, SyncEngine, SyncTrigger;
import 'package:sync_socket_wake_listener/src/callbacks.dart';

/// Triggers a full sync whenever the device regains network connectivity.
///
/// Listens to `Connectivity.onConnectivityChanged` and calls [onReconnect]
/// (default: a full `engine.sync(trigger: SyncTrigger.auto)`) whenever any non-none connectivity type
/// appears after a period with no connectivity. Whether the device starts
/// offline is asked once, on [start]: the stream need not say.
///
/// A connectivity type is a hint, not a promise that the server can be
/// reached (a captive portal is Wi-Fi too); the sync it triggers finds out.
///
/// Call [start] to begin listening and [dispose] to release resources.
final class NetworkSyncHandler<DB extends SyncDatabaseMixin> {
  /// A handler for [engine]; [onReconnect] replaces the default sync, and
  /// [onError] hears about a sync that failed.
  NetworkSyncHandler({
    required this.engine,
    Connectivity? connectivity,
    this._onReconnect,
    this._onError,
  }) : _connectivity = connectivity ?? Connectivity();

  /// The sync engine to trigger on reconnect.
  final SyncEngine<DB> engine;

  final Connectivity _connectivity;
  final Future<void> Function()? _onReconnect;
  final WakeErrorHandler? _onError;

  StreamSubscription<List<ConnectivityResult>>? _subscription;
  bool _wasOffline = false;

  /// Whether the stream said anything since [start]: its word is newer than
  /// the answer to the initial question.
  bool _heard = false;

  // ---------------------------------------------------------------------------
  // Public API
  // ---------------------------------------------------------------------------

  /// Start listening for connectivity changes. Calling it again while
  /// listening does nothing.
  Future<void> start() async {
    if (_subscription != null) return;
    _heard = false;
    _wasOffline = false;
    final subscription = _connectivity.onConnectivityChanged.listen(
      _onChanged,
      onError: (Object error, StackTrace stackTrace) => _onError?.call(
        error,
        stackTrace,
        'NetworkSyncHandler connectivity stream',
      ),
    );
    _subscription = subscription;
    final List<ConnectivityResult> now;
    try {
      now = await _connectivity.checkConnectivity();
    } on Object catch (error, stackTrace) {
      _onError?.call(error, stackTrace, 'NetworkSyncHandler checkConnectivity');
      return;
    }
    if (identical(_subscription, subscription) && !_heard) {
      _wasOffline = _isOffline(now);
    }
  }

  /// Stop listening and release resources.
  void dispose() {
    _subscription?.cancel();
    _subscription = null;
  }

  // ---------------------------------------------------------------------------
  // Internal
  // ---------------------------------------------------------------------------

  void _onChanged(List<ConnectivityResult> results) {
    _heard = true;
    if (_isOffline(results)) {
      _wasOffline = true;
      return;
    }
    if (!_wasOffline) return;
    _wasOffline = false;
    unawaited(_sync());
  }

  Future<void> _sync() async {
    if (engine.isDisposed) {
      dispose();
      return;
    }
    try {
      final onReconnect = _onReconnect;
      if (onReconnect != null) {
        await onReconnect();
      } else {
        await engine.sync(trigger: SyncTrigger.auto);
      }
    } on Object catch (error, stackTrace) {
      _onError?.call(error, stackTrace, 'NetworkSyncHandler sync');
    }
  }

  static bool _isOffline(List<ConnectivityResult> results) =>
      !results.any((r) => r != ConnectivityResult.none);
}
