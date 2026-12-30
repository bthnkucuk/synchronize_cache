import 'dart:async';

import 'package:drift/drift.dart';
import 'package:meta/meta.dart';
import 'package:search_engine/src/config.dart';
import 'package:search_engine/src/internal/attachment.dart';
import 'package:search_engine/src/internal/event_emitter.dart';
import 'package:search_engine/src/internal/failure_reporter.dart';
import 'package:search_engine/src/internal/source_binding.dart';
import 'package:search_engine/src/models/search_document.dart';
import 'package:search_engine/src/models/index_stats.dart';
import 'package:search_engine/src/models/search_write.dart';
import 'package:search_engine/src/search_events.dart';
import 'package:search_engine/src/services/content_service.dart';
import 'package:search_engine/src/services/search_queue_service.dart';
import 'package:search_engine/src/tables/search_queue.drift.dart';
import 'package:search_engine/src/transport/search_transport.dart';

/// Turns queued rows into documents.
///
/// Three rules decide how this reads:
/// - one row must not be able to stop the others, so every document is built
///   in its own try/catch — before anything is written, so an exception from
///   the app's own code never reaches a half-written transaction;
/// - nothing may be lost, so a queue row is removed in the same transaction
///   that writes its document, and only while it still carries the `seq` that
///   was read: a row that changed while it was being indexed stays queued;
/// - a first sync is tens of thousands of documents, so the work is done per
///   batch, not per row — one query per kind to load them, one statement
///   batch in one transaction to write them, and the event loop gets a turn
///   in between.
@internal
final class IndexService {
  IndexService({
    required this._db,
    required this._events,
    required this._queue,
    required this._content,
    required this._transport,
    required this._config,
    required this._bindings,
    required this._clock,
  });

  final GeneratedDatabase _db;
  final StreamController<SearchEvent> _events;
  final SearchQueueService _queue;
  final ContentService _content;
  final SearchTransport _transport;
  final SearchConfig _config;
  final Map<String, SourceBinding> _bindings;
  final DateTime Function() _clock;

  /// Indexes everything that is due for [userId] and returns what it did.
  ///
  /// Keeps taking batches until none is left, or until [shouldContinue] says
  /// to stop — a drain that is under way when the engine is disposed or the
  /// user changes ends at the next batch boundary, with everything it has
  /// written committed and everything else still queued.
  ///
  /// [attachment] is the one to [userId] this drain works for. Once it is
  /// over, the content pass of the batch at hand stops waiting for its
  /// callbacks as well: what has not answered stays queued.
  ///
  /// A document that fails keeps the `seq` it had, so this run walks past it:
  /// it is due again after its backoff, with one more attempt spent.
  Future<IndexStats> drain({
    required String userId,
    required Attachment attachment,
    bool Function() shouldContinue = _always,
    void Function()? onStart,
  }) async {
    if (!shouldContinue()) return const IndexStats();
    final kinds = _bindings.keys.toSet();
    Future<int> countFrom(int afterSeq) => _queue.countDue(
      userId: userId,
      kinds: kinds,
      afterSeq: afterSeq,
      now: _clock(),
      maxTryCount: _config.maxTryCount,
    );

    var total = await countFrom(0);
    // A pass with nothing to do says nothing at all: the engine wakes up
    // after every write, and most of those wake-ups find their work already
    // done by the one before.
    if (total == 0) return const IndexStats();
    onStart?.call();
    _events.emit(IndexingStarted(total));
    var countedAt = _clock();

    final failures = FailureReporter(
      events: _events,
      cap: _config.maxFailureEventsPerDrain,
    );
    final took = Stopwatch()..start();
    var stats = const IndexStats();
    var afterSeq = 0;
    var done = 0;

    while (shouldContinue()) {
      final batch = await _queue.takeDue(
        userId: userId,
        kinds: kinds,
        afterSeq: afterSeq,
        now: _clock(),
        maxTryCount: _config.maxTryCount,
        limit: _config.batchSize,
      );
      if (batch.isEmpty) {
        // Nothing is left behind the cursor, so the total is what was done.
        // It only differs when rows the count saw left the queue by another
        // way — a `clear()` of the shared rows, a delete from another
        // connection.
        if (done > 0 && done != total) {
          _events.emit(IndexingProgress(done, done));
        }
        break;
      }
      afterSeq = batch.last.seq;
      stats += await _indexBatch(batch, failures, attachment);
      done += batch.length;
      // A count reads every row that is left, so it is not taken per batch:
      // once the pass has done what it knew of, and otherwise at most once
      // per progressInterval. The first keeps the promise of the last event
      // of a pass, `done == total`; the second is how rows written while the
      // pass runs reach the total.
      if (done >= total ||
          _clock().difference(countedAt) >= _config.progressInterval) {
        total = done + await countFrom(afterSeq);
        countedAt = _clock();
      }
      _events.emit(IndexingProgress(done, total));
      if (done >= total || !shouldContinue()) break;
      // A backfill can be hundreds of batches; give whatever else is running
      // — a UI, the sync engine — its turn between them.
      await Future<void>.delayed(Duration.zero);
    }

    failures.finish();
    _events.emit(IndexingCompleted(stats, took.elapsed));
    return stats;
  }

  static bool _always() => true;

  Future<IndexStats> _indexBatch(
    List<SearchQueueRow> batch,
    FailureReporter reporter,
    Attachment attachment,
  ) async {
    final sources = await _readSources(batch);
    final failures = <_Failure>[];

    // 1. Build the documents. Nothing is written yet, so a callback that
    //    throws costs its own row an attempt and nothing else.
    final planned = <_Planned>[];
    final pendingContent = <PendingContent>[];
    for (final queued in batch) {
      try {
        if (sources.failures[(queued.kind, queued.userId)] case final read?) {
          // The whole table could not be read. Every row of it fails on its
          // own, so the rows of other kinds in this batch still get indexed.
          Error.throwWithStackTrace(read.error, read.stackTrace);
        }
        final binding = _bindings[queued.kind]!;
        final row = sources.rows[(queued.kind, queued.entityId, queued.userId)];
        final source = row == null ? null : binding.project(row);
        // No row, soft-deleted or filtered out: the document goes, and its
        // content callback is not run — there is nothing to run it for.
        final gone = source == null || !source.indexable;
        // A row already written in Pass 1 (`contentPending == true`) only owes
        // its content: skip redundant FTS5 / search_lookup re-writes unless it
        // disappeared or no longer declares a content callback.
        if (queued.contentPending && !gone && binding.hasContent) {
          pendingContent.add((row: queued, binding: binding, source: row!));
          continue;
        }
        planned.add((
          row: queued,
          document: gone ? null : _document(queued, source),
          pending: gone || !binding.hasContent
              ? null
              : (row: queued, binding: binding, source: row!),
        ));
      } catch (error) {
        failures.add((row: queued, error: error, stage: IndexStage.build));
      }
    }

    // 2. Write them: the whole batch as one statement batch, the queue rows
    //    acknowledged in the same transaction. When that fails — one write
    //    the database refused — nothing of it was written, and the batch is
    //    written again one document at a time, each in its own try/catch,
    //    so that the write is that row's failure and the rest commit.
    var indexed = 0;
    var removed = 0;
    final writtenContent = <PendingContent>[];
    if (planned.isNotEmpty) {
      try {
        (indexed, removed) = await _writeTogether(planned, writtenContent);
      } catch (_) {
        writtenContent.clear();
        (indexed, removed) = await _writeOneByOne(
          planned,
          writtenContent,
          failures,
        );
      }
    }
    pendingContent.addAll(writtenContent);

    // 3. Book the failures, outside the transaction that wrote the rest.
    if (failures.isNotEmpty) {
      await _queue.failAll(
        [for (final f in failures) (row: f.row, error: f.error)],
        now: _clock(),
        config: _config,
      );
      for (final failure in failures) {
        reporter.report(
          failure.row,
          failure.error,
          stage: failure.stage,
          willRetry: failure.row.tryCount + 1 < _config.maxTryCount,
          // Nothing here waits for the world outside: a document that cannot
          // be built or written is about this row.
          isEnvironmental: false,
        );
      }
    }

    // 4. Fetch what is not in the rows. Documents are already searchable by
    //    title, so this can take as long as it takes — `contentTimeout` a
    //    callback at most, and not a moment longer once the user is left.
    final content = pendingContent.isEmpty
        ? const IndexStats()
        : await _content.resolve(
            pendingContent,
            reporter,
            attachment: attachment,
          );

    return IndexStats(
          indexed: indexed,
          removed: removed,
          failed: failures.length,
        ) +
        content;
  }

  /// The batch as one statement batch for the documents and one for the
  /// queue rows, in one transaction. What it counted — or a throw, with
  /// nothing of it written.
  Future<(int indexed, int removed)> _writeTogether(
    List<_Planned> planned,
    List<PendingContent> pendingContent,
  ) async {
    final writes = <SearchWrite>[];
    final done = <SearchQueueRow>[];
    final owing = <SearchQueueRow>[];
    var indexed = 0;
    var removed = 0;
    for (final item in planned) {
      final document = item.document;
      if (document == null) {
        writes.add(
          SearchDelete(
            originalId: item.row.entityId,
            kind: item.row.kind,
            userId: item.row.userId,
          ),
        );
        done.add(item.row);
        removed++;
      } else {
        writes.add(SearchUpsert(document, keepContent: true));
        indexed++;
        if (item.pending == null) {
          done.add(item.row);
        } else {
          // The document is written and searchable; the row stays queued
          // until its content has been resolved too.
          owing.add(item.row);
          pendingContent.add(item.pending!);
        }
      }
    }
    await _transport.writeBatch(() async {
      await _transport.writeAll(writes);
      if (done.isNotEmpty) await _queue.ackAll(done);
      if (owing.isNotEmpty) await _queue.markContentPendingAll(owing);
    });
    return (indexed, removed);
  }

  /// The batch one document at a time, all in one transaction, each still
  /// on its own: a write that fails is that row's failure, and the batch
  /// commits.
  Future<(int indexed, int removed)> _writeOneByOne(
    List<_Planned> planned,
    List<PendingContent> pendingContent,
    List<_Failure> failures,
  ) async {
    var indexed = 0;
    var removed = 0;
    await _transport.writeBatch(() async {
      for (final item in planned) {
        try {
          final document = item.document;
          if (document == null) {
            await _transport.delete(
              originalId: item.row.entityId,
              kind: item.row.kind,
              userId: item.row.userId,
            );
            removed++;
            await _queue.ack(item.row);
          } else {
            await _transport.upsertText(document);
            indexed++;
            if (item.pending == null) {
              await _queue.ack(item.row);
            } else {
              await _queue.markContentPending(item.row);
              pendingContent.add(item.pending!);
            }
          }
        } catch (error) {
          failures.add((row: item.row, error: error, stage: IndexStage.write));
        }
      }
    });
    return (indexed, removed);
  }

  /// Reads the source rows of a batch: one query per `(kind, user)` group
  /// instead of one per document.
  Future<_Sources> _readSources(List<SearchQueueRow> batch) async {
    final groups = <(String, String), List<String>>{};
    for (final queued in batch) {
      groups
          .putIfAbsent((queued.kind, queued.userId), () => <String>[])
          .add(queued.entityId);
    }

    final rows = <(String, String, String), TypedResult>{};
    final failures =
        <(String, String), ({Object error, StackTrace stackTrace})>{};
    for (final group in groups.entries) {
      final (kind, userId) = group.key;
      final binding = _bindings[kind];
      if (binding == null) continue;
      try {
        final read = await binding.read(_db, ids: group.value, userId: userId);
        for (final row in read.entries) {
          rows[(kind, row.key, userId)] = row.value;
        }
      } catch (error, stackTrace) {
        failures[group.key] = (error: error, stackTrace: stackTrace);
      }
    }

    return (rows: rows, failures: failures);
  }

  SearchDocument _document(SearchQueueRow queued, SourceRow source) =>
      SearchDocument(
        originalId: queued.entityId,
        userId: queued.userId,
        kind: queued.kind,
        title: source.title ?? '',
        description: source.description ?? '',
        // The content pass fills this in; `upsertText` keeps whatever is
        // already indexed for the document.
        content: '',
        scope: source.scope,
        updatedAt: source.updatedAt,
      );
}

typedef _Sources = ({
  Map<(String, String, String), TypedResult> rows,
  Map<(String, String), ({Object error, StackTrace stackTrace})> failures,
});

/// A queue row with the document built for it — `null` when the row is
/// gone — and the content pass it still owes, if any.
typedef _Planned = ({
  SearchQueueRow row,
  SearchDocument? document,
  PendingContent? pending,
});

typedef _Failure = ({SearchQueueRow row, Object error, IndexStage stage});
