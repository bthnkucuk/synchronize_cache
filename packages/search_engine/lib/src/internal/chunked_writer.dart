import 'dart:collection';
import 'dart:math' as math;

import 'package:meta/meta.dart';
import 'package:synchronized/synchronized.dart';

/// Collects what arrives one item at a time and hands it to [write] in
/// chunks of [size] — what the content pass does with the texts its
/// callbacks return.
///
/// The point is memory. A batch of 200 notes with a 500 KB attachment each
/// is 100 MB of text when it is all held until the last callback answers;
/// written as it arrives, never much more than a chunk is waiting. A caller
/// whose item fills a chunk waits for it to be written, which is what keeps
/// fast callbacks from running ahead of the database.
///
/// One chunk is written at a time. When a write fails, nothing more is
/// written — the database is unlikely to take the next chunk either, and
/// what was not written stays queued for the next pass — and [close] throws
/// that error. [add] never throws, so a caller running under
/// `forEachLimited` keeps its promise not to.
@internal
final class ChunkedWriter<T> {
  ChunkedWriter({required int size, required this._write})
    : _size = math.max(size, 1);

  final int _size;
  final Future<void> Function(List<T> chunk) _write;

  // A deque, because chunks leave from the front: a list would move every
  // item behind a chunk, for every chunk, while callbacks keep adding more.
  final ListQueue<T> _waiting = ListQueue<T>();
  final Lock _lock = Lock();
  (Object, StackTrace)? _failure;

  /// Whether a write has failed. Nothing more is written once one has, so a
  /// caller can skip the work of producing more.
  bool get hasFailed => _failure != null;

  /// Adds [item], and writes a chunk when this completes one.
  Future<void> add(T item) async {
    if (hasFailed) return;
    _waiting.add(item);
    if (_waiting.length < _size) return;
    await _lock.synchronized(() => _writeWhile(() => _waiting.length >= _size));
  }

  /// Writes what is left, and throws the error of a write that failed.
  Future<void> close() async {
    await _lock.synchronized(() => _writeWhile(() => _waiting.isNotEmpty));
    if (_failure case (final error, final stackTrace)) {
      Error.throwWithStackTrace(error, stackTrace);
    }
  }

  Future<void> _writeWhile(bool Function() more) async {
    while (!hasFailed && more()) {
      final chunk = List<T>.generate(
        math.min(_size, _waiting.length),
        (_) => _waiting.removeFirst(),
      );
      try {
        await _write(chunk);
      } catch (error, stackTrace) {
        _failure = (error, stackTrace);
        _waiting.clear();
      }
    }
  }
}
