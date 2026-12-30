import 'dart:async';

import 'package:bloc_signals_flutter/bloc_signals_flutter.dart';
import 'package:docs_example/config/di.dart';
import 'package:docs_example/design/design.dart';
import 'package:docs_example/features/sync/cubit/item_sync_state_store.dart';
import 'package:docs_example/features/sync/widgets/item_sync_state_builder.dart';
import 'package:docs_example/features/sync/widgets/sync_state_chip.dart';
import 'package:docs_example/features/sync_log/model/run_story.dart';
import 'package:docs_example/features/sync_log/views/sync_run_sheet_view.dart';
import 'package:docs_example/features/tables/cubit/tables_cubit.dart';
import 'package:docs_example/features/tables/data/feature_sync.dart';
import 'package:docs_example/features/tables/data/readings_sync.dart';
import 'package:docs_example/features/tables/model/row_words.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';
import 'package:offline_first_sync_drift/offline_first_sync_drift.dart'
    show OutboxEntry;

/// A button of the Tables page: its own work in place, blocked while
/// another button's runs ([AppBusyButton]).
Widget tableButton(
  BuildContext context,
  Future<void> Function() action,
  String label, {
  IconData? icon,
  bool filled = false,
}) {
  final busy = context.select<TablesCubit, bool>((cubit) => cubit.value.busy);
  return AppBusyButton(
    key: ValueKey(label),
    onPressed: action,
    blocked: busy,
    builder: (context, onPressed, busy) {
      final style = AppButtonStyles.compact(context);
      final text = Text(label);
      final progress = AppButtonProgress(
        busy: busy,
        child: Icon(icon ?? LucideIcons.play),
      );
      if (filled) {
        return FilledButton.icon(
          style: style,
          onPressed: onPressed,
          icon: progress,
          label: text,
        );
      }
      return OutlinedButton.icon(
        style: style,
        onPressed: onPressed,
        icon: progress,
        label: text,
      );
    },
  );
}

/// One row of a table, as the Tables page shows it: what it holds, its
/// version and device, where it stands — the session's chips, or the
/// readings' own — what the server holds when it was asked, what the last
/// sync did to it, and the buttons that change it here or elsewhere.
final class TableRowView extends StatelessWidget {
  const new({
    super.key,
    required this.rowKey,
    required this.title,
    required this.json,
    required this.updatedAt,
    required this.store,
    this.deviceId,
    this.self,
    this.leading,
    this.extraMeta = const [],
    this.extraActions = const [],
    this.depth = 0,
    this.deleted = false,
    this.editHere = 'Change here',
    this.editElsewhere = 'Change elsewhere',
    this.givenUp = false,
  });

  final RowKey rowKey;
  final String title;

  /// The row as it travels: what the server's version is compared with.
  final Map<String, Object?> json;
  final DateTime updatedAt;

  /// The session's chips.
  final ItemSyncStateStore store;

  /// The device that wrote this version, and this device.
  final String? deviceId;
  final String? self;
  final Widget? leading;
  final List<Widget> extraMeta;
  final List<Widget> extraActions;
  final int depth;
  final bool deleted;

  /// The words of the two buttons; `null` leaves one out.
  final String? editHere;
  final String? editElsewhere;

  /// Whether this row's edit was given up here, and the row is still what
  /// was typed: the server holds another version.
  final bool givenUp;

  @override
  Widget build(BuildContext context) {
    final cubit = context.read<TablesCubit>();
    final state = context.select<TablesCubit, _RowState>(
      (cubit) => (
        peek: cubit.value.peeks[rowKey],
        last: cubit.value.lastRunOf(rowKey),
        entry: cubit.value.readingEntries[rowKey.$2],
        wire: rowKey.$1 == FeatureKinds.readings ? cubit.value.wire : null,
      ),
    );
    final (kind, id) = rowKey;
    return AppTableRow(
      key: ValueKey('row $kind/$id'),
      title: title,
      leading: leading,
      depth: depth,
      deleted: deleted,
      status: kind == FeatureKinds.readings
          ? _ReadingChip(entry: state.entry, wire: state.wire)
          : givenUp
          ? const _GivenUpChip()
          : _SessionChip(store: store, kind: kind, id: id),
      meta: [
        Text('updated ${clockTime(updatedAt)}'),
        _DeviceStamp(device: deviceId, self: self),
        ...extraMeta,
      ],
      notes: [
        if (state.peek case final peek? when peek.isAbout(json))
          PeekNote(kind: kind, peek: peek, here: json),
        if (state.last case final last?
            when isTold(last.run.operations[last.index], last.run))
          OutcomeNote(last: last),
      ],
      actions: [
        if (editHere != null && cubit.editableHere(rowKey) && !deleted)
          tableButton(
            context,
            () => cubit.editHere(rowKey),
            editHere!,
            icon: LucideIcons.pencil,
          ),
        if (editElsewhere != null && !deleted)
          tableButton(
            context,
            () => cubit.editElsewhere(rowKey),
            editElsewhere!,
            icon: LucideIcons.monitorSmartphone,
          ),
        TextButton.icon(
          style: AppButtonStyles.compact(context),
          onPressed: () => unawaited(cubit.peek(rowKey, here: json)),
          icon: const Icon(LucideIcons.serverCog),
          label: const Text('Ask the server'),
        ),
        ...extraActions,
      ],
    );
  }
}

typedef _RowState = ({
  Peek? peek,
  LastRun? last,
  OutboxEntry? entry,
  ReadingsWire? wire,
});

/// The device that wrote a version, as a stamp: `this device`, `LAB`.
class _DeviceStamp extends StatelessWidget {
  const new({required this.device, required this.self});

  final String? device;
  final String? self;

  @override
  Widget build(BuildContext context) {
    final device = this.device;
    return AppStamp(
      device == null
          ? 'no device'
          : device == self
          ? 'this device'
          : device,
      icon: LucideIcons.smartphone,
      tone: device == null || device == self ? AppTone.neutral : AppTone.info,
    );
  }
}

/// Where a row of the session's engine stands: the chip the todos have.
class _SessionChip extends StatelessWidget {
  const new({required this.store, required this.kind, required this.id});

  final ItemSyncStateStore store;
  final String kind;
  final String id;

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
        dense: true,
      );
    },
  );
}

/// A row whose edit was given up here (`/app/tables/purge`): nothing waits
/// to be sent, and yet the server holds another version — "Synced" would
/// say the opposite of the peek (QA round 3's N9).
class _GivenUpChip extends StatelessWidget {
  const new();

  @override
  Widget build(BuildContext context) => const AppStatusChip(
    kind: AppStatusKind.offline,
    label: 'Given up here',
    tooltip:
        'Its edit was given up unsent: this device keeps what was typed, and '
        'the server holds another version — until a pull brings the '
        "server's next one, or a full resync.",
    dense: true,
  );
}

/// Where a reading stands: waiting in the outbox, waiting for the server's
/// Retry-After, refused, or sent.
class _ReadingChip extends StatelessWidget {
  const new({required this.entry, required this.wire});

  final OutboxEntry? entry;
  final ReadingsWire? wire;

  @override
  Widget build(BuildContext context) {
    final entry = this.entry;
    final wire = this.wire;
    final (AppStatusKind kind, String label, String tooltip) = switch (entry) {
      null => (AppStatusKind.synced, 'Synced', 'The server has this reading.'),
      _
          when wire?.waitingUntil != null &&
              wire!.waiting.contains(entry.entityId) =>
        (
          AppStatusKind.retrying,
          'Retrying at ${clockTime(wire.waitingUntil!)}',
          'The server answered 429 and said when to come back (Retry-After): '
              'the batch waits that long, not its own backoff.',
        ),
      _ when entry.tryCount >= 5 => (
        AppStatusKind.error,
        'Stuck',
        entry.lastError ?? 'Refused until the retry budget ran out.',
      ),
      _ when entry.tryCount > 0 => (
        AppStatusKind.error,
        'Refused ${entry.tryCount} of 5',
        entry.lastError ?? 'The server refused it.',
      ),
      _ => (
        AppStatusKind.queued,
        'Waiting to be sent',
        'Queued here; the readings\' engine sends it in a batch.',
      ),
    };
    return AppStatusChip(
      kind: kind,
      label: label,
      tooltip: tooltip,
      dense: true,
    );
  }
}

/// What the server holds for a row — the peek, read on demand.
final class PeekNote extends StatelessWidget {
  const new({
    super.key,
    required this.kind,
    required this.peek,
    required this.here,
  });

  final String kind;
  final Peek peek;

  /// The row as this device has it.
  final Map<String, Object?> here;

  @override
  Widget build(BuildContext context) => AppPending(
    pending: peek.state == PeekState.loading,
    label: 'Asking the server',
    builder: (context) => _note(context),
  );

  Widget _note(BuildContext context) {
    final record = peek.record;
    final differing = record == null
        ? const <String>[]
        : differingFields(here, record);
    final (AppTone tone, String text) = switch (peek.state) {
      PeekState.found => (
        differing.isEmpty ? AppTone.positive : AppTone.caution,
        '${describe(kind, record!)} · updated '
            '${clockTime(DateTime.parse('${record['updated_at']}'))} · '
            '${record['device_id'] ?? 'no device'}\n'
            '${differing.isEmpty ? 'The same as here.' : 'Not what this device has: ${differing.join(', ')}.'}',
      ),
      PeekState.missing => (
        AppTone.neutral,
        'The server has no live record of it: it was never sent, or it was '
            'deleted there.',
      ),
      PeekState.failed => (
        AppTone.negative,
        'The server could not be asked: ${peek.error}',
      ),
      PeekState.loading => (AppTone.info, ''),
    };
    return AppTableNote(
      key: const ValueKey('peek'),
      label: peek.at == null
          ? 'The server'
          : 'The server, at ${clockTime(peek.at!)}',
      tone: tone,
      child: Text(text),
    );
  }
}

/// What the last sync that touched a row did to it — the sync log's story
/// of that record — and the way to its run.
final class OutcomeNote extends StatelessWidget {
  const new({super.key, required this.last});

  final LastRun last;

  @override
  Widget build(BuildContext context) {
    final (:run, :index) = last;
    final story = storyOf(run.operations[index], run);
    final lines = outcomeLines(story);
    return AppTableNote(
      label: '${runTitle(run)} · ${clockTime(run.startedAt)}',
      tone: toneOf(story.mood),
      action: TextButton.icon(
        style: AppButtonStyles.compact(context),
        onPressed: () => unawaited(
          DI.coordinator.push(
            SyncRunSheetRoute(
              runId: run.id,
              queries: {
                if (run.operations.length > 1)
                  SyncRunSheetRoute.pageKey: '${index + 1}',
              },
            ),
          ),
        ),
        icon: const Icon(LucideIcons.history),
        label: const Text('See the run'),
      ),
      child: Text([story.headline, ...lines].join('\n')),
    );
  }
}
