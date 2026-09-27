import 'package:drift/drift.dart';
import 'package:meta/meta.dart';
import 'package:search_engine/src/internal/source_binding.dart';
import 'package:search_engine/src/models/search_results.dart';

/// Finds the rows behind a page of hits.
///
/// A hit carries the id of the row it was built from, and a search answers a
/// page at a time, so the rows behind one come back in one query per kind —
/// never one per hit, which is what a list view would otherwise do while it
/// scrolls.
@internal
final class RowReader {
  const RowReader({required this.db, required this.bindings});

  final GeneratedDatabase db;
  final Map<String, SourceBinding> bindings;

  /// The rows behind [hits], by hit. A row that is gone — deleted since the
  /// search ran — is simply not in the answer, and neither is a hit whose
  /// kind holds something other than [Row].
  Future<Map<SearchHit, Row>> rowsOf<Row>(Iterable<SearchHit> hits) async {
    final byOwner = <(String kind, String userId), List<SearchHit>>{};
    for (final hit in hits) {
      byOwner.putIfAbsent((hit.kind, hit.userId), () => []).add(hit);
    }

    final rows = <SearchHit, Row>{};
    for (final MapEntry(key: (kind, userId), value: group) in byOwner.entries) {
      final binding = bindings[kind];
      if (binding == null) continue;
      final byId = await binding.rowsById(
        db,
        ids: [for (final hit in group) hit.id],
        userId: userId,
      );
      for (final hit in group) {
        if (byId[hit.id] case final Row row) rows[hit] = row;
      }
    }
    return rows;
  }
}
