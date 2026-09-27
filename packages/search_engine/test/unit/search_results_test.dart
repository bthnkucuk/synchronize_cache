// What a search hands back — and what a list view reads from it on every
// build. The values of real searches are covered in `engine/query_test.dart`
// ("one group per kind, in registration order, with its total", the ranking
// group, "recency puts the newest first whatever matched").
import 'package:search_engine/search_engine.dart';
import 'package:test/test.dart';

SearchHit hit(String kind, String id, {DateTime? updatedAt}) => SearchHit(
  kind: kind,
  id: id,
  userId: 'u1',
  scope: null,
  updatedAt: updatedAt,
  title: [SearchSegment(id)],
  description: const [],
  snippet: const [],
);

/// Two kinds whose hits are out of date order on purpose, so the order of
/// `hits` tells the two sorts apart.
SearchResults resultsOf({SearchSort sort = SearchSort.relevance}) =>
    SearchResults(
      query: SearchQuery(text: 'foxes', sort: sort),
      groups: [
        SearchGroup(
          kind: 'notes',
          total: 5,
          hits: [
            hit('notes', 'n2020', updatedAt: DateTime.utc(2020)),
            hit('notes', 'undated'),
            hit('notes', 'n2026', updatedAt: DateTime.utc(2026)),
          ],
        ),
        SearchGroup(
          kind: 'tags',
          total: 3,
          hits: [hit('tags', 't2024', updatedAt: DateTime.utc(2024))],
        ),
      ],
      took: const Duration(milliseconds: 3),
    );

List<String> idsOf(List<SearchHit> hits) => [for (final hit in hits) hit.id];

void main() {
  group('what a list reads on every build is worked out once', () {
    for (final sort in SearchSort.values) {
      test('hits is the same list on every read (${sort.name})', () {
        final results = resultsOf(sort: sort);

        expect(results.hits, same(results.hits));
      });
    }

    test('totalsByKind is the same map on every read', () {
      final results = resultsOf();

      expect(results.totalsByKind, same(results.totalsByKind));
    });
  });

  group('whoever reads the results cannot change them', () {
    test('hits cannot be added to or reordered', () {
      final results = resultsOf();

      expect(
        () => results.hits.add(hit('notes', 'extra')),
        throwsUnsupportedError,
      );
      expect(
        () => results.hits.sort((a, b) => a.id.compareTo(b.id)),
        throwsUnsupportedError,
      );
    });

    test('totalsByKind cannot be written to', () {
      final results = resultsOf();

      expect(() => results.totalsByKind['tags'] = 0, throwsUnsupportedError);
    });
  });

  group('the views say what the groups say', () {
    test('relevance lists the hits kind by kind, in group order', () {
      expect(
        idsOf(resultsOf().hits),
        equals(['n2020', 'undated', 'n2026', 't2024']),
      );
    });

    test('recency lists the newest hit of any kind first, undated last', () {
      expect(
        idsOf(resultsOf(sort: SearchSort.recency).hits),
        equals(['n2026', 't2024', 'n2020', 'undated']),
      );
    });

    test('the totals are the matches of each kind, not the page', () {
      final results = resultsOf();

      expect(results.totalsByKind, equals({'notes': 5, 'tags': 3}));
      expect(results.total, equals(8));
    });
  });
}
