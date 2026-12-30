import 'package:docs_example/core/logging/logging.dart';
import 'package:docs_example/design/design.dart';
import 'package:docs_example/features/logs/cubit/logs_cubit.dart';
import 'package:docs_example/features/logs/data/log_store.dart';
import 'package:docs_example/features/logs/model/logs_query.dart';
import 'package:docs_example/features/logs/views/clear_logs_dialog_view.dart';
import 'package:docs_example/features/logs/views/log_entry_sheet_view.dart';
import 'package:docs_example/features/logs/views/logs_filters_sheet_view.dart';
import 'package:docs_example/features/logs/views/logs_view.dart';
import 'package:docs_example/features/search/views/search_view.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:talker/talker.dart' show TalkerLog;

import '../../helpers/docs_bundle.dart';
import '../../helpers/test_app.dart';

/// `/logs`: the app's own log on its own packages — what the app writes
/// is listed, searched and filtered live; the levels, how far back and the
/// order are set in a sheet route over the page, a line opens as a sheet
/// route and the log is emptied through a dialog route, the page beneath
/// unchanged.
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

  testWidgets("a line opened from a filtered log keeps the filters in its "
      'URL, and closed, leaves the log with them', (tester) async {
    final app = await opened(tester);
    await TestApp.drive(
      tester,
      app.coordinator.routerDelegate.setNewRoutePath(
        Uri.parse('/logs?levels=error&since=1h'),
      ),
    );
    await app.settle(tester);

    await tester.tap(row('Push failed for the quokka outbox'));
    await app.settle(tester);
    await tester.pump(const Duration(seconds: 1));

    final id =
        (app.coordinator.module.logsPath.stack.last as LogEntrySheetRoute).id;
    expect(app.location.path, '/logs/$id');
    expect(app.location.queryParameters, {'levels': 'error', 'since': '1h'});

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await app.settle(tester);
    await tester.pump(const Duration(seconds: 1));
    expect(app.location.path, '/logs');
    expect(app.location.queryParameters, {'levels': 'error', 'since': '1h'});

    await app.close(tester);
  });

  testWidgets('a line opened by its URL with filters finds the log beneath '
      'it filtered', (tester) async {
    final app = TestApp(bundle: bundle);
    app.logs.add(
      TalkerLog('A filtered line', key: 'sync', logLevel: LogLevel.info),
    );
    await TestApp.drive(tester, app.logs.flush());
    final id = (await TestApp.drive(
      tester,
      app.logs.latest(const LogFilter()),
    )).single.id;
    await app.pump(tester, location: '/logs/$id?levels=info&since=1h');
    await tester.pump(const Duration(seconds: 1));

    expect(app.location.path, '/logs/$id');
    expect(app.location.queryParameters, {'levels': 'info', 'since': '1h'});
    final stack = app.coordinator.module.logsPath.stack;
    expect(
      (stack.first as LogsRoute).logs,
      const LogsQuery(levels: {'info'}, since: LogsSince.hour),
    );
    expect(stack.last, isA<LogEntrySheetRoute>());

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

  // QA 2026-09-28, unverified: Esc on the clear confirm.
  for (final cold in [false, true]) {
    testWidgets(
      'Esc closes the clear confirm${cold ? ' opened by its URL' : ''} '
      'and keeps the log, and the keys still work after it',
      (tester) async {
        final app = await opened(tester);
        if (cold) {
          await TestApp.drive(
            tester,
            app.coordinator.routerDelegate.setNewRoutePath(
              Uri.parse('/logs/clear'),
            ),
          );
        } else {
          await tester.tap(find.byTooltip('Clear the log'));
        }
        await app.settle(tester);
        expect(app.location.path, '/logs/clear');

        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await app.settle(tester);
        await tester.pump(const Duration(seconds: 1));
        expect(app.location.path, '/logs');
        expect(app.coordinator.module.logsPath.stack.last, isA<LogsRoute>());
        expect(
          await TestApp.drive(
            tester,
            app.logs.count(const LogFilter(types: {'sync'})),
          ),
          1,
        );

        // `/` still reaches the log's own search field.
        await tester.sendKeyEvent(LogicalKeyboardKey.slash, character: '/');
        await tester.pump();
        expect(
          FocusManager.instance.primaryFocus?.context
              ?.findAncestorWidgetOfExactType<LogsView>(),
          isNotNull,
        );

        await app.close(tester);
      },
    );
  }

  // QA 2026-09-28, unverified: the .txt and .json downloads. In a browser
  // the file goes to a `Blob` behind a link (`log_file_web.dart`), which
  // only a browser runs; up to that, the whole way is here.
  group('a download', () {
    late List<(String, String, String)> saved;
    setUp(() {
      saved = [];
      final before = LogsCubit.defaultSaver;
      LogsCubit.defaultSaver = (name, content, {required mimeType}) async {
        saved.add((name, content, mimeType));
        return 'the test';
      };
      addTearDown(() => LogsCubit.defaultSaver = before);
    });

    testWidgets('from the toolbar: the sheet, the format picked, the file — '
        'JSON, then text — and a toast that says where', (tester) async {
      final app = await opened(tester);

      for (final (format, extension, mimeType) in [
        (LogsFormat.json, '.json', 'application/json'),
        (LogsFormat.text, '.txt', 'text/plain'),
      ]) {
        await tester.tap(find.byTooltip('Download these lines'));
        await app.settle(tester);
        expect(app.location.path, '/logs/download');
        await tester.tap(find.byKey(ValueKey(format)));
        await tester.pump();
        await tester.tap(find.widgetWithText(FilledButton, 'Download'));
        await app.settle(tester);
        await app.settle(tester);
        expect(app.location.path, '/logs');
        final (name, content, type) = saved.last;
        expect(name, endsWith(extension));
        expect(type, startsWith(mimeType));
        expect(content, contains('Push failed for the quokka outbox'));
        expect(content, contains('Read the wombat page'));
      }
      expect(saved, hasLength(2));
      expect(find.textContaining('the test'), findsWidgets);

      await TestApp.letToastsGo(tester);
      await app.close(tester);
    });

    testWidgets('opened from its URL, nobody waits for the format: Download '
        'saves the lines the URL asks for itself', (tester) async {
      final app = await opened(tester);
      await TestApp.drive(
        tester,
        app.coordinator.routerDelegate.setNewRoutePath(
          Uri.parse('/logs/download?levels=error'),
        ),
      );
      await app.settle(tester);
      await tester.pump(const Duration(seconds: 1));
      expect(app.location.path, '/logs/download');

      await tester.tap(find.widgetWithText(FilledButton, 'Download'));
      await app.settle(tester);
      await app.settle(tester);
      expect(app.location.path, '/logs');
      final (name, content, _) = saved.single;
      expect(name, endsWith('.txt'));
      expect(content, contains('Push failed for the quokka outbox'));
      expect(content, isNot(contains('Read the wombat page')));

      await TestApp.letToastsGo(tester);
      await app.close(tester);
    });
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

  Finder filterButton() => find.byKey(const ValueKey('logs filters'));

  /// Opens the filters sheet from the button at the end of the search field.
  Future<void> openFilters(WidgetTester tester, TestApp app) async {
    await tester.tap(filterButton());
    await app.settle(tester);
    await tester.pump(const Duration(seconds: 1)); // the sheet slides in
  }

  testWidgets('under the search only the types stay; the levels, how far '
      'back and the order are behind the filter button at the end of the '
      'field, the level counts in the page\'s head', (tester) async {
    final app = await opened(tester);

    final field = tester.getRect(
      find.descendant(
        of: find.byType(LogsView),
        matching: find.byType(TextField),
      ),
    );
    final button = tester.getRect(filterButton());
    expect(button.right, lessThanOrEqualTo(field.right));
    expect(button.left, greaterThan(field.center.dx), reason: 'its end');
    // Below the field: the types, and not a level, a time or an order.
    expect(
      tester.getRect(find.byKey(const ValueKey('type sync'))).top,
      greaterThan(field.bottom),
    );
    expect(find.byKey(const ValueKey('level error')), findsNothing);
    expect(find.byKey(const ValueKey('since all')), findsNothing);
    expect(find.byKey(const ValueKey('order')), findsNothing);
    // The level counts are in the head, above the field.
    expect(tester.getRect(find.text('1 ERROR')).bottom, lessThan(field.top));
    expect(find.byTooltip('Filter the log — level, time, order'), findsOne);

    await app.close(tester);
  });

  testWidgets('a type chip narrows the list in place, and says so in the '
      'URL', (tester) async {
    final app = await opened(tester);

    await tester.tap(find.byKey(const ValueKey('type sync')));
    await app.settle(tester);
    expect(app.location.toString(), '/logs?types=sync');
    expect(row('Push failed for the quokka outbox'), findsOneWidget);
    expect(row('Read the wombat page'), findsNothing);

    await app.close(tester);
  });

  testWidgets('the filters are a sheet route over the log — /logs/filters — '
      'that writes the log\'s own URL: a pick narrows the list beneath at '
      'once, Done leaves the log\'s URL with it and the count on the '
      'button', (tester) async {
    final app = await opened(tester);
    final page = tester.element(find.byType(LogsView));

    await openFilters(tester, app);
    final stack = app.coordinator.module.logsPath.stack;
    expect(stack, hasLength(2));
    expect(stack.last, isA<LogsFiltersSheetRoute>());
    expect(app.location.toString(), '/logs/filters');
    expect(find.text('Filter the log'), findsOneWidget);
    expect(identical(tester.element(find.byType(LogsView)), page), isTrue);

    await tester.tap(find.byKey(const ValueKey('level error')));
    await app.settle(tester);
    expect(app.location.toString(), '/logs/filters?levels=error');
    // The page beneath follows while the sheet is open.
    expect(row('Push failed for the quokka outbox'), findsOneWidget);
    expect(row('Read the wombat page'), findsNothing);
    expect(app.coordinator.module.logsPath.stack, hasLength(2));

    await tester.tap(find.byKey(const ValueKey('since 5m')));
    await app.settle(tester);
    await tester.tap(find.text('As written'));
    await app.settle(tester);
    expect(app.location.path, '/logs/filters');
    expect(app.location.queryParameters, {
      'levels': 'error',
      'since': '5m',
      'order': 'oldest',
    });

    await tester.tap(find.widgetWithText(FilledButton, 'Done'));
    await app.settle(tester);
    await tester.pump(const Duration(seconds: 1));
    expect(app.location.path, '/logs');
    expect(app.location.queryParameters, {
      'levels': 'error',
      'since': '5m',
      'order': 'oldest',
    });
    expect(app.coordinator.module.logsPath.stack, hasLength(1));
    expect(identical(tester.element(find.byType(LogsView)), page), isTrue);
    expect(row('Read the wombat page'), findsNothing);
    expect(find.byTooltip('Filter the log — 3 on'), findsOne);
    expect(
      find.descendant(of: filterButton(), matching: find.text('3')),
      findsOne,
    );

    // Reset puts the defaults back — the search and the types stay the
    // page's — and the count goes.
    await tester.tap(find.byKey(const ValueKey('type sync')));
    await app.settle(tester);
    await openFilters(tester, app);
    await tester.tap(find.widgetWithText(TextButton, 'Reset'));
    await app.settle(tester);
    expect(app.location.toString(), '/logs/filters?types=sync');
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await app.settle(tester);
    await tester.pump(const Duration(seconds: 1));
    expect(app.location.toString(), '/logs?types=sync');
    expect(find.byTooltip('Filter the log — level, time, order'), findsOne);
    expect(
      find.descendant(
        of: filterButton(),
        matching: find.byType(AppCountSticker),
      ),
      findsNothing,
    );

    await app.close(tester);
  });

  testWidgets('the filters sheet opened by its URL lies over the log with '
      'its filters', (tester) async {
    final app = TestApp(bundle: bundle);
    await TestApp.drive(tester, app.search.start());
    await app.pump(tester, location: '/logs/filters?levels=error&since=1h');
    await tester.pump(const Duration(seconds: 1));

    expect(app.location.path, '/logs/filters');
    expect(app.location.queryParameters, {'levels': 'error', 'since': '1h'});
    final stack = app.coordinator.module.logsPath.stack;
    expect(stack.first, isA<LogsRoute>());
    expect(
      (stack.first as LogsRoute).logs,
      const LogsQuery(levels: {'error'}, since: LogsSince.hour),
    );
    expect(stack.last, isA<LogsFiltersSheetRoute>());
    expect(find.text('Filter the log'), findsOneWidget);
    expect(
      tester
          .widget<ChoiceChip>(find.byKey(const ValueKey('since 1h')))
          .selected,
      isTrue,
    );

    await tester.tap(find.widgetWithText(FilledButton, 'Done'));
    await app.settle(tester);
    await tester.pump(const Duration(seconds: 1));
    expect(app.location.path, '/logs');
    expect(app.location.queryParameters, {'levels': 'error', 'since': '1h'});
    expect(find.byTooltip('Filter the log — 2 on'), findsOne);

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
