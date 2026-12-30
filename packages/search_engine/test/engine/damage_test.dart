import 'package:search_engine/search_engine.dart';
import 'package:test/test.dart';

import '../support/harness.dart';
import '../support/test_database.dart';

/// What corruption looks like from the outside, and what QA N1's Search lab
/// did to every user of the scratch database: the shadow table that holds
/// a table's postings, emptied behind SQLite's back.
Future<void> _damage(TestDatabase db, String table) =>
    db.customStatement('DELETE FROM ${table}_data');

/// u1's notes table, generation 0 (`u` and the user id in hex).
const _u1Notes = 'global_search__notes__u7531__g0';

void main() {
  late TestDatabase db;

  setUp(() {
    db = openDatabase();
  });

  /// An engine over notes and tags with u1's notes and the shared tags
  /// indexed.
  Future<SearchEngine<TestDatabase>> indexed() async {
    final search = engineFor(db, tables: [db.notes, db.tags]);
    await search.start(userId: 'u1');
    await putNote(db, id: 'n1', title: 'a note about foxes');
    await putTag(db, id: 't1', label: 'a tag about foxes');
    await search.indexNow();
    return search;
  }

  group("another user's damaged table (QA N1)", () {
    test('does not stop this user: start, clear, a pass, a search, a '
        'rebuild and optimize all work', () async {
      final search = await indexed();
      await _damage(db, _u1Notes);

      // Every one of these used to throw `fts5: corruption found reading
      // blob 10 from table "…u7531__g0"`: `start()` and `clear()` wrote a
      // setting into every user's table.
      await search.clear(userId: '');
      await search.clear(userId: 'u2');
      await search.start(userId: 'u2');
      await putNote(db, id: 'n2', userId: 'u2', title: 'u2 writes on foxes');
      final pass = await search.indexNow();
      final found = await search.search(const SearchQuery(text: 'foxes'));
      await search.rebuild();
      await search.optimize();

      // u2's note, and the shared tag the clear of `''` took away.
      expect(pass.indexed, 2);
      expect(found.failedKinds, isEmpty);
      expect(found.hits.map((hit) => hit.id), unorderedEquals(['n2', 't1']));
      expect(await hits(search, 'foxes'), unorderedEquals(['n2', 't1']));
    });

    test('is still damaged for its user, who gets it built again', () async {
      final search = await indexed();
      await search.start(userId: 'u2');
      await _damage(db, _u1Notes);

      // u1 signs in again: the start works (it threw), the first search
      // names the kind, and the pass it wakes builds it again.
      await search.start(userId: 'u1');
      final during = await search.search(const SearchQuery(text: 'foxes'));
      await search.indexNow();
      final after = await search.search(const SearchQuery(text: 'foxes'));

      expect(during.failedKinds.keys, ['notes']);
      expect(during.hits.map((hit) => hit.id), ['t1']);
      expect(after.failedKinds, isEmpty);
      expect(after.hits.map((hit) => hit.id), unorderedEquals(['n1', 't1']));
    });
  });

  group('a damaged table of the signed-in user', () {
    test('is built again by rebuild(), without verify()', () async {
      final search = await indexed();
      await _damage(db, _u1Notes);

      await search.rebuild(kinds: const {'notes'});
      final results = await search.search(const SearchQuery(text: 'foxes'));

      expect(results.failedKinds, isEmpty);
      expect(results.hits.map((hit) => hit.id), unorderedEquals(['n1', 't1']));
      expect(await documentTables(db), isNot(contains(_u1Notes)));
    });

    test('damaged again after its repair, is repaired again', () async {
      final search = await indexed();
      final events = recordEvents(search);

      for (final table in [_u1Notes, 'global_search__notes__u7531__g1']) {
        await _damage(db, table);
        final during = await search.search(const SearchQuery(text: 'foxes'));
        await search.indexNow();
        final after = await search.search(const SearchQuery(text: 'foxes'));
        expect(during.failedKinds.keys, ['notes'], reason: table);
        expect(after.failedKinds, isEmpty, reason: 'repaired: $table');
      }
      await pumpEventQueue();
      expect(
        events.whereType<IndexingErrorEvent>().map((event) => event.kind),
        ['notes', 'notes'],
        reason:
            'the second damage is news: it used to be neither reported '
            'nor repaired until the next start',
      );
    });

    test('a damaged shared table of a user-scoped kind is repaired by '
        'verify()', () async {
      final search = engineFor(db, tables: [db.notes]);
      await search.start(userId: 'u1');
      await putNote(db, id: 'shared-1', userId: '', title: 'shared alpaca');
      await putNote(db, id: 'u1-1', userId: 'u1', title: 'private alpaca');
      await search.indexNow();
      expect(
        await hits(search, 'alpaca'),
        unorderedEquals(['shared-1', 'u1-1']),
      );

      await _damage(db, 'global_search__notes__shared__g0');

      expect(await search.verify(), equals({'notes'}));
      final after = await search.search(const SearchQuery(text: 'alpaca'));
      expect(after.failedKinds, isEmpty);
      expect(
        after.hits.map((h) => h.id),
        unorderedEquals(['shared-1', 'u1-1']),
      );
      expect(await search.verify(), isEmpty);
    });

    test(
      'search() noticing damage followed by verify() rebuilds only once',
      () async {
        final search = await indexed();
        final events = recordEvents(search);
        await _damage(db, _u1Notes);

        final during = await search.search(const SearchQuery(text: 'foxes'));
        expect(during.failedKinds.keys, ['notes']);

        expect(await search.verify(), equals({'notes'}));
        await pumpEventQueue();

        expect(
          events.whereType<RebuildStarted>().toList(),
          hasLength(1),
          reason:
              'verify() clears repairsDue for the rebuilt kind so the same '
              'drain pass does not trigger a second rebuild',
        );
        final after = await search.search(const SearchQuery(text: 'foxes'));
        expect(after.failedKinds, isEmpty);
        expect(after.hits.map((h) => h.id), unorderedEquals(['n1', 't1']));
      },
    );
  });

  group('simulateDamage', () {
    test('makes the kind look damaged to searches, the report and the '
        'repair — and touches no table', () async {
      final search = await indexed();
      final events = recordEvents(search);
      final tables = await documentTables(db);

      search.simulateDamage('notes');
      final during = await search.search(const SearchQuery(text: 'foxes'));
      final again = await search.search(const SearchQuery(text: 'foxes'));
      final tagsOnly = await search.search(
        const SearchQuery(text: 'foxes', kinds: {'tags'}),
      );
      final pass = await search.indexNow();
      final after = await search.search(const SearchQuery(text: 'foxes'));
      await pumpEventQueue();

      expect(tables, contains(_u1Notes));
      expect(during.failedKinds.keys, ['notes']);
      expect(during.failedKinds['notes'], isA<SimulatedIndexDamage>());
      expect(during.hits.map((hit) => hit.id), ['t1']);
      expect(again.failedKinds.keys, ['notes'], reason: 'until it is repaired');
      expect(tagsOnly.failedKinds, isEmpty, reason: 'a search without notes');
      final reported = events.whereType<IndexingErrorEvent>().toList();
      expect(reported, hasLength(1), reason: 'once, as a real damage is');
      expect(reported.single.kind, 'notes');
      expect(events.whereType<RebuildStarted>().single.kinds, {
        'notes',
      }, reason: 'the pass built it again, as it does a damaged table');
      expect(pass.indexed, greaterThanOrEqualTo(1));
      expect(after.failedKinds, isEmpty);
      expect(after.hits.map((hit) => hit.id), unorderedEquals(['n1', 't1']));
    });

    test('is one user\'s: another user signed in searches as usual', () async {
      final search = await indexed();
      search.simulateDamage('notes');

      await search.start(userId: 'u2');
      await putNote(db, id: 'n2', userId: 'u2', title: 'u2 writes on foxes');
      await search.indexNow();
      final theirs = await search.search(const SearchQuery(text: 'foxes'));
      await search.start(userId: 'u1');
      final mine = await search.search(const SearchQuery(text: 'foxes'));

      expect(theirs.failedKinds, isEmpty);
      expect(mine.failedKinds.keys, ['notes'], reason: 'still u1\'s');
    });

    test('verify() reports the kind and builds it again', () async {
      final search = await indexed();
      search.simulateDamage('notes');

      final broken = await search.verify();
      final after = await search.search(const SearchQuery(text: 'foxes'));

      expect(broken, {'notes'});
      expect(after.failedKinds, isEmpty);
      expect(await search.verify(), isEmpty, reason: 'the simulation is over');
    });

    test('rebuild() clears simulatedDamage without verify()', () async {
      final search = await indexed();
      search.simulateDamage('notes');

      await search.rebuild(kinds: const {'notes'});

      final after = await search.search(const SearchQuery(text: 'foxes'));
      expect(after.failedKinds, isEmpty);
      expect(after.hits.map((h) => h.id), unorderedEquals(['n1', 't1']));
      expect(await search.verify(), isEmpty);
    });

    test('needs a kind the engine indexes and a user', () async {
      final search = engineFor(db, tables: [db.notes]);
      expect(() => search.simulateDamage('notes'), throwsStateError);
      await search.start(userId: 'u1');
      expect(() => search.simulateDamage('boards'), throwsArgumentError);
    });
  });
}
