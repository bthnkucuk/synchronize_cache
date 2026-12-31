import 'dart:async';

import 'package:search_engine/src/models/search_query.dart';
import 'package:search_engine/src/models/search_results.dart';
import 'package:search_engine/src/models/search_write.dart';

/// Backend-agnostic contract for the search index. The mirror of
/// `TransportAdapter` in `offline_first_sync_drift`: lets the engine talk to
/// a swappable backend (SQLite FTS5 today, a server-side index tomorrow)
/// without leaking implementation details.
///
/// The default implementation is `DriftFtsSearchTransport`, which the engine
/// builds when no transport is passed. The write side takes the engine's
/// internal write model, which this package does not export: documents are
/// the engine's to build, and a backend of another kind is written inside
/// this package, next to the model it depends on.
abstract interface class const SearchTransport() {
  /// Makes the backend ready for exactly these [kinds] and returns the ones
  /// [userId] has to write again — a rebuild of theirs that was interrupted,
  /// or an index the package wrote in an older layout.
  ///
  /// Called by `start()`, before anything is indexed.
  Future<Set<String>> prepare(Set<String> kinds, {required String userId});

  /// Apply all of [writes] — one batch of a pass, or a single write during
  /// per-row fallback — as one unit: a backend that can send a batch in one
  /// round trip does. On a device that round trip is the dominant cost of
  /// indexing — not SQLite, but the message to the isolate or worker that
  /// runs it, once per statement.
  ///
  /// All or nothing: throws when any of them failed, with none of them
  /// applied. The engine then writes them one at a time via single-element
  /// [writeAll] calls to isolate the failing row, so a backend that cannot
  /// batch may simply loop over [writes] here.
  Future<void> writeAll(List<SearchWrite> writes);

  /// Remove every document of [userId] that belongs to [kind].
  Future<void> deleteKind({required String userId, required String kind});

  /// Remove every document of [userId], whatever kind it is — a sign-out
  /// that wipes the account, or the hand-off from an anonymous user to a
  /// real one. Other users, and the shared documents stored without a user,
  /// stay. Cheap: a user's documents are tables of their own, which go.
  Future<void> deleteUser({required String userId});

  /// Start writing [userId]'s documents of [kind] somewhere new while the
  /// old ones keep answering searches — all of them, until [finishRebuild]
  /// swaps the two. Nobody else's documents are touched.
  ///
  /// A backend that cannot do this should make [beginRebuild] throw
  /// everything of that kind and user away instead — a hole in the results
  /// is the price, and the engine fills it as fast as it can.
  Future<void> beginRebuild(String kind, {required String userId});

  /// See [beginRebuild]. Must be atomic: a search sees all of the old
  /// documents or all of the new ones.
  Future<void> finishRebuild(String kind, {required String userId});

  /// Whether a rebuild of [kind] for [userId] is under way.
  bool isRebuilding(String kind, {required String userId});

  /// Run [writes] — the writes of one whole batch — as a single unit of
  /// work. A backend with transactions should use one: a first sync writes
  /// tens of thousands of documents, and one transaction per document costs
  /// more than the documents do.
  Future<void> writeBatch(Future<void> Function() writes);

  /// Keep the index [userId] searches in shape, without blocking: called
  /// after every pass, so a backend merges what a pass left in pieces and
  /// does nothing for a table that is fine.
  Future<void> merge(Iterable<String> kinds, {required String userId});

  /// Says when the index of any of [kinds] changed — what a `watch` re-runs
  /// on, and the only thing: the end of a pass re-runs a watched search only
  /// when a change of its kinds was held back during the pass. A backend
  /// that returns an empty stream gets a `watch` that answers once and is
  /// not run again by itself.
  Stream<void> changes(List<String> kinds);

  /// Make searches as fast as they get, at the price of blocking writes
  /// while it runs.
  Future<void> optimize(Iterable<String> kinds);

  /// Check what [userId] searches of [kinds] — their own documents and the
  /// shared ones — and return the kinds that are damaged.
  Future<Set<String>> verify(Iterable<String> kinds, {required String userId});

  /// Runs [query] over [kinds], in that order, for [userId].
  ///
  /// The order is the one the tables were registered in: it decides the
  /// order of the groups in the results.
  Future<SearchResults> search(
    SearchQuery query, {
    required String userId,
    required List<String> kinds,
  });
}
