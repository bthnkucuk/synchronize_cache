import 'dart:async';

import 'package:meta/meta.dart';
import 'package:search_engine/src/search_events.dart';

/// An engine's attachment to one user, as the pass that works for them sees
/// it: over the moment the engine leaves that user — a sign-out, a switch to
/// another user, a dispose.
@internal
final class Attachment {
  /// The attachment to a user the engine has just attached to.
  Attachment();

  /// One that is over already: the engine is attached to nobody.
  Attachment.over() {
    end();
  }

  final Completer<void> _over = Completer<void>();

  /// Whether the engine has left the user.
  bool get isOver => _over.isCompleted;

  /// Completes when the engine leaves the user.
  Future<void> get whenOver => _over.future;

  /// Leaves the user. Once is enough; again is nothing.
  void end() {
    if (!_over.isCompleted) _over.complete();
  }
}

/// What the parts of a `SearchEngine` share and change: who it works for,
/// whether it is still alive, what a pass is doing, and the streams that tell
/// watchers when engine state changes.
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

  /// Set once by `dispose`; every entry point checks it.
  bool isDisposed = false;

  /// Whether a pass is running — engine state, not a row anywhere, so the
  /// streams that show it are told through [stateChanges].
  bool isIndexing = false;

  int _pauseDepth = 0;

  /// Whether indexing is currently paused (counted so nested pauses behave).
  bool get isPaused => _pauseDepth > 0;

  /// Increments the pause depth, notifying watchers on the `0 -> 1` edge.
  void pause() {
    if (_pauseDepth++ == 0) stateChanged();
  }

  /// Decrements the pause depth; returns `true` when the outermost pause
  /// lifts and notifies watchers.
  bool resume() {
    if (_pauseDepth == 0) return false;
    _pauseDepth--;
    if (_pauseDepth > 0) return false;
    stateChanged();
    return true;
  }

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

  /// Emits [event] on [events] unless the controller is already closed.
  void emit(SearchEvent event) {
    if (!events.isClosed) events.add(event);
  }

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
