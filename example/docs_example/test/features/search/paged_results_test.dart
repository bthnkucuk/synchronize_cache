import 'package:docs_example/features/search/model/paged_results.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:search_engine/search_engine.dart';

/// `SearchQuery.limit` counts per kind, so a query that matches fifty
/// thousand rows answers with twenty of each. This is what turns those pages
/// into one list without losing what the first page said about the totals.
/// Ported from the earlier demo's `paged_results_test.dart`, with the page
/// count the search tab's `page=` is read against.
void main() {
  SearchHit hit(String kind, String id, {DateTime? at}) => SearchHit(
    kind: kind,
    id: id,
    userId: '',
    scope: null,
    updatedAt: at,
    title: [SearchSegment(id)],
    description: const [],
    snippet: const [],
  );

  SearchResults page(
    List<SearchGroup> groups, {
    int offset = 0,
    SearchSort sort = SearchSort.relevance,
    Duration took = const Duration(milliseconds: 3),
    bool tooShort = false,
  }) => SearchResults(
    query: SearchQuery(text: 'ça', sort: sort, limit: 2, offset: offset),
    groups: groups,
    took: took,
    tooShort: tooShort,
  );

  test('one page carries the totals and what it shows', () {
    final results = PagedResults(
      first: page([
        SearchGroup(
          kind: 'quotes',
          total: 25000,
          hits: [hit('quotes', 'q1'), hit('quotes', 'q2')],
        ),
      ]),
    );

    expect(results.total, 25000);
    expect(results.shown, 2);
    expect(results.hasMore, isTrue);
    expect(results.totalsByKind, {'quotes': 25000});
    expect(results.took, const Duration(milliseconds: 3));
  });

  test('a second page grows the list and keeps the totals', () {
    final first = PagedResults(
      first: page([
        SearchGroup(
          kind: 'quotes',
          total: 5,
          hits: [hit('quotes', 'q1'), hit('quotes', 'q2')],
        ),
        SearchGroup(
          kind: 'messages',
          total: 3,
          hits: [hit('messages', 'm1'), hit('messages', 'm2')],
        ),
      ]),
    );

    final grown = first.followedBy(
      page([
        SearchGroup(
          kind: 'quotes',
          total: 5,
          hits: [hit('quotes', 'q3'), hit('quotes', 'q4')],
        ),
        SearchGroup(kind: 'messages', total: 3, hits: [hit('messages', 'm3')]),
      ], offset: 2),
    );

    expect(grown.shown, 7);
    expect(
      [for (final h in grown.hits) h.id],
      ['q1', 'q2', 'q3', 'q4', 'm1', 'm2', 'm3'],
    );
    expect(grown.totalsByKind, {'quotes': 5, 'messages': 3});
    // Messages are all there now; quotes are not.
    expect(
      {for (final g in grown.groups) g.kind: g.hasMore},
      {'quotes': true, 'messages': false},
    );
    expect(grown.hasMore, isTrue);
  });

  test('the next page starts where the last one stopped', () {
    final results = PagedResults(
      first: page([
        SearchGroup(kind: 'quotes', total: 9, hits: [hit('quotes', 'q1')]),
      ]),
    );

    expect(results.nextQuery.offset, 2);
    expect(
      results
          .followedBy(
            page([
              SearchGroup(
                kind: 'quotes',
                total: 9,
                hits: [hit('quotes', 'q2')],
              ),
            ], offset: 2),
          )
          .nextQuery
          .offset,
      4,
    );
    expect(results.nextQuery.text, 'ça');
  });

  test('sorting by recency orders the pages across kinds', () {
    final first = PagedResults(
      first: page([
        SearchGroup(
          kind: 'quotes',
          total: 4,
          hits: [hit('quotes', 'old', at: DateTime.utc(2026))],
        ),
        SearchGroup(
          kind: 'messages',
          total: 4,
          hits: [hit('messages', 'newest', at: DateTime.utc(2026, 9))],
        ),
      ], sort: SearchSort.recency),
    );

    final grown = first.followedBy(
      page(
        [
          SearchGroup(
            kind: 'quotes',
            total: 4,
            hits: [hit('quotes', 'middle', at: DateTime.utc(2026, 5))],
          ),
        ],
        offset: 2,
        sort: SearchSort.recency,
      ),
    );

    expect([for (final h in grown.hits) h.id], ['newest', 'middle', 'old']);
  });

  test('what a screen reads on every frame is built once per result', () {
    final results =
        PagedResults(
          first: page([
            SearchGroup(kind: 'quotes', total: 5, hits: [hit('quotes', 'q1')]),
            SearchGroup(
              kind: 'messages',
              total: 3,
              hits: [hit('messages', 'm1', at: DateTime.utc(2026, 9))],
            ),
          ], sort: SearchSort.recency),
        ).followedBy(
          page(
            [
              SearchGroup(
                kind: 'quotes',
                total: 5,
                hits: [hit('quotes', 'q2', at: DateTime.utc(2026, 5))],
              ),
            ],
            offset: 2,
            sort: SearchSort.recency,
          ),
        );

    // The same list both times: nothing was merged or sorted again.
    expect(results.groups, same(results.groups));
    expect(results.hits, same(results.hits));
    expect(results.shown, 3);
  });

  test('the lists it hands out cannot be changed behind its back', () {
    final results = PagedResults(
      first: page([
        SearchGroup(kind: 'quotes', total: 1, hits: [hit('quotes', 'q1')]),
      ]),
    );

    // They are shared by every reader now, so one reader must not be able to
    // change what the next one sees.
    expect(() => results.hits.add(hit('quotes', 'q2')), throwsUnsupportedError);
    expect(results.groups.clear, throwsUnsupportedError);
  });

  test('a result with nothing in it says so and asks for nothing', () {
    final results = PagedResults(first: page(const []));

    expect(results.isEmpty, isTrue);
    expect(results.hasMore, isFalse);
    expect(results.shown, 0);
  });

  test('"too short to run" is carried through from the page', () {
    expect(
      PagedResults(first: page(const [], tooShort: true)).tooShort,
      isTrue,
    );
  });

  test('it counts its pages: the first, and one per page after it', () {
    final first = PagedResults(
      first: page([
        SearchGroup(kind: 'quotes', total: 9, hits: [hit('quotes', 'q1')]),
      ]),
    );
    expect(first.pages, 1);
    final grown = first.followedBy(
      page([
        SearchGroup(kind: 'quotes', total: 9, hits: [hit('quotes', 'q2')]),
      ], offset: 2),
    );
    expect(grown.pages, 2);
    expect(grown.first, same(first.first));
  });
}
