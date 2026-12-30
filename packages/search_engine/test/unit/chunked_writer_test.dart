// What the content pass hands its texts to: which items reach the database,
// in which chunks and in which order, and what one failed write does to the
// rest.
import 'dart:async';

import 'package:search_engine/src/internal/chunked_writer.dart';
import 'package:test/test.dart';

void main() {
  /// What reached `write`, one list per chunk, in the order it arrived.
  late List<List<int>> written;

  /// A writer bounded by count alone: every item is one byte, the budget
  /// is never reached.
  ChunkedWriter<int> writerOf(
    int size, {
    Future<void> Function(List<int> chunk)? write,
  }) => ChunkedWriter(
    size: size,
    maxBytes: 1 << 30,
    sizeOf: (_) => 1,
    write: write ?? (chunk) async => written.add(chunk),
  );

  /// A writer whose items are their own size in bytes.
  ChunkedWriter<int> sizedWriterOf({
    required int size,
    required int maxBytes,
  }) => ChunkedWriter(
    size: size,
    maxBytes: maxBytes,
    sizeOf: (item) => item,
    write: (chunk) async => written.add(chunk),
  );

  /// A writer whose every write throws [error] with [trace].
  ChunkedWriter<int> failingWriterOf(
    int size, {
    required Object error,
    StackTrace? trace,
  }) => writerOf(
    size,
    write: (chunk) async {
      written.add(chunk);
      Error.throwWithStackTrace(error, trace ?? StackTrace.current);
    },
  );

  setUp(() => written = []);

  test('items reach write in the order they arrived, even when they pile up '
      'behind a slow write', () async {
    final slowWrite = Completer<void>();
    final writer = writerOf(
      3,
      write: (chunk) async {
        written.add(chunk);
        await slowWrite.future;
      },
    );

    // The first chunk is still being written while the other five arrive:
    // more than a chunk is waiting when the next one is taken, so a chunk
    // taken from the wrong end would show.
    final adds = [
      for (var i = 1; i <= 8; i++)
        if (writer.add(i) case final Future<void> pending) pending,
    ];
    slowWrite.complete();
    await Future.wait(adds);
    await writer.close();

    expect(
      written,
      equals([
        [1, 2, 3],
        [4, 5, 6],
        [7, 8],
      ]),
    );
  });

  test(
    'a chunk is written once it is full, and the shorter rest on close',
    () async {
      final writer = writerOf(3);

      for (var i = 1; i <= 7; i++) {
        await writer.add(i);
      }
      final beforeClose = [...written];
      await writer.close();

      expect(
        beforeClose,
        equals([
          [1, 2, 3],
          [4, 5, 6],
        ]),
      );
      expect(
        written,
        equals([
          [1, 2, 3],
          [4, 5, 6],
          [7],
        ]),
      );
    },
  );

  for (final size in [0, -2]) {
    test('a size of $size writes one item at a time', () async {
      final writer = writerOf(size);

      for (var i = 1; i <= 3; i++) {
        await writer.add(i);
      }
      await writer.close();

      expect(
        written,
        equals([
          [1],
          [2],
          [3],
        ]),
      );
    });
  }

  group('the size budget', () {
    test('items go together while they fit within maxBytes, and a chunk is '
        'written as soon as they no longer do', () async {
      final writer = sizedWriterOf(size: 10, maxBytes: 100);

      for (final item in [40, 40, 40, 5]) {
        await writer.add(item);
      }
      final beforeClose = [...written];
      await writer.close();

      expect(
        beforeClose,
        equals([
          [40, 40],
        ]),
        reason: 'the third item took the waiting bytes past the budget',
      );
      expect(
        written,
        equals([
          [40, 40],
          [40, 5],
        ]),
      );
    });

    test('an item bigger than the budget is written on its own', () async {
      final writer = sizedWriterOf(size: 10, maxBytes: 100);

      for (final item in [250, 10, 20]) {
        await writer.add(item);
      }
      await writer.close();

      expect(
        written,
        equals([
          [250],
          [10, 20],
        ]),
      );
    });

    test('the count still caps a chunk of small items', () async {
      final writer = sizedWriterOf(size: 3, maxBytes: 1000);

      for (var i = 1; i <= 7; i++) {
        await writer.add(i);
      }
      await writer.close();

      expect(
        written,
        equals([
          [1, 2, 3],
          [4, 5, 6],
          [7],
        ]),
      );
    });
  });

  test('after a failed write nothing more is written', () async {
    final writer = failingWriterOf(2, error: StateError('disk full'));

    for (var i = 1; i <= 6; i++) {
      await writer.add(i);
    }
    await writer.close().catchError((Object _) {});

    expect(
      written,
      equals([
        [1, 2],
      ]),
      reason: 'the database is unlikely to take the next chunk either',
    );
  });

  test('hasFailed turns true when a write fails', () async {
    final writer = failingWriterOf(2, error: StateError('disk full'));

    await writer.add(1);
    final beforeTheWrite = writer.hasFailed;
    await writer.add(2);

    expect(beforeTheWrite, isFalse);
    expect(writer.hasFailed, isTrue);
  });

  test('add never throws, not even for the item whose chunk failed', () async {
    final writer = failingWriterOf(1, error: StateError('disk full'));

    await expectLater(writer.add(1), completes);
  });

  test('items added after a failure are dropped without an error', () async {
    final writer = failingWriterOf(1, error: StateError('disk full'));
    await writer.add(1);

    await expectLater(Future<void>.value(writer.add(2)), completes);
    await expectLater(Future<void>.value(writer.add(3)), completes);
    expect(
      written,
      equals([
        [1],
      ]),
    );
  });

  test(
    'close throws the error of the failed write, with its stack trace',
    () async {
      final failure = StateError('disk full');
      final writer = failingWriterOf(
        2,
        error: failure,
        trace: StackTrace.fromString('where the write failed'),
      );
      await writer.add(1);
      await writer.add(2);

      Object? thrown;
      StackTrace? thrownTrace;
      try {
        await writer.close();
      } catch (error, stackTrace) {
        thrown = error;
        thrownTrace = stackTrace;
      }

      expect(thrown, same(failure));
      expect(thrownTrace.toString(), equals('where the write failed'));
    },
  );

  test('concurrent adds deliver each item exactly once', () async {
    final writer = writerOf(
      7,
      write: (chunk) async {
        // A write that takes a turn of the event loop, so adds keep arriving
        // while it is under way — the way content callbacks answer.
        await Future<void>.delayed(Duration.zero);
        written.add(chunk);
      },
    );

    await Future.wait([
      for (var i = 0; i < 50; i++) Future(() => writer.add(i)),
    ]);
    await writer.close();

    expect(
      written.expand((chunk) => chunk),
      unorderedEquals(List.generate(50, (i) => i)),
    );
  });

  test(
    'below-threshold adds return synchronously and schedule 0 microtasks',
    () async {
      final writer = writerOf(200);
      var microtasks = 0;
      var asyncReturns = 0;

      runZoned(
        () {
          for (var i = 0; i < 100; i++) {
            if (writer.add(i) is Future<void>) asyncReturns++;
          }
        },
        zoneSpecification: ZoneSpecification(
          scheduleMicrotask: (self, parent, zone, f) {
            microtasks++;
            parent.scheduleMicrotask(zone, f);
          },
        ),
      );
      await writer.close();

      expect(asyncReturns, isZero);
      expect(microtasks, isZero);
      expect(written.single, hasLength(100));
    },
  );
}
