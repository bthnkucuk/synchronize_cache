import 'dart:async';
import 'dart:collection';
import 'dart:math' as math;

import 'package:meta/meta.dart';
import 'package:synchronized/synchronized.dart';

/// Collects what arrives one item at a time and hands it to [write] in
/// chunks — what the content pass does with the texts its callbacks return.
///
/// The point is memory. A batch of 200 notes with a 500 KB attachment each
/// is 100 MB of text when it is all held until the last callback answers;
/// written as it arrives, never much more than a chunk is waiting. A chunk
/// is bounded twice, by its count and by its size: two hundred short notes
/// go together, because every chunk is a commit and every commit costs FTS5
/// a segment, while two big attachments do not. A caller whose item fills a
/// chunk waits for it to be written, which is what keeps fast callbacks from
/// running ahead of the database.
///
/// One chunk is written at a time. When a write fails, nothing more is
/// written — the database is unlikely to take the next chunk either, and
/// what was not written stays queued for the next pass — and [close] throws
/// that error. [add] never throws, so a caller running under
/// `forEachLimited` keeps its promise not to.
@internal
final class ChunkedWriter<T> {
  ChunkedWriter({
    required int size,
    required int maxBytes,
    required this._sizeOf,
    required this._write,
  }) : _size = math.max(size, 1),
       _maxBytes = math.max(maxBytes, 1);

  final int _size;
  final int _maxBytes;
  final int Function(T item) _sizeOf;
  final Future<void> Function(List<T> chunk) _write;

  // A deque, because chunks leave from the front: a list would move every
  // item behind a chunk, for every chunk, while callbacks keep adding more.
  final ListQueue<(T item, int bytes)> _waiting = ListQueue();
  int _waitingBytes = 0;
  final Lock _lock = Lock();
  (Object, StackTrace)? _failure;

  /// Whether a write has failed. Nothing more is written once one has, so a
  /// caller can skip the work of producing more.
  bool get hasFailed => _failure != null;

  /// Whether what is waiting fills a chunk, by count or by size.
  bool get _full => _waiting.length >= _size || _waitingBytes >= _maxBytes;

  /// Adds [item], and writes a chunk when this completes one.
  ///
  /// Returns synchronously when the buffer is not yet full so callers avoid
  /// allocating a `Future` or scheduling a microtask on the in-memory fast path.
  FutureOr<void> add(T item) {
    if (hasFailed) return null;
    final bytes = _sizeOf(item);
    _waiting.add((item, bytes));
    _waitingBytes += bytes;
    if (!_full) return null;
    return _lock.synchronized(() => _writeWhile(() => _full));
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
      final chunk = _take();
      try {
        await _write(chunk);
      } catch (error, stackTrace) {
        _failure = (error, stackTrace);
        _waiting.clear();
        _waitingBytes = 0;
      }
    }
  }

  /// The next chunk: items from the front until the count or the size is
  /// reached — always at least one, however big it is.
  List<T> _take() {
    final chunk = <T>[];
    var bytes = 0;
    while (_waiting.isNotEmpty && chunk.length < _size) {
      if (chunk.isNotEmpty && bytes + _waiting.first.$2 > _maxBytes) break;
      final (item, size) = _waiting.removeFirst();
      _waitingBytes -= size;
      bytes += size;
      chunk.add(item);
    }
    return chunk;
  }
}
