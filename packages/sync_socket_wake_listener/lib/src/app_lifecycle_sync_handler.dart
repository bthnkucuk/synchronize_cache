// ignore_for_file: comment_references

import 'dart:async';
import 'dart:ui' show AppLifecycleState;

import 'package:drift/drift.dart' show GeneratedDatabase;
import 'package:flutter/widgets.dart'
    show WidgetsBinding, WidgetsBindingObserver;
import 'package:offline_first_sync_drift/offline_first_sync_drift.dart'
    show SyncEngine, SyncTrigger;
import 'package:sync_socket_wake_listener/src/callbacks.dart';
import 'package:sync_socket_wake_listener/src/internal/foreground.dart';

/// Catches up when the app comes back on screen, and — when it is handed
/// the interval — pauses the engine's automatic sync while the app is not.
///
/// Register with [WidgetsBinding] via [start] and release via [dispose].
///
/// - App shown again (after `hidden`/`paused`/`detached`) → calls [onResume]
///   (default: `engine.sync(trigger: SyncTrigger.auto)`, then
///   `engine.startAuto(autoSyncInterval)`
///   when an interval was given).
/// - App hidden → calls [onPause] (default: `engine.stopAuto()` when an
///   interval was given).
///
/// `inactive` is on screen: a glance at Control Center or the app switcher
/// costs no sync. Without [autoSyncInterval] the automatic sync belongs to
/// the app and is left alone. An engine that was disposed is left alone as
/// well — the handler detaches itself instead of syncing or arming a timer.
final class AppLifecycleSyncHandler<DB extends GeneratedDatabase>
    with WidgetsBindingObserver {
  /// A handler for [engine].
  ///
  /// Give [autoSyncInterval] to let the handler own the automatic sync:
  /// stopped while the app is hidden, restarted at that interval after the
  /// catch-up when it is shown. [onResume] and [onPause] replace the default
  /// behaviour; [onError] hears about a catch-up sync that failed.
  AppLifecycleSyncHandler({
    required this.engine,
    this.autoSyncInterval,
    this._onResume,
    this._onPause,
    this._onError,
  });

  /// The sync engine whose automatic sync is controlled.
  final SyncEngine<DB> engine;

  /// The automatic sync interval the handler restarts after the app is
  /// shown; `null` leaves the automatic sync to the app.
  final Duration? autoSyncInterval;

  final void Function()? _onResume;
  final void Function()? _onPause;
  final WakeErrorHandler? _onError;

  bool _started = false;
  bool _visible = true;

  /// Bumped whenever the app is hidden: a catch-up that ends afterwards must
  /// not start the timer again.
  int _generation = 0;

  // ---------------------------------------------------------------------------
  // Public API
  // ---------------------------------------------------------------------------

  /// Register this handler with [WidgetsBinding]. Calling it again while
  /// registered does nothing: the binding keeps its observers in a list, and
  /// a second entry would outlive [dispose].
  void start() {
    if (_started) return;
    _started = true;
    _visible = isForeground(WidgetsBinding.instance.lifecycleState);
    WidgetsBinding.instance.addObserver(this);
  }

  /// Unregister from [WidgetsBinding].
  void dispose() {
    if (!_started) return;
    _started = false;
    _generation++;
    WidgetsBinding.instance.removeObserver(this);
  }

  // ---------------------------------------------------------------------------
  // WidgetsBindingObserver
  // ---------------------------------------------------------------------------

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final visible = isForeground(state);
    if (!_started || visible == _visible) return;
    _visible = visible;
    if (visible) {
      _shown();
    } else {
      _hidden();
    }
  }

  // ---------------------------------------------------------------------------
  // Internal
  // ---------------------------------------------------------------------------

  void _shown() {
    final onResume = _onResume;
    if (onResume != null) {
      onResume();
      return;
    }
    unawaited(_catchUp(_generation));
  }

  void _hidden() {
    _generation++;
    final onPause = _onPause;
    if (onPause != null) {
      onPause();
    } else if (autoSyncInterval != null) {
      engine.stopAuto();
    }
  }

  Future<void> _catchUp(int generation) async {
    // Nothing to do for an engine that was disposed — an app resuming after
    // its user signed out. Syncing would throw, and a timer armed on it
    // would fire into a closed engine for as long as the app lives.
    if (engine.isDisposed) {
      dispose();
      return;
    }
    try {
      await engine.sync(trigger: SyncTrigger.auto);
    } on Object catch (error, stackTrace) {
      _onError?.call(error, stackTrace, 'AppLifecycleSyncHandler catch-up');
    }
    final interval = autoSyncInterval;
    if (interval == null ||
        generation != _generation ||
        !_started ||
        engine.isDisposed) {
      return;
    }
    engine.startAuto(interval: interval);
  }
}
