import 'package:bloc_signals/bloc_signals.dart';
import 'package:docs_example/core/logging/logging.dart';
import 'package:docs_example/core/logging/setup_talker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';

/// What a device's console shows of the app's log — Xcode's, `flutter
/// logs`, the run's output: off the web, one plain line per entry. iOS's
/// log escapes the colours talker paints by default (each line arrived as
/// `flutter: \^[[38;5;255m│ [docs] | … \^[[0m`), and the box it draws around
/// an entry made it three lines (iOS round, 2026-10-01).
void main() {
  late List<String> printed;
  late DebugPrintCallback previousPrint;
  late BlocSignalObserver? previousObserver;

  setUp(() {
    printed = [];
    previousPrint = debugPrint;
    debugPrint = (message, {wrapWidth}) => printed.add(message ?? '');
    // setupTalker installs the state log's observer; the suite's is put
    // back.
    previousObserver = BlocSignalObserver.observer;
  });
  tearDown(() {
    debugPrint = previousPrint;
    BlocSignalObserver.observer = previousObserver;
  });

  test('off the web, an entry is one plain line on the console', () {
    final talker = setupTalker();

    writeLog(talker, LogTopic.sync, 'Back on screen — 0 sent · 1 received');

    expect(printed, hasLength(1));
    final line = printed.single;
    expect(line.split('\n'), hasLength(1), reason: line);
    expect(line, isNot(contains('\x1B')), reason: 'no colour codes');
    expect(line, contains('[sync]'));
    expect(line, contains('Back on screen — 0 sent · 1 received'));
  });

  test('an error keeps its own lines — the stack trace — and no colours', () {
    final talker = setupTalker();

    writeLog(
      talker,
      LogTopic.sync,
      'The network is back failed',
      level: LogLevel.error,
      error: StateError('offline'),
      stackTrace: StackTrace.fromString('#0 main (file.dart:1:1)'),
    );

    final text = printed.join('\n');
    expect(text, isNot(contains('\x1B')));
    expect(text, contains('The network is back failed'));
    expect(text, contains('#0 main (file.dart:1:1)'));
    expect(text, isNot(contains('─' * 20)), reason: 'no box around it');
  });

  test('without the console, nothing is printed', () {
    final talker = setupTalker(console: false);

    writeLog(talker, LogTopic.sync, 'quiet');

    expect(printed, isEmpty);
  });
}
