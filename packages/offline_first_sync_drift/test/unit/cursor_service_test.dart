import 'package:offline_first_sync_drift/offline_first_sync_drift.dart';
import 'package:test/test.dart';

import '../fixtures/test_database.dart';

void main() {
  late TestDatabase db;
  late CursorService service;

  setUp(() {
    db = TestDatabase();
    service = db.cursors;
  });

  tearDown(() async {
    await db.close();
  });

  group('CursorService', () {
    test('get, set, getMany, reset, and resetAll round-trip cursors', () async {
      expect(await service.get('items'), isNull);

      final c1 = Cursor(
        ts: DateTime.utc(2024, 6, 1, 0, 0, 0, 0, 456),
        lastId: 'id-1',
      );
      final c2 = Cursor(ts: DateTime.utc(2024, 6, 2), lastId: 'id-2');
      await service.set('items', c1);
      await service.set('cards', c2);

      final loaded = await service.get('items');
      expect(loaded?.ts, c1.ts);
      expect(loaded?.lastId, c1.lastId);
      final many = await service.getMany(const {'items', 'cards', 'missing'});
      expect(many.keys, unorderedEquals(['items', 'cards']));
      expect(many['items']?.ts, c1.ts);
      expect(many['cards']?.lastId, c2.lastId);
      expect(await service.getMany(const {}), isEmpty);

      await service.reset('items');
      final reset = await service.get('items');
      expect(reset!.ts, DateTime.fromMillisecondsSinceEpoch(0, isUtc: true));
      expect(reset.lastId, isEmpty);

      await service.resetAll(const {'items', 'cards'});
      expect(await service.get('items'), isNull);
      expect(await service.get('cards'), isNull);
    });

    test('persists full-resync metadata in sync_meta without polluting sync_cursors', () async {
      expect(await service.getLastFullResync(), isNull);
      expect(await service.isFullResyncInProgress(), isFalse);

      final ts = DateTime.utc(2026, 3, 15, 12, 30, 0, 0, 789);
      await service.setLastFullResync(ts);
      await service.setFullResyncInProgress(inProgress: true, at: ts);

      expect(await service.getLastFullResync(), ts);
      expect(await service.isFullResyncInProgress(), isTrue);
      expect(await db.select(db.syncCursors).get(), isEmpty);

      await service.setFullResyncInProgress(inProgress: false);
      expect(await service.isFullResyncInProgress(), isFalse);
    });

    test('owner claim is idempotent for same user and throws DatabaseOwnerException for another', () async {
      expect(await service.getOwner(), isNull);
      await service.claimOwner('alice');
      await service.claimOwner('alice');
      expect(await service.getOwner(), 'alice');

      await expectLater(
        service.claimOwner('bob'),
        throwsA(isA<DatabaseOwnerException>()),
      );
      await expectLater(service.claimOwner(''), throwsArgumentError);
    });

    test('wraps closed-db errors in DatabaseException', () async {
      await service.get('init');
      await db.close();
      await expectLater(
        service.get('items'),
        throwsA(isA<DatabaseException>()),
      );
      await expectLater(
        service.set('items', Cursor(ts: DateTime.utc(2024), lastId: '')),
        throwsA(isA<DatabaseException>()),
      );
      await expectLater(
        service.resetAll(const {'a'}),
        throwsA(isA<DatabaseException>()),
      );
    });
  });
}
