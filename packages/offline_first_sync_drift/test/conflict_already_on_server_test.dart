// A conflict whose operation the server has already (QA round 3, N22): two
// windows of the docs app set the same todo "done: no", the second push met
// a 409 — and the conflict dialog asked, with nothing CHANGED anywhere.
import 'package:offline_first_sync_drift/offline_first_sync_drift.dart';
import 'package:test/test.dart';

import 'fixtures/test_database.dart';
import 'fixtures/versioned_server.dart';

const _kind = 'card';

void main() {
  late TestDatabase db;
  late VersionedServer server;
  late List<Conflict> asked;

  setUp(() {
    db = TestDatabase();
    server = VersionedServer();
    asked = [];
  });

  tearDown(() => db.close());

  SyncableTable<Card> table() => SyncableTable<Card>(
    kind: _kind,
    table: db.cards,
    fromJson: Card.fromJson,
    toJson: (c) => c.toJson(),
    toInsertable: (c) => c.toInsertable(),
    getId: (c) => c.id,
    getUpdatedAt: (c) => c.updatedAt,
  );

  /// An engine whose conflicts are put before the user — the docs app's
  /// dialog: every question is recorded, and deferred.
  SyncEngine<TestDatabase> engine({
    ConflictStrategy strategy = ConflictStrategy.manual,
    Set<String> stampFields = const {},
  }) {
    final e = SyncEngine<TestDatabase>(
      db: db,
      transport: server,
      tables: [table()],
      config: SyncConfig(
        conflictStrategy: strategy,
        conflictResolver: (conflict) async {
          asked.add(conflict);
          return const DeferResolution();
        },
        stampFields: stampFields,
      ),
    );
    addTearDown(e.dispose);
    return e;
  }

  Future<Card?> card(String id) =>
      (db.select(db.cards)..where((t) => t.id.equals(id))).getSingleOrNull();

  /// An edit the way an app makes it: the whole row with a new `updated_at`,
  /// based on the version the local row has, naming the fields it changed.
  Future<void> edit(String id, {String? title, String? body}) async {
    final current = (await card(id))!;
    final at = DateTime.now().toUtc();
    await SyncWriter<TestDatabase>(db)
        .forTable(table())
        .replaceAndEnqueue(
          Card(
            id: id,
            updatedAt: at,
            title: title ?? current.title,
            body: body ?? current.body,
          ),
          baseUpdatedAt: current.updatedAt,
          changedFields: {if (title != null) 'title', if (body != null) 'body'},
          localTimestamp: at,
        );
  }

  Future<SyncEngine<TestDatabase>> synced({
    ConflictStrategy strategy = ConflictStrategy.manual,
    Set<String> stampFields = const {},
  }) async {
    server.writeAsAnotherDevice('c', {'title': 'title 0', 'body': 'body 0'});
    final e = engine(strategy: strategy, stampFields: stampFields);
    await e.sync();
    return e;
  }

  Future<SyncStats> push(SyncEngine<TestDatabase> e) =>
      e.sync(pushKinds: const {_kind}, pullKinds: const {});

  List<ConflictResolvedEvent> resolvedOf(List<SyncEvent> events) =>
      events.whereType<ConflictResolvedEvent>().toList();

  group('the server has what the operation would send (QA N22)', () {
    test('the same edit made on both sides settles itself: no question, no '
        'request, the row is the server\'s', () async {
      final e = await synced();
      final events = <SyncEvent>[];
      final sub = e.events.listen(events.add);
      addTearDown(sub.cancel);
      server.writeAsAnotherDevice('c', {'title': 'same', 'device_id': 'A'});
      await edit('c', title: 'same');

      final stats = await push(e);
      await Future<void>.delayed(Duration.zero);

      expect(asked, isEmpty, reason: 'nothing to decide: nothing differs');
      expect(server.forced, isEmpty);
      expect(stats.conflicts, 1);
      expect(stats.conflictsResolved, 1);
      expect(stats.pushed, 0);
      expect(await e.getOutboxEntries(), isEmpty);
      expect((await card('c'))!.updatedAt, server.versionOf('c'));
      final resolved = resolvedOf(events).single;
      expect(resolved.alreadyOnServer, isTrue);
      expect(resolved.resolution, isA<AcceptServer>());
      expect(await e.getUnresolvedConflicts(), isEmpty);
    });

    test('also when the other side changed another field besides: that '
        'change is taken, nothing of this edit is lost', () async {
      final e = await synced();
      server.writeAsAnotherDevice('c', {'title': 'same', 'body': 'theirs'});
      await edit('c', title: 'same');

      await push(e);

      expect(asked, isEmpty);
      expect(server.forced, isEmpty);
      final local = (await card('c'))!;
      expect(local.title, 'same');
      expect(local.body, 'theirs');
    });

    test('a field this edit changed that differs on the server is a question, '
        'as before', () async {
      final e = await synced();
      server.writeAsAnotherDevice('c', {'title': 'theirs'});
      await edit('c', title: 'mine');

      final stats = await push(e);

      expect(asked, hasLength(1));
      expect(stats.conflictsResolved, 0);
      expect(await e.getOutboxEntries(), hasLength(1));
    });

    test(
      'autoPreserve, the default, settles it without a forced push',
      () async {
        final e = await synced(strategy: ConflictStrategy.autoPreserve);
        server.writeAsAnotherDevice('c', {'title': 'same'});
        final dispatched = server.dispatched.length;
        await edit('c', title: 'same');

        final stats = await push(e);

        expect(server.forced, isEmpty, reason: 'it used to merge and force');
        expect(server.dispatched.length - dispatched, 1, reason: 'the 409');
        expect(stats.conflictsResolved, 1);
      },
    );

    test(
      'a delete of a row deleted on the other side too settles itself',
      () async {
        final e = await synced(strategy: ConflictStrategy.clientWins);
        final version = server.versionOf('c');
        server.deleteAsAnotherDevice('c');
        await db.enqueue(
          DeleteOp(
            opId: 'delete-c',
            kind: _kind,
            id: 'c',
            localTimestamp: DateTime.now().toUtc(),
            baseUpdatedAt: version,
          ),
        );

        final stats = await push(e);

        expect(server.forced, isEmpty, reason: 'no second delete is forced');
        expect(stats.conflictsResolved, 1);
        expect(await e.getOutboxEntries(), isEmpty);
        expect((await card('c'))!.deletedAt, isNot(equals(null)));
      },
    );

    test('an edit of a row deleted on the other side is a question, even when '
        'the edited field matches', () async {
      final e = await synced();
      server
        ..writeAsAnotherDevice('c', {'title': 'same'})
        ..deleteAsAnotherDevice('c');
      await edit('c', title: 'same');

      await push(e);

      expect(asked, hasLength(1));
      expect(asked.single.isServerDeleted, isTrue);
    });

    test('an operation that names no fields compares its whole row, apart '
        'from the version and the stampFields it is given', () async {
      Future<void> queueWholeRow(SyncEngine<TestDatabase> e) async {
        final local = (await card('c'))!;
        await db.enqueue(
          UpsertOp(
            opId: 'whole-${asked.length}-${server.dispatched.length}',
            kind: _kind,
            id: 'c',
            localTimestamp: DateTime.now().toUtc(),
            payloadJson: {
              ...local.toJson(),
              'title': 'same',
              'device_id': 'B',
              'updated_at': DateTime.now().toUtc().toIso8601String(),
            },
            baseUpdatedAt: local.updatedAt,
          ),
        );
      }

      // Without the stamp named: the device differs, and that is a question.
      final plain = await synced();
      server.writeAsAnotherDevice('c', {'title': 'same', 'device_id': 'A'});
      await queueWholeRow(plain);
      await push(plain);
      expect(asked, hasLength(1));
      plain.dispose();

      // With it: nothing but the stamps differs.
      await db.customStatement('DELETE FROM sync_outbox');
      await db.customStatement('DELETE FROM sync_outbox_meta');
      final stamped = engine(stampFields: const {'device_id'});
      await stamped.sync();
      server.writeAsAnotherDevice('c', {'title': 'same', 'device_id': 'A'});
      await queueWholeRow(stamped);
      final stats = await push(stamped);
      expect(asked, hasLength(1), reason: 'not asked again');
      expect(stats.conflictsResolved, 1);
      expect(await stamped.getOutboxEntries(), isEmpty);
    });

    test('an edit queued behind the settled one goes out on the server\'s '
        'version, carrying the server\'s row', () async {
      final e = await synced();
      server
        ..writeAsAnotherDevice('c', {'title': 'same', 'body': 'theirs'})
        // The first send does not get through: the edit is taken, and the
        // next one is an operation of its own behind it.
        ..answer = (_) => PushError(TransportException.httpError(503));
      await edit('c', title: 'same');
      await push(e);
      server.answer = null;
      await edit('c', title: 'after');

      final stats = await push(e);

      expect(asked, isEmpty);
      expect(stats.conflicts, 1, reason: 'the first edit, settled');
      expect(stats.pushed, 1, reason: 'the second, on the server\'s version');
      expect(server.rows['c'], containsPair('title', 'after'));
      expect(server.rows['c'], containsPair('body', 'theirs'));
      expect(await e.getOutboxEntries(), isEmpty);
    });
  });
}
