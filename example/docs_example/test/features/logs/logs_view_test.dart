import 'package:docs_example/core/logging/logging.dart';
import 'package:docs_example/design/design.dart';
import 'package:docs_example/features/logs/data/log_store.dart';
import 'package:docs_example/features/logs/views/clear_logs_dialog_view.dart';
import 'package:docs_example/features/logs/views/log_entry_sheet_view.dart';
import 'package:docs_example/features/logs/views/logs_view.dart';
import 'package:docs_example/features/search/views/search_view.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:talker/talker.dart' show TalkerLog;

import '../../helpers/docs_bundle.dart';
import '../../helpers/test_app.dart';

/// `/logs`: the app's own log on its own packages — what the app writes
/// is listed, searched and filtered live; a line opens as a sheet route and
/// the log is emptied through a dialog route, the page beneath unchanged.
void main() {
  late DocsTestBundle bundle;
  setUpAll(() => bundle = DocsTestBundle.load());

  /// The app at `/logs`, with the search engine running and a few lines of
  /// its own in the log: an error of the sync about a quokka.
  Future<TestApp> opened(
    WidgetTester tester, {
    TestScreen screen = TestScreen.desktop,
  }) async {
    final app = TestApp(bundle: bundle);
    await TestApp.drive(tester, app.search.start());
    await app.pump(tester, screen: screen);
    log(
      LogTopic.sync,
      'Push failed for the quokka outbox',
      level: LogLevel.error,
      error: StateError('socket closed'),
      stackTrace: StackTrace.fromString('#0 push (sync.dart:12)'),
    );
    log(LogTopic.docs, 'Read the wombat page', level: LogLevel.debug);
    await app.settle(tester);
    await TestApp.drive(
      tester,
      app.coordinator.routerDelegate.setNewRoutePath(Uri.parse('/logs')),
    );
    await app.settle(tester);
    await app.settle(tester);
    return app;
  }

  Finder row(String text) => find.ancestor(
    of: find.textContaining(text, findRichText: true),
    matching: find.byType(AppListRow),
  );

  testWidgets('the log lists what the app wrote, newest first, each line '
      'with its level stamped, and counts the levels', (tester) async {
    final app = await opened(tester);

    expect(row('Push failed for the quokka outbox'), findsOneWidget);
    expect(row('Read the wombat page'), findsOneWidget);
    expect(find.text('1 ERROR'), findsOneWidget);
    expect(find.byKey(const ValueKey('level error')), findsOneWidget);
    expect(find.byKey(const ValueKey('type sync')), findsOneWidget);
    expect(find.textContaining(RegExp(r'lines? · live$')), findsOneWidget);

    await app.close(tester);
  });

  testWidgets('a line opens as a sheet route over the log — /logs/:id — '
      'and the log beneath stays as it was', (tester) async {
    final app = await opened(tester);
    final page = tester.element(find.byType(LogsView));

    await tester.tap(row('Push failed for the quokka outbox'));
    await app.settle(tester);
    await tester.pump(const Duration(seconds: 1)); // the sheet slides in

    final stack = app.coordinator.module.logsPath.stack;
    expect(stack, hasLength(2));
    expect(stack.last, isA<LogEntrySheetRoute>());
    final id = (stack.last as LogEntrySheetRoute).id;
    expect(app.location.path, '/logs/$id');
    expect(find.text('ERROR · sync'), findsOneWidget);
    expect(find.text('Stack trace'), findsOneWidget);
    expect(identical(tester.element(find.byType(LogsView)), page), isTrue);

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await app.settle(tester);
    await tester.pump(const Duration(seconds: 1));
    expect(app.location.path, '/logs');
    expect(app.coordinator.module.logsPath.stack, hasLength(1));
    expect(identical(tester.element(find.byType(LogsView)), page), isTrue);

    await app.close(tester);
  });

  testWidgets('a line opened by its URL finds the log beneath it', (
    tester,
  ) async {
    final app = TestApp(bundle: bundle);
    app.logs.add(
      TalkerLog('A line with a URL', key: 'sync', logLevel: LogLevel.info),
    );
    await TestApp.drive(tester, app.logs.flush());
    final id = (await TestApp.drive(
      tester,
      app.logs.latest(const LogFilter()),
    )).single.id;
    await app.pump(tester, location: '/logs/$id');
    await tester.pump(const Duration(seconds: 1));

    expect(app.location.path, '/logs/$id');
    expect(app.coordinator.module.logsPath.stack.first, isA<LogsRoute>());
    expect(
      app.coordinator.module.logsPath.stack.last,
      isA<LogEntrySheetRoute>(),
    );
    expect(find.text('A line with a URL'), findsWidgets);

    await app.close(tester);
  });

  testWidgets('the clear confirm is a dialog route — /logs/clear — which '
      'keeps the log when cancelled and empties it when confirmed', (
    tester,
  ) async {
    final app = await opened(tester);
    final page = tester.element(find.byType(LogsView));

    await tester.tap(find.byTooltip('Clear the log'));
    await app.settle(tester);
    expect(app.location.path, '/logs/clear');
    expect(
      app.coordinator.module.logsPath.stack.last,
      isA<ClearLogsDialogRoute>(),
    );
    expect(find.text('Clear the log?'), findsOneWidget);
    expect(identical(tester.element(find.byType(LogsView)), page), isTrue);

    Future<int> syncLines() =>
        TestApp.drive(tester, app.logs.count(const LogFilter(types: {'sync'})));
    await tester.tap(find.text('Cancel'));
    await app.settle(tester);
    expect(app.location.path, '/logs');
    expect(await syncLines(), 1);

    await tester.tap(find.byTooltip('Clear the log'));
    await app.settle(tester);
    await tester.tap(find.widgetWithText(FilledButton, 'Clear'));
    await app.settle(tester);
    await app.settle(tester);
    expect(app.location.path, '/logs');
    expect(await syncLines(), 0);
    expect(row('Push failed for the quokka outbox'), findsNothing);
    expect(identical(tester.element(find.byType(LogsView)), page), isTrue);

    await app.close(tester);
  });

  testWidgets('/ gives the page\'s search field the focus — not the site\'s '
      'search — typing searches in place, and Esc clears it', (tester) async {
    final app = await opened(tester);
    final field = find.descendant(
      of: find.byType(LogsView),
      matching: find.byType(TextField),
    );

    await tester.sendKeyEvent(LogicalKeyboardKey.slash, character: '/');
    await tester.pump();
    expect(app.coordinator.root.activeRoute, isNot(isA<SearchRoute>()));
    expect(tester.widget<TextField>(field).focusNode!.hasFocus, isTrue);

    final depth = app.coordinator.module.logsPath.stack.length;
    await tester.enterText(field, 'quokka');
    await app.settle(tester);
    await app.settle(tester);
    expect(app.location.toString(), '/logs?q=quokka');
    expect(app.coordinator.module.logsPath.stack.length, depth);
    expect(row('Push failed for the quokka outbox'), findsOneWidget);
    expect(row('Read the wombat page'), findsNothing);
    // The words the search found are marked.
    final marks = tester.widgetList<AppSearchMark>(
      find.descendant(
        of: row('Push failed for the quokka outbox'),
        matching: find.byType(AppSearchMark),
      ),
    );
    expect(
      marks.expand((mark) => mark.segments).where((s) => s.isMatch),
      isNotEmpty,
    );

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await app.settle(tester);
    await app.settle(tester);
    expect(app.location.toString(), '/logs');
    expect(tester.widget<TextField>(field).controller!.text, isEmpty);
    expect(row('Read the wombat page'), findsOneWidget);

    await app.close(tester);
  });

  testWidgets('a chip narrows the list, and says so in the URL', (
    tester,
  ) async {
    final app = await opened(tester);

    await tester.tap(find.byKey(const ValueKey('level error')));
    await app.settle(tester);
    expect(app.location.toString(), '/logs?levels=error');
    expect(row('Push failed for the quokka outbox'), findsOneWidget);
    expect(row('Read the wombat page'), findsNothing);

    await tester.tap(find.byKey(const ValueKey('since 5m')));
    await app.settle(tester);
    expect(app.location.queryParameters, {'levels': 'error', 'since': '5m'});
    expect(row('Push failed for the quokka outbox'), findsOneWidget);

    await app.close(tester);
  });

  testWidgets('on a phone the log keeps to the width', (tester) async {
    final app = await opened(tester, screen: TestScreen.narrow);
    await tester.scrollUntilVisible(
      row('Push failed for the quokka outbox'),
      200,
      scrollable: find
          .descendant(
            of: find.byType(LogsView),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    expect(row('Push failed for the quokka outbox'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await app.close(tester);
  });
}
