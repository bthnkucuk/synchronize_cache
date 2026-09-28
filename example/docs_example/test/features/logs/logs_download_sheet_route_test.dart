import 'package:docs_example/config/router/coordinator.dart';
import 'package:docs_example/config/router/stacked_route.dart';
import 'package:docs_example/features/logs/cubit/logs_cubit.dart';
import 'package:docs_example/features/logs/model/logs_query.dart';
import 'package:docs_example/features/logs/views/logs_download_sheet_view.dart';
import 'package:docs_example/features/logs/views/logs_view.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zenrouter/zenrouter.dart';

/// `/logs/download` on its own — the format picker as a sheet route over
/// the log: its URL carries the log's queries and reads back, opened from
/// its URL it brings the log with the same lines, and it offers the two
/// formats the log can be saved in.
void main() {
  const filtered = LogsQuery(text: 'quokka', levels: {'error'});

  test('is a sheet over the log; opened from its URL it brings the log with '
      'the same queries', () {
    final sheet = LogsDownloadSheetRoute(
      queries: filtered.applyToQueries(const {}),
    );
    expect(sheet, isA<RouteSheet>());
    expect(sheet.deeplinkStrategy, DeeplinkStrategy.custom);
    expect(sheet.layout, LogsLayout);
    expect(sheet.parent, isA<LogsRoute>());
    expect((sheet.parent as LogsRoute).logs, filtered);
  });

  test('pushed from the log, it starts from the log\'s queries', () {
    final page = LogsRoute.withQuery(filtered);
    expect(LogsDownloadSheetRoute.over(page).queries, page.queries);
  });

  test(
    'its URL is /logs/download with the log\'s queries, and reads back',
    () async {
      final coordinator = AppCoordinator();
      addTearDown(coordinator.dispose);
      for (final sheet in [
        LogsDownloadSheetRoute(),
        LogsDownloadSheetRoute.over(LogsRoute.withQuery(filtered)),
      ]) {
        expect(sheet.toUri().path, '/logs/download');
        final parsed = await coordinator.parseRouteFromUri(sheet.toUri());
        expect(parsed, isA<LogsDownloadSheetRoute>());
        expect(parsed!.toUri(), sheet.toUri());
      }
    },
  );

  test('offers text and JSON, text first', () {
    expect(LogsDownloadSheetRoute.formats.map((f) => f.$1), [
      LogsFormat.text,
      LogsFormat.json,
    ]);
  });
}
