// What a pass costs in bookkeeping — reading the next batch, counting what is
// left — at the size of a first sync. The assertions compare plans and
// statements measured side by side, never a number of milliseconds: a
// stopwatch alone says how busy this machine is, a comparison says whether
// the work is O(batch) or O(queue).
import 'dart:async';

import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:search_engine/search_engine.dart';
import 'package:search_engine/src/internal/due_query.dart';
import 'package:search_engine/src/internal/sql_statement.dart';
import 'package:search_engine/src/services/search_queue_service.dart';
import 'package:search_engine/src/tables/search_queue.drift.dart';
import 'package:test/test.dart';

import '../support/cost.dart';
import '../support/harness.dart';
import '../support/hook_transport.dart';
import '../support/statement_log.dart';
import '../support/test_database.dart';
import '../support/test_database.drift.dart';

/// [statement] handed to the plan SQLite picks for it by itself: the
/// primary key, whose first column is `kind` — the plan every batch used to
/// get, and what the unary `+` keeps it from.
Statement _onTheKindIndex(Statement statement) => (
  sql: statement.sql
      .replaceAll('+"kind"', '"kind"')
      .replaceFirst(
        'FROM "search_queue" ',
        'FROM "search_queue" INDEXED BY sqlite_autoindex_search_queue_1 ',
      ),
  variables: statement.variables,
);

/// Whether [sql] counts the rows a pass has left — the only count of the
/// queue that starts from a cursor.
bool _countsDue(String sql) =>
    sql.contains('COUNT(*)') &&
    sql.contains('"search_queue"') &&
    sql.contains('"seq" >');

void main() {
  late TestDatabase db;

  setUp(() {
    db = openDatabase();
  });

  DueQuery due({int afterSeq = 99000}) => DueQuery(
    db.searchQueue,
    userId: 'u1',
    kinds: const {'notes'},
    afterSeq: afterSeq,
    now: DateTime.now(),
    maxTryCount: quiet.maxTryCount,
  );

  group('the next batch', () {
    test('is read through the seq index, without a sort', () async {
      final plan = (await planOf(db, due().rows(limit: 200))).join(' | ');

      expect(plan, contains('idx_search_queue_seq'));
      expect(plan, isNot(contains('TEMP B-TREE')));
    });

    test('and so is what is left of the pass', () async {
      final plan = (await planOf(db, due().count())).join(' | ');

      expect(plan, contains('idx_search_queue_seq'));
    });

    test('at 100,000 queued rows costs a tenth of what the kind index '
        'costs', () async {
      await fillQueue(db, rows: 100000);
      final bySeq = due().rows(limit: 200);
      final byKind = _onTheKindIndex(bySeq);
      expect(
        (await planOf(db, byKind)).join(' | '),
        allOf(contains('sqlite_autoindex_search_queue_1'), contains('TEMP')),
        reason: 'the comparison is with the plan every batch used to get',
      );

      // Both return the same 200 rows, which cost Dart the same under either
      // plan; counted in SQLite, what is compared is the plan.
      Statement counted(Statement statement) => (
        sql: 'SELECT COUNT(*) FROM (${statement.sql})',
        variables: statement.variables,
      );
      expect(
        (await planOf(db, counted(bySeq))).join(' | '),
        contains('idx_search_queue_seq'),
      );
      final (seqCost, kindCost) = await compareMedians(
        () => run(db, counted(bySeq)),
        () => run(db, counted(byKind)),
      );

      expect(kindCost, greaterThanOrEqualTo(seqCost * 10));
      // Information only.
      // ignore: avoid_print
      print(
        'takeDue at 100k rows, after seq 99,000: seq index '
        '${seqCost.inMicroseconds / 1000} ms, kind index '
        '${kindCost.inMicroseconds / 1000} ms',
      );
    });

    test('takeDue maps rows synchronously with O(1) microtasks', () async {
      final queue = SearchQueueService(db);
      await db.batch((b) {
        b.insertAll(db.searchQueue, [
          for (var i = 0; i < 200; i++)
            SearchQueueCompanion.insert(
              kind: 'notes',
              entityId: 'n$i',
              userId: 'u1',
              seq: i + 1,
              enqueuedAtMs: 0,
            ),
        ]);
      });

      var microtasks = 0;
      final rows = await runZoned(
        () => queue.takeDue(
          userId: 'u1',
          kinds: const {'notes'},
          afterSeq: 0,
          now: DateTime.utc(2026),
          maxTryCount: 5,
          limit: 200,
        ),
        zoneSpecification: ZoneSpecification(
          scheduleMicrotask: (self, parent, zone, f) {
            microtasks++;
            parent.scheduleMicrotask(zone, f);
          },
        ),
      );

      expect(rows, hasLength(200));
      expect(microtasks, lessThan(50));
    });
  });

  group('the total of a pass', () {
    test('near the end of 100,000 queued rows costs what is left, not the '
        'queue', () async {
      await fillQueue(db, rows: 100000);
      final bySeq = due().count();
      final byKind = _onTheKindIndex(bySeq);

      final (seqCost, kindCost) = await compareMedians(
        () => run(db, bySeq),
        () => run(db, byKind),
      );

      expect(kindCost, greaterThanOrEqualTo(seqCost * 10));
      // Information only.
      // ignore: avoid_print
      print(
        'countDue at 100k rows, after seq 99,000: seq index '
        '${seqCost.inMicroseconds / 1000} ms, kind index '
        '${kindCost.inMicroseconds / 1000} ms',
      );
    });

    test('a 100,000-row pass counts what is left a bounded number of '
        'times, not once per batch', () async {
      const rows = 100000;
      const batchSize = 200;
      const perBatch = Duration(milliseconds: 100);
      final log = StatementLog();
      final watched = TestDatabase(NativeDatabase.memory().interceptWith(log));
      addTearDown(watched.close);
      await watched.batch((b) {
        b.insertAll(watched.tags, [
          for (var i = 0; i < rows; i++)
            TagsCompanion.insert(id: 't$i', label: 'tag number $i'),
        ]);
      });
      final clock = TestClock();
      final search = engineFor(
        watched,
        tables: [watched.tags],
        clock: clock,
        config: quiet.copyWith(batchSize: batchSize),
      );
      final events = recordEvents(search);
      // Every batch takes a tenth of a second on the engine's clock.
      final ticks = search.events
          .where((event) => event is IndexingProgress)
          .listen((_) => clock.advance(perBatch));
      addTearDown(ticks.cancel);
      await search.start(userId: 'u1');
      log.reset();
      final startedAt = clock.now();

      final stats = await search.indexNow();

      expect(stats.indexed, equals(rows));
      final elapsed = clock.now().difference(startedAt);
      final interval = quiet.progressInterval;
      final counts = log.count(_countsDue);
      expect(
        counts,
        lessThanOrEqualTo(
          1 + elapsed.inMicroseconds ~/ interval.inMicroseconds + 1,
        ),
        reason:
            '${rows ~/ batchSize} batches over ${elapsed.inSeconds} s must '
            'count at most once per ${interval.inMilliseconds} ms',
      );
      final progress = events.whereType<IndexingProgress>().toList();
      expect(progress, hasLength(rows ~/ batchSize));
      expect(progress.last.done, equals(progress.last.total));
      // ignore: avoid_print
      print(
        'countDue in a $rows-row pass of ${rows ~/ batchSize} batches: '
        '$counts counts',
      );
    });

    test('a write during a pass grows the total, and the last event still '
        'has done == total', () async {
      var written = false;
      final search = engineFor(
        db,
        tables: [db.notes],
        // A clock that never moves: only running out of what it knew of
        // makes the pass count again.
        clock: TestClock(),
        config: quiet.copyWith(batchSize: 10),
        transport: HookTransport(
          DriftFtsSearchTransport(db),
          afterUpsertText: (_) async {
            if (written) return;
            written = true;
            for (var i = 0; i < 20; i++) {
              await putNote(db, id: 'late$i', title: 'written during the pass');
            }
          },
        ),
      );
      final events = recordEvents(search);
      await search.start(userId: 'u1');
      for (var i = 0; i < 50; i++) {
        await putNote(db, id: 'n$i', title: 'note number $i');
      }

      await search.indexNow();
      await pumpEventQueue();

      expect(events.whereType<IndexingStarted>().single.queued, equals(50));
      final progress = events.whereType<IndexingProgress>().toList();
      expect(
        progress.every((event) => event.done <= event.total),
        isTrue,
        reason: 'a pass never reports more done than it knows of: $progress',
      );
      expect(progress.last.done, equals(70));
      expect(progress.last.total, equals(70));
    });

    test('rows that leave the queue during a pass leave the total with '
        'them', () async {
      var cleared = false;
      final search = engineFor(
        db,
        tables: [db.notes, db.tags],
        clock: TestClock(),
        config: quiet.copyWith(batchSize: 10),
        transport: HookTransport(
          DriftFtsSearchTransport(db),
          afterUpsertText: (_) async {
            if (cleared) return;
            cleared = true;
            // What `clear(userId: '')` does to the shared rows while this
            // user's pass has them counted.
            await db.customStatement(
              "DELETE FROM search_queue WHERE user_id = ''",
            );
          },
        ),
      );
      final events = recordEvents(search);
      await search.start(userId: 'u1');
      for (var i = 0; i < 5; i++) {
        await putNote(db, id: 'n$i', title: 'note number $i');
      }
      for (var i = 0; i < 20; i++) {
        await putTag(db, id: 't$i', label: 'tag number $i');
      }

      await search.indexNow();
      await pumpEventQueue();

      expect(events.whereType<IndexingStarted>().single.queued, equals(25));
      final last = events.whereType<IndexingProgress>().last;
      expect(last.done, equals(last.total));
    });
  });
}
