import 'package:drift/drift.dart';
import 'package:meta/meta.dart';
import 'package:search_engine/src/config.dart';
import 'package:search_engine/src/internal/search_schema.dart';
import 'package:search_engine/src/internal/source_binding.dart';
import 'package:search_engine/src/search_events.dart';
import 'package:search_engine/src/services/search_queue_service.dart';
import 'package:search_engine/src/tables/search_state.dart';
import 'package:search_engine/src/tables/search_state.drift.dart';
import 'package:search_engine/src/transport/search_transport.dart';

/// Everything that queues whole tables at once: the backfill of a user that
/// signs in for the first time, a bumped `indexVersion`, `rebuild()`, and the
/// wipe a sign-out asks for.
@internal
final class BackfillService({
  required final GeneratedDatabase _db,
  required final SearchQueueService _queue,
  required final SearchTransport _transport,
  required final SearchConfig _config,
  required final Map<String, SourceBinding> _bindings,
  required final void Function(SearchEvent) _emit,

  /// Told about every rebuild as it starts, so the engine can answer what
  /// the last one was to an app that was not listening yet.
  required final void Function(RebuildStarted) _onRebuild,
  required final DateTime Function() _clock,
}) {
  late final TableInfo<SearchState, SearchStateRow> _state = searchStateTable(
    _db,
  );

  void _announce(RebuildStarted event) {
    _onRebuild(event);
    _emit(event);
  }

  /// Queues the rows of every kind that has to be written again for this
  /// user: one that was never indexed, one whose [SearchConfig.indexVersion]
  /// changed, and the [stale] ones the transport asked for — a rebuild that
  /// was interrupted, or tables an older version of this package wrote.
  ///
  /// Everything but a first start is built beside the live index and swapped
  /// in once every row of it has been tried, so a kind never answers with
  /// nothing — or with half of what it had — while it is rebuilt. Other
  /// users' documents live in tables of their own and are not touched.
  /// [storageRebuilt] says that the package's own tables were just created
  /// again, so every kind starts from nothing however long the app has been
  /// installed — what the app hears is why, not "first start".
  Future<void> ensureUpToDate(
    String userId, {
    Set<String> stale = const {},
    bool storageRebuilt = false,
  }) async {
    final now = _clock();

    final knownStates = <(String, String), SearchStateRow>{};
    final existingStates = await (_db.select(
      _state,
    )..where((t) => t.userId.isIn({userId, ''}))).get();
    for (final state in existingStates) {
      if (_bindings.containsKey(state.kind)) {
        knownStates[(state.userId, state.kind)] = state;
        continue;
      }
      await _transport.deleteKind(userId: state.userId, kind: state.kind);
      await _queue.forgetKind(userId: state.userId, kind: state.kind);
      await (_db.delete(_state)..where(
            (t) => t.userId.equals(state.userId) & t.kind.equals(state.kind),
          ))
          .go();
    }

    final reasons = <RebuildReason, Set<String>>{};
    for (final binding in _bindings.values) {
      final scope = binding.userScope(userId);
      final state = knownStates[(scope, binding.kind)];
      // Nothing of this kind is indexed: no state for this user, and a table
      // the transport did not report as holding anything of an older shape.
      final empty = state == null && !stale.contains(binding.kind);
      final reason = switch (state) {
        _ when stale.contains(binding.kind) => RebuildReason.storageVersion,
        null =>
          storageRebuilt
              ? RebuildReason.storageVersion
              : RebuildReason.firstStart,
        final row when row.indexVersion != _config.indexVersion =>
          RebuildReason.indexVersion,
        _ => null,
      };
      if (reason == null) continue;
      reasons.putIfAbsent(reason, () => {}).add(binding.kind);
      // An empty table has no hole to avoid and nothing to swap.
      await _queueKind(binding, userId: userId, now: now, beside: !empty);
    }

    for (final MapEntry(key: reason, value: kinds) in reasons.entries) {
      _announce(RebuildStarted(kinds, reason, at: now));
    }
  }

  /// Builds the documents of [kinds] (all of them when `null`) again, beside
  /// the ones that are being searched.
  Future<void> rebuild({required String userId, Set<String>? kinds}) async {
    final now = _clock();
    final bindings = [
      for (final binding in _bindings.values)
        if (kinds == null || kinds.contains(binding.kind)) binding,
    ];
    _announce(
      RebuildStarted(
        {for (final binding in bindings) binding.kind},
        RebuildReason.manual,
        at: now,
      ),
    );

    for (final binding in bindings) {
      await _queueKind(binding, userId: userId, now: now, beside: true);
    }
  }

  /// Removes everything that belongs to [userId]: documents, queued rows and
  /// what the engine remembers about them.
  Future<void> clear(String userId) async {
    await _transport.deleteUser(userId: userId);
    await _queue.forgetUser(userId);
    await (_db.delete(_state)..where((t) => t.userId.equals(userId))).go();
  }

  /// Queues every row of [binding] for [userId], starting a new generation
  /// beside the live table when [beside] is `true`, and records the current
  /// `indexVersion`.
  Future<void> _queueKind(
    SourceBinding binding, {
    required String userId,
    required DateTime now,
    required bool beside,
  }) async {
    final scope = binding.userScope(userId);
    if (beside) {
      for (final rebuildScope in binding.userScopes(userId)) {
        await _transport.beginRebuild(binding.kind, userId: rebuildScope);
      }
    }
    await _queue.enqueueAll(binding: binding, userId: scope, now: now);
    await _db
        .into(_state)
        .insertOnConflictUpdate(
          SearchStateCompanion.insert(
            userId: scope,
            kind: binding.kind,
            indexVersion: _config.indexVersion,
            backfilledAtMs: now.toUtc().millisecondsSinceEpoch,
          ),
        );
  }
}
