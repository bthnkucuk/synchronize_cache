import 'dart:async';

import 'package:bloc_signals_flutter/bloc_signals_flutter.dart';
import 'package:docs_example/config/di.dart';
import 'package:docs_example/config/router/app_route.dart';
import 'package:docs_example/config/router/coordinator.dart';
import 'package:docs_example/config/router/module.dart';
import 'package:docs_example/config/router/stacked_route.dart';
import 'package:docs_example/core/value_cubit.dart';
import 'package:docs_example/design/design.dart';
import 'package:docs_example/features/logs/cubit/logs_cubit.dart';
import 'package:docs_example/features/logs/views/logs_view.dart';
import 'package:material_ui/material_ui.dart';
import 'package:zenrouter/zenrouter.dart';

/// `/logs/download`: the format the lines on screen are saved in, as a
/// picker sheet over the log. It pops the [LogsFormat] picked — or `null`
/// when it is closed — and the log's toolbar saves the lines from there.
///
/// Its URL carries the log's queries, so opened from its URL it lies over
/// the log with the same lines ([StackedRoute]). Nobody waits for its
/// answer then, and Download saves those lines itself — it used to close
/// the sheet and save nothing.
final class LogsDownloadSheetRoute extends AppRoute
    with StackedRoute, RouteSheet, RouteQueryParameters {
  new({Map<String, String> queries = const {}})
    : queryNotifier = ValueNotifier(queries);

  /// Over the log [page]: the page's queries, as its URL says them.
  factory over(LogsRoute page) => LogsDownloadSheetRoute(queries: page.queries);

  @override
  final ValueNotifier<Map<String, String>> queryNotifier;

  @override
  String get sheetName => 'LogsDownloadSheet';

  @override
  AppRoute get parent => LogsRoute(queries: queries);

  @override
  Uri toUri() => appLocation(LogsRouteId.download, query: queries);

  bool _saved = false;

  @override
  void onDidPop(Object? result, covariant CoordinatorCore? coordinator) {
    super.onDidPop(result, coordinator);
    // Once — the path's pop and the navigator's both call this — and after
    // the navigator's update, which the second comes from.
    if (_saved || !openedFromUrl || result is! LogsFormat) return;
    _saved = true;
    scheduleMicrotask(() => _save(result));
  }

  /// Saves the lines [queries] ask for in [format], as the log's toolbar
  /// would — with a list of its own for the time it takes.
  Future<void> _save(LogsFormat format) async {
    final logs = LogsCubit(
      queries: ValueNotifier(Map.of(queries)),
      store: DI.logs,
    );
    try {
      await logs.export(format);
    } finally {
      await logs.close();
    }
  }

  /// The formats offered, with what each is for.
  static const formats = [
    (LogsFormat.text, 'As text (.txt)', 'One line per entry, easy to read'),
    (LogsFormat.json, 'As JSON (.json)', 'Every field, for tools'),
  ];

  @override
  Widget build(covariant AppCoordinator coordinator, BuildContext context) =>
      const LogsDownloadSheetView();
}

/// "Download these lines": the formats as choice cards — the picked one is
/// what Download pops.
final class const LogsDownloadSheetView({super.key}) extends StatelessWidget {
  @override
  Widget build(BuildContext context) =>
      BlocSignalProvider<ValueCubit<LogsFormat>>(
        create: (_) => ValueCubit(LogsFormat.text, name: 'LogsDownloadPick'),
        child: BlocSignalBuilder<ValueCubit<LogsFormat>, LogsFormat>(
          builder: (context, picked) => AppSheetLayout(
            title: 'Download these lines',
            subtitle: 'The lines the filters leave, as a file.',
            body: Column(
              crossAxisAlignment: .stretch,
              children: [
                for (final (format, label, value)
                    in LogsDownloadSheetRoute.formats) ...[
                  AppChoiceCard(
                    key: ValueKey(format),
                    label: label,
                    value: value,
                    selected: picked == format,
                    onTap: () =>
                        context.read<ValueCubit<LogsFormat>>().set(format),
                  ),
                  const SizedBox(height: AppTokens.spaceSm),
                ],
              ],
            ),
            actions: [
              TextButton(
                onPressed: () => unawaited(DI.coordinator.pop()),
                child: const Text('Cancel'),
              ),
              FilledButton(
                onPressed: () => unawaited(DI.coordinator.pop(picked)),
                child: const Text('Download'),
              ),
            ],
          ),
        ),
      );
}
