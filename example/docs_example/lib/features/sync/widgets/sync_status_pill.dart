import 'dart:async';

import 'package:bloc_signals_flutter/bloc_signals_flutter.dart';
import 'package:docs_example/design/design.dart';
import 'package:docs_example/features/session/data/session.dart';
import 'package:docs_example/features/sync/cubit/sync_status_cubit.dart';
import 'package:flutter/material.dart';

/// The masthead's word on sync — Online, Offline, Syncing or "Sync failed",
/// and how many changes wait — as the design's status pill, with the reason
/// in its tooltip. A tap syncs now; how it went is a toast, sent by the
/// cubit and shown by the app's toast chrome.
///
/// Every pill has its own [SyncStatusCubit] over the session's sync, so a
/// screen pushed over the tabs shows the same status without sharing a
/// provider with them.
final class SyncStatusPill extends StatelessWidget {
  const new({super.key, required this.session});

  final Session session;

  @override
  Widget build(BuildContext context) => BlocSignalProvider<SyncStatusCubit>(
    key: ObjectKey(session),
    create: (_) => SyncStatusCubit.of(session.sync),
    child: BlocSignalBuilder<SyncStatusCubit, SyncStatus>(
      builder: (context, status) => Tooltip(
        message: status.detail,
        child: AppStatusPill(
          connection: switch (status.health) {
            SyncHealth.online => AppConnection.online,
            SyncHealth.offline => AppConnection.offline,
            SyncHealth.syncing => AppConnection.syncing,
            SyncHealth.error => AppConnection.error,
          },
          pending: status.queued,
          // A phone's masthead also holds the search: the lamp and the
          // count, the words in the tooltip.
          compact: AppWindowSize.of(context) == AppWindowSize.compact,
          onTap: () => unawaited(context.read<SyncStatusCubit>().syncNow()),
        ),
      ),
    ),
  );
}
