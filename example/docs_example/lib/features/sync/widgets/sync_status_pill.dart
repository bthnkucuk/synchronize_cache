import 'dart:async';

import 'package:bloc_signals_flutter/bloc_signals_flutter.dart';
import 'package:docs_example/config/di.dart';
import 'package:docs_example/design/design.dart';
import 'package:docs_example/features/session/data/session.dart';
import 'package:docs_example/features/sync/cubit/sync_status_cubit.dart';
import 'package:docs_example/features/sync/views/sync_panel_sheet_view.dart';
import 'package:flutter/material.dart';

/// The demo window's word on sync — Online, Offline, Syncing, "Needs you"
/// (a conflict waits for an answer) or "Sync failed", and how many changes
/// wait — as the design's status pill, with
/// the reason in its tooltip. A tap opens the sync panel
/// ([SyncPanelSheetRoute]): what is queued, when it goes, and the buttons
/// that send it now.
///
/// It has its own [SyncStatusCubit] over the session's sync.
final class SyncStatusPill extends StatelessWidget {
  const new({super.key, required this.session});

  final Session session;

  @override
  Widget build(BuildContext context) => BlocSignalProvider<SyncStatusCubit>(
    key: ObjectKey(session),
    create: (_) => SyncStatusCubit.of(session.sync),
    child: BlocSignalBuilder<SyncStatusCubit, SyncStatus>(
      builder: (context, status) => AppStatusPill(
        connection: switch (status.health) {
          SyncHealth.online => AppConnection.online,
          SyncHealth.offline => AppConnection.offline,
          SyncHealth.syncing => AppConnection.syncing,
          SyncHealth.decision => AppConnection.decision,
          SyncHealth.error => AppConnection.error,
        },
        pending: status.queued,
        // Settled with the state the pill shows ("Syncing" only for a sync
        // that lasts).
        tooltip: status.detail,
        // A phone's masthead also holds the search: the lamp and the
        // count, the words in the tooltip.
        compact: AppWindowSize.of(context) == AppWindowSize.compact,
        onTap: () => unawaited(DI.coordinator.push(SyncPanelSheetRoute())),
      ),
    ),
  );
}
