import 'package:docs_example/features/sync/cubit/sync_log.dart';
import 'package:flutter_test/flutter_test.dart';

/// The sync log: what the sync of a session did, in words.
void main() {
  late SyncLog log;

  setUp(() => log = SyncLog(clock: () => DateTime.utc(2026, 9, 28, 12)));

  tearDown(() => log.close());

  test('starts empty, and keeps a line with its time and level', () {
    expect(log.value, isEmpty);

    log.add('Warning!', level: SyncLogLevel.warning);

    expect(log.value, [
      SyncLogEntry(
        timestamp: DateTime.utc(2026, 9, 28, 12),
        message: 'Warning!',
        level: SyncLogLevel.warning,
      ),
    ]);
  });

  test('keeps the newest 100 lines, oldest dropped first', () {
    for (var i = 0; i < 150; i++) {
      log.add('event $i');
    }

    expect(log.value, hasLength(SyncLog.maxEntries));
    expect(log.value.first.message, 'event 50');
    expect(log.value.last.message, 'event 149');
  });

  test('clear forgets every line', () {
    log
      ..add('Message 1')
      ..add('Message 2')
      ..clear();

    expect(log.value, isEmpty);
  });

  test('a line after closing goes to the app\'s log only', () async {
    await log.close();

    log.add('late');

    expect(log.value, isEmpty);
  });
}
