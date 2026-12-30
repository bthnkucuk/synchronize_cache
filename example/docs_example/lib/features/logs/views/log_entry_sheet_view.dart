import 'dart:async';

import 'package:bloc_signals_flutter/bloc_signals_flutter.dart';
import 'package:docs_example/config/di.dart';
import 'package:docs_example/config/router/app_route.dart';
import 'package:docs_example/config/router/coordinator.dart';
import 'package:docs_example/config/router/module.dart';
import 'package:docs_example/config/router/stacked_route.dart';
import 'package:docs_example/core/loadable.dart';
import 'package:docs_example/core/loadable_view.dart';
import 'package:docs_example/core/message/message_sink.dart';
import 'package:docs_example/database/device_database.dart';
import 'package:docs_example/design/design.dart';
import 'package:docs_example/features/logs/data/log_store.dart';
import 'package:docs_example/features/logs/model/logs_message.dart';
import 'package:docs_example/features/logs/views/logs_view.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

/// `/logs/:id?levels=&since=…`: one line of the log, whole — its message,
/// its error and its stack trace — as a sheet over the log. Pushed from the
/// list, the list stays beneath it as it was; opened from its URL, it finds
/// the log beneath it ([StackedRoute]).
///
/// Its URL carries the queries of the log beneath it, as the filters
/// sheet's does: a refresh, or a link to the line, brings the log back as
/// it was — filtered, searched — rather than the whole log (QA 2026-09-28
/// #9). They are not the line's identity.
final class LogEntrySheetRoute extends AppRoute with StackedRoute, RouteSheet {
  new({required this.id, this.queries = const {}});

  /// [id] over the log [page]: the page's queries, as its URL says them.
  factory over(LogsRoute page, {required String id}) =>
      LogEntrySheetRoute(id: id, queries: page.queries);

  /// The line: its UUID.
  final String id;

  /// The queries of the log beneath: what it was showing.
  final Map<String, String> queries;

  @override
  String get sheetName => 'LogEntrySheet';

  @override
  List<Object?> get props => [id];

  @override
  AppRoute get parent => LogsRoute(queries: queries);

  @override
  Uri toUri() => appLocation(
    LogsRouteId.entry,
    pathParameters: {'id': id},
    query: queries,
  );

  @override
  Widget build(covariant AppCoordinator coordinator, BuildContext context) =>
      LogEntrySheetView(id: id);
}

/// A line of the log in full, with a way to copy it.
final class LogEntrySheetView extends StatelessWidget {
  const new({super.key, required this.id});

  final String id;

  @override
  Widget build(BuildContext context) =>
      BlocSignalProvider<LoadCubit<LogEntry?>>(
        create: (_) =>
            LoadCubit<LogEntry?>(() => DI.logs.entry(id), name: 'LogEntryLoad')
              ..load(),
        // Read from the device's database: within the design's delay the
        // line is simply there.
        child: BlocSignalBuilder<LoadCubit<LogEntry?>, Loadable<LogEntry?>>(
          builder: (context, entry) => LoadableView<LogEntry?>(
            value: entry,
            label: 'Loading the line',
            loaded: (context, entry) => entry == null
                ? AppSheetLayout(
                    key: const ValueKey<Symbol>(#gone),
                    title: 'No such line',
                    body: Text(
                      'The log no longer has this line: it keeps the last '
                      '${groupDigits(LogStore.defaultKeep)}, and it may have '
                      'been cleared.',
                    ),
                  )
                : _Entry(key: const ValueKey<Symbol>(#line), entry: entry),
            failed: (context, error) => AppSheetLayout(
              title: 'The line could not be read',
              body: Text('$error'),
            ),
          ),
        ),
      );
}

class _Entry extends StatelessWidget {
  const new({super.key, required this.entry});

  final LogEntry entry;

  Future<void> _copy() async {
    try {
      await Clipboard.setData(ClipboardData(text: logsAsText([entry])));
      LogsCopiedMessage(1).send();
    } on Object catch (error) {
      LogsFailedMessage('copy the line', error).send();
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    final data = AppTypography.of(context).data;
    final theme = Theme.of(context);
    return AppSheetLayout(
      title: '${entry.level.toUpperCase()} · ${entry.type}',
      subtitle: '${logTime(entry.time)} · ${entry.id}',
      body: AppSelectionArea(
        child: Column(
          crossAxisAlignment: .stretch,
          children: [
            Wrap(
              spacing: AppTokens.spaceSm,
              runSpacing: AppTokens.spaceXs,
              children: [
                AppStamp(entry.level, tone: toneOfLevel(entry.level)),
                AppStamp('#${entry.type}'),
              ],
            ),
            const SizedBox(height: AppTokens.spaceMd),
            Text(entry.message, style: theme.textTheme.bodyLarge),
            if (entry.error case final error?) ...[
              const SizedBox(height: AppTokens.spaceMd),
              AppCallout(
                tone: AppTone.negative,
                title: 'Error',
                child: Text(error),
              ),
            ],
            if (entry.stackTrace case final stack?) ...[
              const SizedBox(height: AppTokens.spaceMd),
              AppCodeBlock(code: stack, title: 'Stack trace', copyable: true),
            ],
            const SizedBox(height: AppTokens.spaceSm),
            Text(entry.scope, style: data.copyWith(color: colors.inkMuted)),
          ],
        ),
      ),
      actions: [
        OutlinedButton.icon(
          onPressed: () => unawaited(_copy()),
          icon: const Icon(LucideIcons.copy),
          label: const Text('Copy the line'),
        ),
        FilledButton(
          onPressed: () => unawaited(DI.coordinator.pop()),
          child: const Text('Done'),
        ),
      ],
    );
  }
}
