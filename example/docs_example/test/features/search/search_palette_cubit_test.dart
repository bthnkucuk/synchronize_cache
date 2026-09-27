import 'package:docs_example/features/search/cubit/search_palette_cubit.dart';
import 'package:docs_example/features/search/model/docs_search_query.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:search_engine/search_engine.dart';

/// The palette's field and keyboard without a palette: typing writes the
/// URL once the typing pauses, the URL changing by itself puts the field in
/// step, and the arrows move the active answer within the answers there
/// are.
void main() {
  late ValueNotifier<Map<String, String>> queries;
  late List<DocsSearchQuery> written;
  late SearchPaletteCubit palette;

  setUp(() {
    queries = ValueNotifier(const {'q': 'cursor'});
    written = [];
    palette = SearchPaletteCubit(
      queries: queries,
      write: (next) {
        written.add(next);
        queries.value = next.applyToQueries(queries.value);
      },
      debounce: const Duration(milliseconds: 60),
    );
  });
  tearDown(() => palette.close());

  test('it opens with the search in the URL selected, so typing replaces '
      'it', () {
    expect(palette.controller.text, 'cursor');
    expect(palette.controller.selection.start, 0);
    expect(palette.controller.selection.end, 'cursor'.length);
  });

  test('typing writes the URL once, when the typing pauses', () async {
    palette
      ..typed('o')
      ..typed('ou')
      ..typed('out');
    expect(written, isEmpty);
    await Future<void>.delayed(const Duration(milliseconds: 100));
    expect(written, [const DocsSearchQuery(text: 'out')]);
  });

  test('the URL changing by itself — back or forward — puts the field in '
      'step, and drops what was being typed', () async {
    palette.typed('curs');
    queries.value = const {'q': 'outbox', 'sort': 'recency'};
    expect(palette.controller.text, 'outbox');
    await Future<void>.delayed(const Duration(milliseconds: 100));
    expect(written, isEmpty);
  });

  test('an order chip writes the order with what is typed', () {
    palette.controller.text = 'outb';
    palette.sortBy(SearchSort.recency);
    expect(written, [
      const DocsSearchQuery(text: 'outb', sort: SearchSort.recency),
    ]);
  });

  test('the arrows stay within the answers, and after the answers became '
      'fewer they move from the last one', () {
    palette.move(1, count: 3);
    palette.move(1, count: 3);
    palette.move(1, count: 3);
    expect(palette.value, 2);
    palette.move(-5, count: 3);
    expect(palette.value, 0);
    palette.move(1, count: 0);
    expect(palette.value, 0);

    palette.activate(7);
    palette.move(-1, count: 3);
    expect(palette.value, 1);
  });

  test('typing makes the first answer the active one', () {
    palette.activate(2);
    palette.typed('x');
    expect(palette.value, 0);
  });
}
