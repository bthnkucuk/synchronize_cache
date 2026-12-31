import 'dart:async';
import 'dart:math' as math;

import 'package:drift/drift.dart';
import 'package:meta/meta.dart';
import 'package:search_engine/src/config.dart';
import 'package:search_engine/src/exceptions.dart';
import 'package:search_engine/src/internal/chunked_writer.dart';
import 'package:search_engine/src/internal/engine_state.dart';
import 'package:search_engine/src/internal/failure_reporter.dart';
import 'package:search_engine/src/internal/source_binding.dart';
import 'package:search_engine/src/models/index_stats.dart';
import 'package:search_engine/src/models/search_write.dart';
import 'package:search_engine/src/search_events.dart';
import 'package:search_engine/src/services/search_queue_service.dart';
import 'package:search_engine/src/tables/search_queue.drift.dart';
import 'package:search_engine/src/transport/search_transport.dart';

/// Applies [items] in one [SearchTransport.writeBatch] via a single
/// [SearchTransport.writeAll] call and [ackAll], falling back on failure to
/// writing and acknowledging one item at a time inside a fresh batch so one
/// bad write fails only its own row while the rest commit.
@internal
Future<void> writeBatchWithFallback<T>({
  required SearchTransport transport,
  required List<T> items,
  required SearchWrite Function(T item) buildWrite,
  required Future<void> Function() ackAll,
  required Future<void> Function(T item) ackOne,
  required void Function(T item, Object error) onItemError,
  void Function()? onFallback,
}) async {
  final writes = [for (final item in items) buildWrite(item)];
  try {
    await transport.writeBatch(() async {
      await transport.writeAll(writes);
      await ackAll();
    });
  } catch (_) {
    onFallback?.call();
    await transport.writeBatch(() async {
      for (var i = 0; i < items.length; i++) {
        final item = items[i];
        try {
          await transport.writeAll([writes[i]]);
          await ackOne(item);
        } catch (error) {
          onItemError(item, error);
        }
      }
    });
  }
}

/// A document whose text is written and whose `content` callback still has to
/// run: the queue row that asked for it, its binding, and the row it was
/// built from.
@internal
typedef PendingContent = ({
  SearchQueueRow row,
  SourceBinding binding,
  TypedResult source,
});

/// What a `content` callback returned, on its way into the index.
typedef _Resolved = ({SearchQueueRow row, String content});

/// The second pass: the text that is not in the row.
///
/// It runs after the documents of a batch are written, so a title is
/// searchable within milliseconds of a write while the text of its child
/// rows — or of a file on a server — is still on its way. A callback that
/// fails never withholds the document it belongs to.
@internal
final class ContentService({
  required final SearchQueueService _queue,
  required final SearchTransport _transport,
  required final SearchConfig _config,
  required final DateTime Function() _clock,
}) {
  /// Resolves the content of [pending] and writes what came back.
  ///
  /// The documents are already searchable by their title, so nothing here
  /// withholds one: what a failure costs is another attempt at its content.
  ///
  /// A callback gets [SearchConfig.contentTimeout] to answer; one that takes
  /// longer has failed with a [TimeoutException], which costs its document
  /// no attempt. Once [attachment] is over — the user was left, the engine
  /// disposed — nothing is waited for at all: no callback is started, and
  /// one that is running is left to finish on its own, its answer not
  /// written. Those documents stay queued as they were, owing their
  /// content; what came back before is written.
  Future<IndexStats> resolve(
    List<PendingContent> pending,
    FailureReporter reporter, {
    required Attachment attachment,
  }) async {
    if (pending.isEmpty) return const IndexStats();

    final failed = <({SearchQueueRow row, Object error})>[];
    final postponed = <({SearchQueueRow row, Object error, bool givenUp})>[];
    var resolved = 0;
    // The callbacks whose answer — or failure — this pass took in.
    var answered = 0;

    // 1. Run the callbacks — outside any transaction, because they wait for
    //    things the database knows nothing about — and write what they
    //    return as it arrives, a chunk per transaction: contentWriteChunk
    //    texts, or fewer once they hold contentWriteChunkBytes together.
    //    Held until the last callback had answered, a batch of big
    //    attachments would be a batch of them in memory at once.
    final writer = ChunkedWriter<_Resolved>(
      size: _config.contentWriteChunk,
      maxBytes: _config.contentWriteChunkBytes,
      // What a Dart string takes in memory: two bytes per code unit.
      sizeOf: (item) => item.content.length * 2,
      write: (chunk) => _write(chunk, failed),
    );
    final activeAborts = <void Function()>{};
    final callbacks = _forEachLimited(
      pending,
      limit: _config.contentConcurrency,
      task: (item) async {
        // A chunk the database would not take at all ends the pass, and so
        // does a user that was left; fetching more would be work for
        // nobody. What is left stays queued.
        if (writer.hasFailed || attachment.isOver) return;
        final String? content;
        try {
          content = await _withTimeout(
            item.binding.contentOf!(item.binding.rowOf(item.source)),
            activeAborts,
          );
        } catch (error) {
          if (attachment.isOver) return;
          answered++;
          // An error the row is not to blame for costs it no attempt — until
          // it has been failing for so long that there is nothing to wait
          // for any more. One it is to blame for brings it closer to stuck.
          if (_isTransient(error)) {
            postponed.add((
              row: item.row,
              error: error,
              givenUp: _waitedTooLong(item.row),
            ));
          } else {
            failed.add((row: item.row, error: error));
          }
          return;
        }
        // An answer that comes after the user was left is nobody's: the
        // pass that asked for it is over.
        if (content == null || attachment.isOver) return;
        answered++;
        resolved++;
        final flush = writer.add((
          row: item.row,
          content: cutContent(content, _config.maxContentLength),
        ));
        if (flush is Future<void>) await flush;
      },
    );
    // A callback may never answer, and a sign-out must not wait for one:
    // the wait ends with the attachment as well, cancelling every in-flight
    // timeout timer immediately.
    try {
      await Future.any([callbacks, attachment.whenOver]);
    } finally {
      for (final abort in activeAborts.toList()) {
        abort();
      }
      activeAborts.clear();
    }
    await writer.close();

    // 2. Book what did not work out, and say so.
    if (failed.isNotEmpty || postponed.isNotEmpty) {
      final now = _clock();
      if (failed.isNotEmpty) {
        await _queue.failAll(failed, now: now, config: _config);
      }
      if (postponed.isNotEmpty) {
        await _queue.postponeAll(postponed, now: now, config: _config);
      }
      for (final failure in failed) {
        reporter.report(
          failure.row,
          failure.error,
          stage: IndexStage.content,
          willRetry: failure.row.tryCount + 1 < _config.maxTryCount,
          isEnvironmental: false,
        );
      }
      for (final failure in postponed) {
        reporter.report(
          failure.row,
          failure.error,
          stage: IndexStage.content,
          willRetry: !failure.givenUp,
          isEnvironmental: true,
        );
      }
    }

    return IndexStats(
      contentResolved: resolved,
      // What failed, and what nobody waited for once the user was left.
      contentPending:
          failed.length + postponed.length + pending.length - answered,
      failed: failed.length + postponed.length,
    );
  }

  /// Writes one chunk in one transaction: one statement batch for the texts
  /// and one for the queue rows. When that fails — one write the database
  /// refused — nothing of it was written, and the chunk is written again
  /// one text at a time, each on its own: the write that fails is that
  /// row's failure, and the rest commit.
  ///
  /// Every write carries the `seq` that was read: a callback that comes
  /// back after its row changed again writes nothing, and the newer version
  /// stays queued for its own pass.
  Future<void> _write(
    List<_Resolved> chunk,
    List<({SearchQueueRow row, Object error})> failed,
  ) => writeBatchWithFallback<_Resolved>(
    transport: _transport,
    items: chunk,
    buildWrite: (entry) => SearchContentWrite(
      originalId: entry.row.entityId,
      kind: entry.row.kind,
      userId: entry.row.userId,
      content: entry.content,
      ifQueuedSeq: entry.row.seq,
    ),
    ackAll: () => _queue.ackAll([for (final entry in chunk) entry.row]),
    ackOne: (entry) => _queue.ackAll([entry.row]),
    onItemError: (entry, error) => failed.add((row: entry.row, error: error)),
  );

  /// Awaits [future] bounded by [_config.contentTimeout] and registers an
  /// abort hook in [activeAborts] so ending the attachment cancels the timer
  /// and completes with `null` immediately without leaking timers or retaining
  /// suspended tasks.
  Future<String?> _withTimeout(
    Future<String> future,
    Set<void Function()> activeAborts,
  ) {
    final completer = Completer<String?>();
    late final Timer timer;
    late final void Function() abort;

    void finish(void Function() complete) {
      if (completer.isCompleted) return;
      timer.cancel();
      activeAborts.remove(abort);
      complete();
    }

    abort = () => finish(() => completer.complete(null));
    activeAborts.add(abort);
    timer = Timer(_config.contentTimeout, () {
      finish(
        () => completer.completeError(
          TimeoutException('Future not completed', _config.contentTimeout),
        ),
      );
    });
    unawaited(
      future.then(
        (value) => finish(() => completer.complete(value)),
        onError: (Object error, StackTrace stackTrace) =>
            finish(() => completer.completeError(error, stackTrace)),
      ),
    );
    return completer.future;
  }

  /// Whether this document has been waiting for its content for longer than
  /// [SearchConfig.contentGiveUpAfter].
  bool _waitedTooLong(SearchQueueRow row) =>
      _clock().toUtc().millisecondsSinceEpoch - row.enqueuedAtMs >
      _config.contentGiveUpAfter.inMilliseconds;

  /// Whether [error] says "try again later" rather than "this row is
  /// broken".
  ///
  /// Matched by what the error *is*, never by the name of its type: type
  /// names are minified on the web, and this package cannot import
  /// `dart:io` to name the errors of a socket. Apps add their own through
  /// [SearchConfig.isTransient] or by throwing [SearchRetryLater].
  bool _isTransient(Object error) =>
      error is TimeoutException ||
      error is SearchRetryLater ||
      (_config.isTransient?.call(error) ?? false);

  static Future<void> _forEachLimited<T>(
    List<T> items, {
    required int limit,
    required Future<void> Function(T item) task,
  }) async {
    var next = 0;
    Future<void> worker() async {
      while (next < items.length) {
        await task(items[next++]);
      }
    }

    await Future.wait([
      for (var i = 0; i < math.min(math.max(limit, 1), items.length); i++)
        worker(),
    ]);
  }
}

/// [content], cut to [maxLength] UTF-16 code units — what `String.length`
/// counts — or as it is when [maxLength] is `null`.
///
/// Never between the two halves of a character outside the Basic
/// Multilingual Plane (an emoji, most CJK extensions): half a character is
/// not text, and SQLite would store it as a replacement character.
@internal
String cutContent(String content, int? maxLength) {
  if (maxLength == null || content.length <= maxLength) return content;
  if (maxLength <= 0) return '';
  final last = content.codeUnitAt(maxLength - 1);
  final splitsAPair = last >= 0xD800 && last <= 0xDBFF;
  return content.substring(0, splitsAPair ? maxLength - 1 : maxLength);
}
