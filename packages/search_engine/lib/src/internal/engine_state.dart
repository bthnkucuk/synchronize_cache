import 'dart:async';

import 'package:meta/meta.dart';
import 'package:search_engine/src/internal/attachment.dart';
import 'package:search_engine/src/internal/pause_switch.dart';
import 'package:search_engine/src/search_events.dart';
import 'package:synchronized/synchronized.dart';

/// What the parts of a `SearchEngine` share and change: who it works for,
/// whether it is still alive, what a pass is doing, and the locks that keep
/// them from running into each other.
///
/// One object, handed to every part, so that "which user" and "was it
/// disposed" have exactly one answer however the work is divided — the parts
/// are split by what they do, not by what they know.
@internal
final class EngineState {
  /// The signed-in user whose rows are being indexed, `null` while stopped.
  String? userId;

  /// The attachment to [userId], which the pass that works for them holds
  /// on to: over while the engine is attached to nobody, and ended the
  /// moment it leaves the user — before anything waits for that pass.
  Attachment attachment = Attachment.over();

  /// The kinds a search has found damaged since the engine attached to
  /// [userId] — SQLite could not read their index. Each is reported once,
  /// however many searches run into it after that.
  final Set<String> damagedKinds = {};

  /// The damaged kinds the next pass has to check, and build again when
  /// SQLite agrees that they are damaged.
  final Set<String> repairsDue = {};

  /// The indexes `simulateDamage` made look damaged, by user and kind: left
  /// out of their user's searches, and damaged to the check of the pass
  /// that repairs them — which ends it.
  final Set<(String userId, String kind)> simulatedDamage = {};

  /// Which of [kinds] are made to look damaged for [userId]; they are not
  /// any more once this has told.
  Set<String> takeSimulatedDamage(String userId, Iterable<String> kinds) {
    final taken = {
      for (final kind in kinds)
        if (simulatedDamage.contains((userId, kind))) kind,
    };
    simulatedDamage.removeAll([for (final kind in taken) (userId, kind)]);
    return taken;
  }

  /// Set once by `dispose`; every entry point checks it.
  bool isDisposed = false;

  /// Whether a pass is running — engine state, not a row anywhere, so the
  /// streams that show it are told through [stateChanges].
  bool isIndexing = false;

  /// The last rebuild this engine started, `null` when it has started none.
  RebuildStarted? lastRebuild;

  /// What the last storage preparation found and the next backfill has to
  /// act on: kinds whose documents are of an older shape, and whether the
  /// package's own tables had to be built again. Kept until a backfill acts
  /// on it, so a `clear` that prepares the storage does not swallow what the
  /// next `start` has to know.
  final Set<String> staleKinds = {};

  /// Whether the package's own tables had to be built again; kept like
  /// [staleKinds].
  bool storageRebuilt = false;

  /// Serializes `start`, `stop` and `clear`: two sign-ins that overlap end
  /// with the user of the last one attached, not with half of each.
  final Lock lifecycleLock = Lock();

  /// One indexing pass at a time, whoever asked for it.
  final Lock drainLock = Lock();

  /// Counted pauses; flipping it is a state change the streams are told of.
  late final PauseSwitch pause = PauseSwitch(onChanged: stateChanged);

  /// What the engine is doing, for `SearchEngine.events`.
  final StreamController<SearchEvent> events =
      StreamController<SearchEvent>.broadcast();

  /// The user the engine was attached to or detached from, as it happens.
  final StreamController<String?> userChanges =
      StreamController<String?>.broadcast();

  /// "A pass started", "a pass is over", "paused", "resumed": engine state
  /// that no table holds, told to the streams that show it.
  final StreamController<void> stateChanges =
      StreamController<void>.broadcast();

  /// Fires once when the engine is disposed, so streams that do not follow
  /// [userChanges] (like `results()`) end without pinning per-call `Future`
  /// listeners on [userChanges.done].
  final StreamController<void> disposed = StreamController<void>.broadcast();

  /// Tells the streams that show engine state to read it again.
  void stateChanged() {
    if (!stateChanges.isClosed) stateChanges.add(null);
  }

  /// Ends the streams — `dispose`, and nothing else, calls it.
  void closeStreams() {
    if (!disposed.isClosed) {
      disposed.add(null);
      unawaited(disposed.close());
    }
    unawaited(userChanges.close());
    unawaited(stateChanges.close());
    unawaited(events.close());
  }

  /// Throws once the engine is disposed — the first thing every entry
  /// point does.
  void checkNotDisposed() {
    if (isDisposed) {
      throw StateError(
        'This SearchEngine was disposed; create a new one to keep indexing.',
      );
    }
  }

  /// The attached user, for [call] — which names the public method in the
  /// message, so an app is told what it called too early.
  String requireUser(String call) {
    checkNotDisposed();
    final userId = this.userId;
    if (userId == null) {
      throw StateError(
        'SearchEngine.$call has no user to work for. Call '
        'start(userId: …) first — or start() in an app without accounts.',
      );
    }
    return userId;
  }
}
