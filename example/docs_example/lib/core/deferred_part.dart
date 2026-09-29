import 'dart:async';

import 'package:docs_example/core/logging/logging.dart';
import 'package:docs_example/core/message/message.dart';
import 'package:flutter/foundation.dart';

/// Where a [DeferredPart]'s download stands.
@immutable
sealed class const PartState();

/// Nobody has asked for the part yet.
final class const PartIdle() extends PartState;

/// The part is on its way: the first visit to a page of it.
final class const PartLoading() extends PartState;

/// The part is there; its code runs at once from here on.
final class const PartLoaded() extends PartState;

/// The last download failed; the next [DeferredPart.load] tries again.
final class const PartFailed(final PartLoadFailure failure) extends PartState;

/// A library of the app that the web build downloads the first time it is
/// needed: a `deferred as` import, and where its download stands.
///
/// dart2js puts the code that only a deferred import reaches in a file of
/// its own — `main.dart.js_<n>.part.js` — which the prefix's
/// `loadLibrary()` fetches; nothing of it may be touched before that has
/// completed, or it throws. On the Dart VM and AOT — Android, iOS, the
/// desktop, the tests — the code is in the one binary and `loadLibrary()`
/// completes on the next turn of the event loop.
///
/// A prefix is loaded for the file that declares it, and only there: the
/// file that imports a library `deferred as x` makes the one [DeferredPart]
/// of `x`, and every other file goes through that file — never through a
/// second deferred import of the same library.
final class DeferredPart extends ChangeNotifier {
  /// [label] names the part in words — "the demo" — for the loading stamp
  /// and the failure; [loadLibrary] is the prefix's `loadLibrary`.
  new(this.label, this._loadLibrary);

  /// What the part is, in words.
  final String label;

  final Future<void> Function() _loadLibrary;

  /// What downloads a part: its own `loadLibrary`. A test puts a spy here
  /// to see which parts a page downloads, or a loader that fails.
  @visibleForTesting
  static PartLoader loader = const PartLoader();

  PartState _state = const PartIdle();
  Future<void>? _download;

  /// Where the download stands.
  PartState get state => _state;

  /// Whether the part's code may run.
  bool get isLoaded => _state is PartLoaded;

  /// Loads the part: downloads it the first time, and completes at once
  /// after that — with a future of the caller's own zone, never with the one
  /// the download was: a future of another zone may never complete in the
  /// caller's (a widget test's fake-async zone). Throws a [PartLoadFailure]
  /// when the download fails — the next call tries again.
  Future<void> load() =>
      isLoaded ? Future<void>.value() : _download ??= _fetch();

  /// Asks for the part without waiting for it: a page that shows [state]
  /// as it goes — loading, there, or failed with the way to try again.
  void request() => unawaited(load().then((_) {}, onError: (Object _) {}));

  Future<void> _fetch() async {
    _set(const PartLoading());
    try {
      await loader.load(this);
    } on Object catch (error, stackTrace) {
      _download = null;
      final failure = PartLoadFailure(this, error);
      _set(PartFailed(failure));
      log(
        LogTopic.route,
        failure.localized,
        level: LogLevel.warning,
        error: error,
        stackTrace: stackTrace,
      );
      Error.throwWithStackTrace(failure, stackTrace);
    }
    _set(const PartLoaded());
    log(LogTopic.route, 'Loaded $label');
  }

  // The listeners hear of a change after the frame that caused it: a part
  // may be asked for while a page is built, and the loading stamp is a
  // widget too.
  void _set(PartState state) {
    _state = state;
    scheduleMicrotask(notifyListeners);
  }

  /// Forgets that the part is here — its code stays loaded — so that the
  /// next [load] goes through a first visit again, in the caller's zone:
  /// for a test of what a first visit shows. [debugRestore] puts it back.
  @visibleForTesting
  void debugForget() {
    _download = null;
    _set(const PartIdle());
  }

  /// The part as loaded again, after [debugForget] — for a test that loaded
  /// every part before it ran.
  @visibleForTesting
  void debugRestore() {
    _download = null;
    _set(const PartLoaded());
  }

  @override
  String toString() =>
      'DeferredPart($label, ${switch (_state) {
        PartIdle() => 'idle',
        PartLoading() => 'loading',
        PartLoaded() => 'loaded',
        PartFailed() => 'failed',
      }})';
}

/// Downloads a [DeferredPart]'s library — its `loadLibrary` — when the
/// part asks: once, and again only after a download that failed.
class PartLoader {
  const new();

  Future<void> load(DeferredPart part) => part._loadLibrary();
}

/// A part of the app that could not be downloaded — the reader went
/// offline, or the site was deployed again under them: what the page that
/// needed it says instead, with the way to try again.
final class PartLoadFailure extends Message implements Exception {
  new(this.part, Object error)
    : super(
        '${_sentence(part.label)} could not be downloaded.',
        message: '$error',
        code: 'part-load-failed',
      );

  /// The part that did not arrive.
  final DeferredPart part;

  static String _sentence(String label) =>
      label.isEmpty ? label : '${label[0].toUpperCase()}${label.substring(1)}';
}
