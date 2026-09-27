import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:search_engine/search_engine.dart';
import 'package:search_engine/src/services/index_state_service.dart';
import 'package:test/test.dart';

import '../support/cost.dart';
import '../support/harness.dart';
import '../support/statement_log.dart';
import '../support/test_database.dart';
import '../support/test_database.drift.dart';

String? _poisonTitle(Article row) => row.id == 'poison'
    ? throw StateError('cannot read this one')
    : row.headline;

/// Short enough for a test to wait out, long enough to be a throttle.
const Duration _throttle = Duration(milliseconds: 20);

/// What `watchIndexState()` ran before it read the queue in one pass: the
/// documents, then three counts that each read the queue. The one-pass
/// statement has to agree with it, number for number.
const String _threeCounts =
    'SELECT (SELECT COUNT(*) FROM "search_lookup" l JOIN "search_index" i '
    'ON i."kind" = l."kind" AND i."live_generation" = l."generation" '
    'WHERE (l."user_id" = ?1 OR l."user_id" = ?2)) AS documents, '
    '(SELECT COUNT(*) FROM "search_queue" WHERE ("user_id" = ?1 '
    'OR "user_id" = ?2) AND "try_count" < ?3) AS queued, '
    '(SELECT COUNT(*) FROM "search_queue" WHERE ("user_id" = ?1 '
    'OR "user_id" = ?2) AND "try_count" >= ?3) AS stuck, '
    '(SELECT COUNT(*) FROM "search_queue" WHERE ("user_id" = ?1 '
    'OR "user_id" = ?2) AND "try_count" < ?3 AND "content_pending" = 1) '
    'AS content_pending';

/// Whether [sql] is the statement behind a status line.
bool _readsState(String sql) => sql.contains('AS content_pending');

void main() {
  late TestDatabase db;

  setUp(() {
    db = openDatabase();
  });

  /// Everything the stream said, newest last.
  List<IndexState> watch(SearchEngine<TestDatabase> search) {
    final states = <IndexState>[];
    final subscription = search.watchIndexState().listen(states.add);
    addTearDown(subscription.cancel);
    return states;
  }

  /// Waits for the state [check] accepts — the throttle decides when a write
  /// is read, so a test waits for the state rather than for a timer.
  Future<void> until(
    List<IndexState> states,
    bool Function(IndexState state) check, {
    String reason = 'the state never arrived',
  }) => eventually(
    () async => states.isNotEmpty && check(states.last),
    reason: reason,
  );

  test('a write shows up as queued, and indexing it as a document', () async {
    final search = engineFor(
      db,
      tables: [db.notes],
      config: quiet.copyWith(watchThrottle: _throttle),
    );
    await search.start(userId: 'u1');
    final states = watch(search);
    await pumpEventQueue();
    expect(states.last, equals(const IndexState()));

    await putNote(db, id: 'n1', title: 'a note');

    await until(
      states,
      (state) => state.queued == 1,
      reason: 'a trigger queued it, which drift cannot see by itself',
    );

    await search.indexNow();

    await until(
      states,
      (state) => state.isUpToDate && state.documents == 1,
      reason: 'the last state of a pass is always delivered',
    );
  });

  test('the last write of a burst is read, however quickly it came', () async {
    final search = engineFor(
      db,
      tables: [db.notes],
      config: quiet.copyWith(watchThrottle: _throttle),
    );
    await search.start(userId: 'u1');
    final states = watch(search);
    await pumpEventQueue();

    for (var i = 0; i < 5; i++) {
      await putNote(db, id: 'n$i', title: 'note $i');
    }

    await until(
      states,
      (state) => state.queued == 5,
      reason: 'the trailing edge of the throttle reads what the burst left',
    );
  });

  test('it moves while a pass works through its batches', () async {
    final search = engineFor(
      db,
      tables: [db.notes],
      config: quiet.copyWith(batchSize: 2, watchThrottle: _throttle),
    );
    await search.start(userId: 'u1');
    for (var i = 0; i < 6; i++) {
      await putNote(db, id: 'n$i', title: 'note number $i');
    }
    final states = watch(search);
    await until(states, (state) => state.queued == 6);

    await search.indexNow();
    await until(
      states,
      (state) => state.documents == 6 && !state.isIndexing,
      reason: 'the end of the pass is shown',
    );

    expect(
      states.any((state) => state.isIndexing),
      isTrue,
      reason: 'a pass that is running is part of the state, shown at once',
    );
    expect(
      states.map((state) => state.documents).toSet(),
      containsAll(<int>[0, 6]),
      reason: 'the count grows with the batches',
    );
  });

  test('a document that gave up is counted as stuck', () async {
    final search = engineFor(
      db,
      tables: [
        db.notes,
        articlesOf(db, title: _poisonTitle),
      ],
      config: quiet.copyWith(watchThrottle: _throttle),
    );
    await search.start(userId: 'u1');
    await putArticle(db, id: 'poison', headline: 'unreadable');
    final states = watch(search);

    for (var attempt = 0; attempt < quiet.maxTryCount; attempt++) {
      await search.indexNow();
    }

    await until(states, (state) => state.stuck == 1);
    expect(states.last.queued, isZero, reason: 'a stuck row is not waiting');
  });

  test('a document waiting for its content is counted as such', () async {
    final search = engineFor(
      db,
      tables: [
        notesWithContent(
          db,
          content: (note) async => throw const SearchRetryLater('the text'),
        ),
      ],
      config: quiet.copyWith(watchThrottle: _throttle),
    );
    await search.start(userId: 'u1');
    await putNote(db, id: 'n1', title: 'a note');
    final states = watch(search);

    await search.indexNow();

    await until(
      states,
      (state) => state.documents == 1 && state.contentPending == 1,
    );
  });

  test('it follows the signed-in user and is empty while nobody is', () async {
    final search = engineFor(db, tables: [db.notes]);
    await putNote(db, id: 'n1', userId: 'u1', title: 'a note of u1');
    await search.start(userId: 'u1');
    await search.indexNow();
    final states = watch(search);
    await pumpEventQueue();
    expect(states.last.documents, equals(1));

    await search.start(userId: 'u2');
    await pumpEventQueue();
    expect(states.last.documents, isZero, reason: 'u2 has nothing indexed');

    await search.stop();
    await pumpEventQueue();
    expect(states.last, equals(const IndexState()));
  });

  test('a drain of a hundred batches reads the state a bounded number of '
      'times', () async {
    final log = StatementLog();
    final watched = TestDatabase(NativeDatabase.memory().interceptWith(log));
    addTearDown(watched.close);
    const throttle = Duration(milliseconds: 50);
    const rows = 1000;
    const batchSize = 10;
    final search = engineFor(
      watched,
      tables: [watched.notes],
      config: quiet.copyWith(batchSize: batchSize, watchThrottle: throttle),
    );
    await search.start(userId: 'u1');
    await watched.batch((b) {
      b.insertAll(watched.notes, [
        for (var i = 0; i < rows; i++)
          NotesCompanion.insert(
            id: 'n$i',
            userId: 'u1',
            title: Value('note number $i'),
            updatedAt: DateTime.utc(2026, 1, 1),
          ),
      ]);
    });
    final states = watch(search);
    await until(states, (state) => state.queued == rows);
    log.reset();

    final elapsed = Stopwatch()..start();
    await search.indexNow();
    await until(
      states,
      (state) => state == const IndexState(documents: rows),
      reason: 'the state the index settles in is delivered',
    );
    elapsed.stop();

    // A read is the start of the pass, its end, or the trailing edge of a
    // throttle window — and the windows of a throttle do not overlap.
    final windows = (elapsed.elapsed.inMicroseconds / throttle.inMicroseconds)
        .ceil();
    final reads = log.count(_readsState);
    expect(
      reads,
      lessThanOrEqualTo(2 + windows + 1),
      reason:
          '${rows ~/ batchSize} batches in ${elapsed.elapsedMilliseconds} ms '
          'must not mean a read of the queue per batch',
    );
    // Information only — the assertion above is the one that counts.
    // ignore: avoid_print
    print(
      'watchIndexState during a ${rows ~/ batchSize}-batch drain: $reads '
      'reads in ${elapsed.elapsedMilliseconds} ms (throttle '
      '${throttle.inMilliseconds} ms)',
    );
  });

  test(
    'one pass over the queue counts what the three counts counted',
    () async {
      final search = engineFor(db, tables: [db.notes, db.tags]);
      await search.start(userId: 'u1');
      for (var i = 0; i < 3; i++) {
        await putNote(db, id: 'n$i', title: 'note $i');
      }
      await putTag(db, id: 't1', label: 'shared one');
      await putTag(db, id: 't2', label: 'shared two');
      await search.indexNow();
      // Documents that are not this user's to count: another user's, and one
      // of a generation that is not live.
      await db.customStatement(
        'INSERT INTO search_lookup (original_id, kind, user_id, fts_rowid, '
        "generation) VALUES ('x1', 'notes', 'u2', 900, 0), "
        "('x2', 'notes', 'u1', 901, 1)",
      );
      // Rows waiting, failing, stuck and owing their content — for this user,
      // for everybody, and for somebody else.
      await db.customStatement(
        'INSERT INTO search_queue (kind, entity_id, user_id, seq, '
        'enqueued_at_ms, try_count, content_pending) VALUES '
        "('notes', 'q1', 'u1', 1001, 0, 0, 0), "
        "('notes', 'q2', 'u1', 1002, 0, 2, 1), "
        "('notes', 'q3', 'u1', 1003, 0, 5, 0), "
        "('notes', 'q4', 'u1', 1004, 0, 7, 1), "
        "('tags', 's1', '', 1005, 0, 0, 0), "
        "('tags', 's2', '', 1006, 0, 5, 1), "
        "('notes', 'z1', 'u2', 1007, 0, 0, 1), "
        "('notes', 'z2', 'u2', 1008, 0, 9, 0)",
      );

      final state = await search.watchIndexState().first;
      final oracle = await db
          .customSelect(
            _threeCounts,
            variables: [
              Variable.withString('u1'),
              Variable.withString(''),
              Variable.withInt(quiet.maxTryCount),
            ],
          )
          .getSingle();

      expect(
        [state.documents, state.queued, state.stuck, state.contentPending],
        equals([
          oracle.read<int>('documents'),
          oracle.read<int>('queued'),
          oracle.read<int>('stuck'),
          oracle.read<int>('content_pending'),
        ]),
      );
      expect(
        [state.documents, state.queued, state.stuck, state.contentPending],
        equals([5, 3, 3, 1]),
        reason: 'and both say what the rows above say',
      );
    },
  );

  test('at 100,000 queued rows the state reads the queue once, and costs '
      'less than three counts did', () async {
    const rows = 100000;
    await fillQueue(db, rows: rows);
    // Some of them failing, some stuck, some owing their content.
    await db.customStatement(
      'UPDATE search_queue SET try_count = seq % 7, '
      'content_pending = seq % 3 = 0',
    );
    await db.customStatement(
      'WITH RECURSIVE n(i) AS (SELECT 1 UNION ALL SELECT i + 1 FROM n '
      'WHERE i < ?) '
      'INSERT INTO search_lookup (original_id, kind, user_id, fts_rowid, '
      "generation) SELECT 'n' || i, 'notes', 'u1', i, 0 FROM n",
      [rows],
    );
    await DriftFtsSearchTransport(db).prepare({'notes'}, userId: 'u1');
    final onePass = IndexStateService(
      db,
      throttle: _throttle,
    ).stateStatement(userId: 'u1', maxTryCount: 5);
    final threeCounts = (
      sql: _threeCounts,
      variables: <Variable<Object>>[
        Variable.withString('u1'),
        Variable.withString(''),
        Variable.withInt(5),
      ],
    );

    bool readsQueue(String step) => step.contains('search_queue');
    expect((await planOf(db, onePass)).where(readsQueue), hasLength(1));
    expect(
      (await planOf(db, threeCounts)).where(readsQueue),
      hasLength(3),
      reason: 'the statement it replaces read the queue three times',
    );

    final (now, before) = await compareMedians(
      () => run(db, onePass),
      () => run(db, threeCounts),
    );
    expect(now, lessThan(before));
    // ignore: avoid_print
    print(
      'state query at $rows queued rows: one pass '
      '${now.inMicroseconds / 1000} ms, three counts '
      '${before.inMicroseconds / 1000} ms',
    );
  });
}
