import 'package:offline_first_sync_conformance/offline_first_sync_conformance.dart';
import 'package:test/test.dart';

import '../support/fake_server.dart';
import '../support/harness.dart';

/// `paging.*`: the page, the position, the rows of one version, the
/// client's walk, tombstones.
void main() {
  group('paging.shape', () {
    test('PASS: items with id and updated_at, a token or null', () async {
      expect(
        await checkWith('paging.shape'),
        passes(['each with an id and an updated_at']),
      );
    });
    test('FAIL: items without updated_at', () async {
      expect(
        await checkWith('paging.shape', {Fault.itemsWithoutUpdatedAt}),
        fails(['has no updated_at']),
      );
    });
    test('FAIL: a nextPageToken that is not a string', () async {
      final server = await fakeServer({Fault.tokenNotAString});
      // More than a page of records, so that the page names a next one.
      await runAgainst(server, only: {'paging.walk'});
      expect(
        (await runAgainst(server, only: {'paging.shape'})).results.single,
        fails(['"nextPageToken" is', 'not a string']),
      );
    });
  });

  group('paging.position', () {
    test('PASS: >= alone, > with afterId', () async {
      expect(
        await checkWith('paging.position'),
        passes(['the record is served', 'it is not']),
      );
    });
    test('FAIL: updatedSince alone exclusive', () async {
      expect(
        await checkWith('paging.position', {Fault.sinceExclusive}),
        fails(['without afterId left out', '">=", not ">"']),
      );
    });
    test('FAIL: afterId ignored, the row served again', () async {
      expect(
        await checkWith('paging.position', {Fault.afterIdIgnoredInclusive}),
        fails(['again: with afterId the page starts after that record']),
      );
    });
  });

  group('paging.same-ms', () {
    test(
      'PASS: the rows of one batch share a version, and all arrive',
      () async {
        expect(
          await checkWith('paging.same-ms'),
          passes(['share a version', 'Every one of them came once']),
        );
      },
    );
    test('SKIP: no two rows share a version', () async {
      // Without a batch, the fake stamps every write apart.
      expect(
        await checkWith('paging.same-ms', {Fault.noBatch}),
        skips(['shared a version with another']),
      );
    });
    test('FAIL: afterId ignored with ">": the rest of a tie skipped', () async {
      expect(
        await checkWith('paging.same-ms', {Fault.afterIdIgnoredExclusive}),
        fails(['Never served', 'skipped']),
      );
    });
  });

  group('paging.walk', () {
    test('PASS: 7 rows, 3 a page, each once, in order, to the end', () async {
      expect(
        await checkWith('paging.walk'),
        passes(['3 page(s)', 'Each of the 7 came once']),
      );
    });
    test('FAIL: a token that counts an offset skips rows', () async {
      expect(
        await checkWith('paging.walk', {Fault.offsetToken}),
        fails(['never served']),
      );
    });
    test('FAIL: more rows than the limit', () async {
      expect(
        await checkWith('paging.walk', {Fault.limitIgnored}),
        fails(['rows for limit=3']),
      );
    });
    test('FAIL: the cursor row served again on every page', () async {
      expect(
        await checkWith('paging.walk', {Fault.afterIdIgnoredInclusive}),
        fails(['served more than once']),
      );
    });
    test('FAIL: not in (updated_at, id) order', () async {
      expect(
        await checkWith('paging.walk', {Fault.unsorted}),
        fails(['not in (updated_at, id) order']),
      );
    });
  });

  group('paging.tombstones', () {
    test('PASS: true carries the tombstone, false leaves it out', () async {
      expect(
        await checkWith('paging.tombstones'),
        passes(['includeDeleted=false leaves it out']),
      );
    });
    test('FAIL: no tombstones in any page', () async {
      expect(
        await checkWith('paging.tombstones', {Fault.tombstonesHidden}),
        fails(['no page brings the deleted record']),
      );
    });
    test('FAIL, optional: includeDeleted=false carries it too', () async {
      final result = await checkWith('paging.tombstones', {
        Fault.includeDeletedIgnored,
      });
      expect(result, fails(['includeDeleted=false carries it too']));
      expect(result.tier, Tier.optional);
    });
  });
}
