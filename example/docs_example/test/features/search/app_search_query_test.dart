import 'package:docs_example/features/search/model/app_search_query.dart';
import 'package:docs_example/features/search/model/search_kind.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:search_engine/search_engine.dart';

/// The demo's search as a URL says it — `/app/search?q=&kinds=&scopes=&
/// sort=&page=` — read and written back, the defaults left out, and what a
/// tap on a chip does to it.
void main() {
  AppSearchQuery read(String query) => AppSearchQuery.fromQueries(
    Uri.parse('/app/search?$query').queryParameters,
  );

  group('read from the URL', () {
    test('nothing in the URL is the default search: every kind, the best '
        'match first, the first page', () {
      final search = read('');
      expect(search.text, '');
      expect(search.kinds, isNull);
      expect(search.scopes, isEmpty);
      expect(search.sort, SearchSort.relevance);
      expect(search.page, 1);
      expect(search.reachesScopes, isTrue);
    });

    test('every part is read', () {
      final search = read(
        'q=harbour&kinds=notes,todos&scopes=destek&sort=recency&page=3',
      );
      expect(search.text, 'harbour');
      expect(search.kinds, {'todos', 'notes'});
      expect(search.scopes, {'destek'});
      expect(search.sort, SearchSort.recency);
      expect(search.page, 3);
    });

    test('what it cannot read is the default: a kind nobody indexes, an '
        'order it does not know, a page that is no page', () {
      expect(read('kinds=pets').kinds, isNull);
      expect(read('kinds=pets,quotes').kinds, {'quotes'});
      expect(read('kinds=,').kinds, isNull);
      expect(read('sort=alphabetical').sort, SearchSort.relevance);
      expect(read('page=0').page, 1);
      expect(read('page=-4').page, 1);
      expect(read('page=two').page, 1);
      expect(read('scopes=%20,destek,').scopes, {'destek'});
    });
  });

  group('written to the URL', () {
    test('the defaults are left out, so a URL says only what is not '
        'obvious', () {
      expect(const AppSearchQuery().applyToQueries(const {}), isEmpty);
      expect(
        const AppSearchQuery(
          text: 'sunucu',
          kinds: {'messages', 'todos'},
          scopes: {'genel', 'destek'},
          sort: SearchSort.recency,
          page: 2,
        ).applyToQueries(const {}),
        {
          'q': 'sunucu',
          // In the chips' order, and the channels sorted: one search, one
          // URL.
          'kinds': 'todos,messages',
          'scopes': 'destek,genel',
          'sort': 'recency',
          'page': '2',
        },
      );
    });

    test('a key it does not know — the sticky ?device= — stays where it '
        'was, and its own keys are replaced', () {
      expect(
        const AppSearchQuery(text: 'b')
            .applyToQueries(const {'device': 'B', 'q': 'a', 'page': '4'}),
        {'device': 'B', 'q': 'b'},
      );
    });

    test('what is written reads back to the same search', () {
      const search = AppSearchQuery(
        text: '#kahve istiyor',
        kinds: {'quotes', 'messages'},
        scopes: {'random'},
        sort: SearchSort.recency,
        page: 5,
      );
      final url = Uri(
        path: '/app/search',
        queryParameters: search.applyToQueries(const {}),
      );
      expect(
        AppSearchQuery.fromQueries(Uri.parse('$url').queryParameters),
        search,
      );
    });
  });

  group('changed', () {
    test('a new question starts from the first page; the same one keeps '
        'its page', () {
      const search = AppSearchQuery(text: 'lantern', page: 3);
      expect(search.copyWith(text: 'lanterns').page, 1);
      expect(search.copyWith(sort: SearchSort.recency).page, 1);
      expect(search.copyWith(kinds: {'quotes'}).page, 1);
      expect(search.copyWith(text: 'lantern').page, 3);
      expect(search.copyWith(page: 4).page, 4);
    });

    test('a kind\'s chip adds the kind or takes it out; all of them, or '
        'none, is no filter at all', () {
      var search = const AppSearchQuery();
      search = search.toggleKind('todos');
      expect(search.kinds, {'todos'});
      search = search.toggleKind('notes');
      expect(search.kinds, {'todos', 'notes'});
      search = search.toggleKind('todos');
      expect(search.kinds, {'notes'});
      expect(search.toggleKind('notes').kinds, isNull);

      for (final kind in ['articles', 'quotes', 'messages']) {
        search = search.toggleKind(kind);
      }
      expect(search.kinds, {'notes', 'articles', 'quotes', 'messages'});
      expect(search.toggleKind('todos').kinds, isNull);
    });

    test('kinds without channels drop the picked channels: a channel '
        'nobody can see must not keep filtering', () {
      const search = AppSearchQuery(scopes: {'random'});
      expect(search.toggleKind('todos').scopes, isEmpty);
      expect(search.toggleKind('messages').scopes, {'random'});
      expect(const AppSearchQuery(kinds: {'todos'}).reachesScopes, isFalse);
    });

    test('a channel\'s chip picks it or unpicks it', () {
      final search = const AppSearchQuery().toggleScope('destek');
      expect(search.scopes, {'destek'});
      expect(search.toggleScope('genel').scopes, {'destek', 'genel'});
      expect(search.toggleScope('destek').scopes, isEmpty);
    });
  });

  test('the chips offer the kinds the URL knows, in the same order', () {
    expect(
      [for (final kind in SearchKind.values) kind.id],
      [...AppSearchQuery.allKinds],
    );
    expect(SearchKind.labelOf('quotes'), 'Quotes');
    expect(SearchKind.labelOf('pets'), 'pets');
  });
}
