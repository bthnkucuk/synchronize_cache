import 'dart:async';

import 'package:docs_example/config/di.dart';
import 'package:docs_example/design/design.dart';
import 'package:docs_example/features/sync/cubit/item_sync_state_store.dart';
import 'package:docs_example/features/sync/model/item_sync_state.dart';
import 'package:docs_example/features/sync/views/item_sync_sheet_view.dart';
import 'package:docs_example/features/sync/widgets/item_sync_state_builder.dart';
import 'package:flutter/widgets.dart';

/// The design's chip for [status]: its kind, and the item's own words.
///
/// "Only on this device", "Changes not sent yet" and "Delete not sent yet"
/// are all queued — one sky chip, three sentences; a stuck item is an
/// error, "Stuck".
(AppStatusKind, String) chipOf(ItemSyncStatus status) => switch (status) {
  ItemSyncStatus.synced => (AppStatusKind.synced, status.label),
  ItemSyncStatus.onlyOnThisDevice ||
  ItemSyncStatus.changesNotSent ||
  ItemSyncStatus.deleteNotSent => (AppStatusKind.queued, status.label),
  ItemSyncStatus.waitingToRetry => (AppStatusKind.retrying, status.label),
  ItemSyncStatus.stuck => (AppStatusKind.error, status.label),
  ItemSyncStatus.conflict => (AppStatusKind.conflict, status.label),
};

/// The small chip on every row saying where that one item stands between
/// this device and the server — the thing the whole demo is about: sync is
/// invisible until something goes wrong, and a chip per item makes "saved
/// here" and "saved everywhere" two different, visible facts.
///
/// Its tooltip explains the state; a tap opens the item's story, "What
/// happens next?" — a sheet route ([ItemSyncSheetRoute]).
final class SyncStateChip extends StatelessWidget {
  const new({
    super.key,
    required this.store,
    required this.kind,
    required this.id,
    this.dense = true,
  });

  final ItemSyncStateStore store;

  /// `todos` or `notes`.
  final String kind;
  final String id;
  final bool dense;

  @override
  Widget build(BuildContext context) => ItemSyncStateBuilder(
    store: store,
    kind: kind,
    id: id,
    builder: (context, state) {
      final (chip, label) = chipOf(state.status);
      return AppStatusChip(
        kind: chip,
        label: label,
        tooltip: state.status.explanation,
        dense: dense,
        onTap: () => unawaited(
          DI.coordinator.push(ItemSyncSheetRoute(kind: kind, id: id)),
        ),
      );
    },
  );
}
