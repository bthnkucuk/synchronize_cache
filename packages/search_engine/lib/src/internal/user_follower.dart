import 'dart:async';

import 'package:meta/meta.dart';
import 'package:synchronized/synchronized.dart';

/// Binds the engine to whoever is signed in — what every app writes by hand
/// today, with a lock of its own, to survive the hand-off from an anonymous
/// user to a real one.
///
/// Two rules make it safe: requests are applied one at a time, and only the
/// last one still wanted is applied at all. Two sign-ins in the same
/// microtask therefore start the engine once, for the second user, instead of
/// backfilling everything the first user owns on the way past.
@internal
final class UserFollower {
  UserFollower({
    required this.start,
    required this.stop,
    required this.onError,
  });

  final Future<void> Function(String userId) start;
  final Future<void> Function() stop;

  /// A sign-in the engine could not follow through — reported, never thrown
  /// into a zone nobody is watching.
  final void Function(Object error, StackTrace stackTrace) onError;

  final Lock _lock = Lock();
  Object? _wanted = _nothingYet;
  Object? _applied = _nothingYet;

  /// Starts for every user id on [userIds] and stops on every `null`.
  ///
  /// Cancelling the returned subscription stops following; it leaves the
  /// engine attached to whoever it was attached to.
  StreamSubscription<String?> follow(Stream<String?> userIds) =>
      userIds.listen((userId) => unawaited(apply(userId)));

  /// Applies one request. Public so the engine can await what it asked for.
  Future<void> apply(String? userId) {
    // Set before queueing, so the requests behind this one can see it.
    _wanted = userId;
    return _lock.synchronized(() async {
      // An auth stream that already knows the answer can deliver two ids in
      // one turn of the event loop, and the lock hands the first one straight
      // through. Yielding once lets the second one register as the wanted
      // user before this one decides whether it still is.
      await null;
      if (_wanted != userId) return;
      // The same user twice in a row is one start: an app that rebuilds its
      // auth stream must not re-queue every row that user owns.
      if (_applied == userId) return;
      try {
        if (userId == null) {
          await stop();
        } else {
          await start(userId);
        }
        _applied = userId;
      } catch (error, stackTrace) {
        onError(error, stackTrace);
      }
    });
  }

  /// Distinct from `null`, which is a request in its own right here.
  static const Object _nothingYet = Object();
}
