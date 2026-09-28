import 'package:bloc_signals/bloc_signals.dart';
import 'package:docs_example/core/message/message.dart';
import 'package:docs_example/features/lab/failures/lab_message.dart';
import 'package:docs_example/features/search/data/app_search.dart';
import 'package:flutter/foundation.dart';
import 'package:search_engine/search_engine.dart';
import 'package:signals_core/signals_core.dart' show SignalOptions;

/// The documents the engine gave up on, as last read, and whether a button
/// is at work.
@immutable
final class LabStuckState {
  const new({this.stuck, this.busy = false, this.message});

  /// `null` until somebody looked.
  final List<StuckDocument>? stuck;
  final bool busy;

  /// How the last button went — shown once, then cleared.
  final Message? message;

  @override
  bool operator ==(Object other) =>
      other is LabStuckState &&
      listEquals(other.stuck, stuck) &&
      other.busy == busy &&
      other.message == message;

  @override
  int get hashCode =>
      Object.hash(stuck == null ? null : Object.hashAll(stuck!), busy, message);
}

/// The Search lab's stuck documents: look, retry them, give up on them —
/// the sync panel's vocabulary for stuck operations, and for the same
/// reason: something that keeps failing must be visible, and retryable or
/// discardable by hand.
final class LabStuckCubit extends CubitSignal<LabStuckState> {
  new(this._search)
    : super(
        initialState: const LabStuckState(),
        options: const SignalOptions(name: 'LabStuckCubit'),
      );

  final AppSearch _search;

  /// Reads the list.
  Future<void> look() => _run(done: 'Read the stuck list');

  /// Gives every stuck document a fresh budget and indexes them now.
  Future<void> retry() =>
      _run(action: _search.retryStuck, done: 'Put back in the queue');

  /// Forgets them; what was indexed stays findable.
  Future<void> drop() => _run(
    action: _search.dropStuck,
    done: 'Forgotten',
    next: 'What was already indexed is still findable.',
  );

  /// The page showed the message.
  void clearMessage() {
    if (!isClosed && value.message != null) {
      emit(LabStuckState(stuck: value.stuck, busy: value.busy));
    }
  }

  /// Runs [action], if there is one, and always reads the list again — the
  /// point of every button here is what the list says afterwards.
  Future<void> _run({
    required String done,
    String next = '',
    Future<void> Function()? action,
  }) async {
    if (isClosed || value.busy) return;
    emit(LabStuckState(stuck: value.stuck, busy: true));
    try {
      await action?.call();
      final stuck = await _search.stuckDocuments();
      if (isClosed) return;
      emit(
        LabStuckState(
          stuck: stuck,
          message: LabDoneMessage(done, next: next),
        ),
      );
    } on Object catch (error) {
      if (isClosed) return;
      emit(
        LabStuckState(
          stuck: value.stuck,
          message: LabFailedMessage(done, error),
        ),
      );
    }
  }
}
