import 'dart:async';

import 'package:meta/meta.dart';

/// An engine's attachment to one user, as the pass that works for them sees
/// it: over the moment the engine leaves that user — a sign-out, a switch to
/// another user, a dispose.
///
/// A pass holds on to the one it started under. It asks whether it is over
/// at every batch; a content pass that is waiting for its callbacks is told
/// at once, because a callback may never answer and a sign-out cannot wait
/// for one.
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
