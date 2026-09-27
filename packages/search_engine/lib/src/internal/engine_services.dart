import 'dart:async';

import 'package:drift/drift.dart';
import 'package:meta/meta.dart';
import 'package:search_engine/src/config.dart';
import 'package:search_engine/src/internal/source_binding.dart';
import 'package:search_engine/src/search_events.dart';
import 'package:search_engine/src/services/backfill_service.dart';
import 'package:search_engine/src/services/content_service.dart';
import 'package:search_engine/src/services/index_service.dart';
import 'package:search_engine/src/services/index_state_service.dart';
import 'package:search_engine/src/services/search_queue_service.dart';
import 'package:search_engine/src/services/search_state_service.dart';
import 'package:search_engine/src/services/search_trigger_service.dart';
import 'package:search_engine/src/services/stuck_documents_service.dart';
import 'package:search_engine/src/transport/search_transport.dart';

/// The parts an engine is made of, wired together in one place so the engine
/// itself is about what it does rather than about who it is built from.
@internal
final class SearchServices {
  factory SearchServices({
    required GeneratedDatabase db,
    required SearchTransport transport,
    required SearchConfig config,
    required Map<String, SourceBinding> bindings,
    required StreamController<SearchEvent> events,
    required void Function(RebuildStarted) onRebuild,
    required DateTime Function() clock,
  }) {
    final queue = SearchQueueService(db);
    final state = SearchStateService(db);
    final content = ContentService(
      queue: queue,
      transport: transport,
      config: config,
      clock: clock,
    );
    return SearchServices._(
      queue: queue,
      state: state,
      indexState: IndexStateService(db, throttle: config.watchThrottle),
      triggers: SearchTriggerService(db),
      index: IndexService(
        db: db,
        events: events,
        queue: queue,
        content: content,
        transport: transport,
        config: config,
        bindings: bindings,
        clock: clock,
      ),
      backfill: BackfillService(
        queue: queue,
        state: state,
        transport: transport,
        config: config,
        bindings: bindings,
        events: events,
        onRebuild: onRebuild,
        clock: clock,
      ),
      stuck: StuckDocumentsService(db: db, config: config),
    );
  }

  SearchServices._({
    required this.queue,
    required this.state,
    required this.indexState,
    required this.triggers,
    required this.index,
    required this.backfill,
    required this.stuck,
  });

  /// The durable queue.
  final SearchQueueService queue;

  /// What the engine remembers per (user, kind).
  final SearchStateService state;

  /// The numbers of a status line: documents, queued, stuck.
  final IndexStateService indexState;

  /// The SQLite triggers that fill the queue.
  final SearchTriggerService triggers;

  /// The pass that turns queued rows into documents.
  final IndexService index;

  /// Queueing whole tables: first start, a new index version, `rebuild()`.
  final BackfillService backfill;

  /// What an app can do about documents that gave up.
  final StuckDocumentsService stuck;
}
