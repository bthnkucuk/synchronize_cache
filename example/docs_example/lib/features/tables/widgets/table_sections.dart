import 'package:bloc_signals_flutter/bloc_signals_flutter.dart';
import 'package:docs_example/config/di.dart';
import 'package:docs_example/design/design.dart';
import 'package:docs_example/features/cases/data/case_sync.dart';
import 'package:docs_example/features/session/data/session.dart';
import 'package:docs_example/features/sync/cubit/item_sync_state_store.dart';
import 'package:docs_example/features/tables/cubit/tables_cubit.dart';
import 'package:docs_example/features/tables/data/feature_sync.dart';
import 'package:docs_example/features/tables/model/table_catalogue.dart';
import 'package:docs_example/features/tables/views/tables_purge_dialog_view.dart';
import 'package:docs_example/features/tables/widgets/table_rows.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

/// One table of the page — [table]'s head, its features, its buttons, and
/// its rows on this device.
final class TableSectionView extends StatelessWidget {
  const new({super.key, required this.table, required this.session});

  final ShownTable table;
  final Session session;

  @override
  Widget build(
    BuildContext context,
  ) => BlocSignalBuilder<TablesCubit, TablesState>(
    builder: (context, state) => AppPending(
      pending: !state.read.contains(table.kind),
      label: 'Reading ${table.kind}',
      builder: (context) => switch (table.kind) {
        CaseKinds.tags ||
        CaseKinds.preferences ||
        CaseKinds.progress ||
        CaseKinds.counters => _StrategyTable(table: table, session: session),
        FeatureKinds.checklists => _Checklists(table: table, session: session),
        FeatureKinds.readings => _Readings(table: table, session: session),
        FeatureKinds.labels => _Labels(table: table, session: session),
        _ => const SizedBox.shrink(),
      },
    ),
  );
}

/// The head of [table]'s section: its badges, its sentence, and what each
/// of its features is.
AppTableSection _section(
  BuildContext context,
  ShownTable table, {
  required List<Widget> rows,
  required int count,
  List<Widget> actions = const [],
  String? empty,
}) => AppTableSection(
  key: ValueKey('section ${table.kind}'),
  name: table.kind,
  count: count,
  badges: [
    for (final badge in table.badges)
      AppStamp(
        badge,
        tone: table.group == TableGroup.conflicts
            ? AppTone.conflict
            : AppTone.accent,
        icon: table.group == TableGroup.conflicts ? LucideIcons.gitMerge : null,
      ),
  ],
  sentence: table.sentence,
  features: [
    for (final feature in table.features)
      (
        feature.caseId == null
            ? feature.name
            : '${feature.name} · ${feature.caseId}',
        feature.sentence,
      ),
  ],
  actions: actions,
  rows: rows,
  empty: empty,
);

/// "…and N more", for a table that holds more rows than the page shows.
Widget _more(BuildContext context, int more) => Padding(
  padding: const .all(AppTokens.spaceMd),
  child: Text(
    '…and ${counted(more, 'more row')} on this device: the page shows the '
    'case\'s own and the newest.',
    style: AppTypography.of(context).data
        .copyWith(color: AppColors.of(context).inkMuted),
  ),
);

/// A conflict-strategy table: its rows, the case's own first.
class _StrategyTable extends StatelessWidget {
  const new({required this.table, required this.session});

  final ShownTable table;
  final Session session;

  @override
  Widget build(BuildContext context) {
    final cubit = context.read<TablesCubit>();
    final state = cubit.value;
    final store = session.sync.itemStates;
    final self = cubit.device;
    final List<Widget> all = switch (table.kind) {
      CaseKinds.tags => [
        for (final tag in state.tags)
          TableRowView(
            rowKey: (table.kind, tag.id),
            title: tag.name,
            json: tag.toJson(),
            updatedAt: tag.updatedAt,
            deviceId: tag.deviceId,
            self: self,
            store: store,
            deleted: tag.deletedAt != null || tag.deletedAtLocal != null,
            editHere: 'Rename here',
            editElsewhere: 'Rename elsewhere',
          ),
      ],
      CaseKinds.preferences => [
        for (final preference in state.preferences)
          TableRowView(
            rowKey: (table.kind, preference.id),
            title:
                'theme ${preference.theme} · compact '
                '${preference.compact ? 'on' : 'off'} · notifications '
                '${preference.notifications ? 'on' : 'off'}',
            json: preference.toJson(),
            updatedAt: preference.updatedAt,
            deviceId: preference.deviceId,
            self: self,
            store: store,
            editHere: 'Toggle compact here',
            editElsewhere: 'Change theme elsewhere',
          ),
      ],
      CaseKinds.progress => [
        for (final progress in state.progress)
          TableRowView(
            rowKey: (table.kind, progress.id),
            title:
                '${progress.title}: page ${progress.page} of ${progress.pages}',
            json: progress.toJson(),
            updatedAt: progress.updatedAt,
            deviceId: progress.deviceId,
            self: self,
            store: store,
            editHere: 'Read 10 pages here',
            editElsewhere: 'Read 25 elsewhere',
          ),
      ],
      _ => [
        for (final counter in state.counters)
          TableRowView(
            rowKey: (table.kind, counter.id),
            title:
                '${counter.name}: ${counter.total} — '
                '${[for (final MapEntry(:key, :value) in counter.counts.entries) '$key $value'].join(' · ')}',
            json: counter.toJson(),
            updatedAt: counter.updatedAt,
            deviceId: counter.deviceId,
            self: self,
            store: store,
            editHere: '+1 here',
            editElsewhere: '+2 elsewhere',
          ),
      ],
    };
    final shown = all.take(TablesCubit.shownRows).toList();
    return _section(
      context,
      table,
      count: all.length,
      rows: [
        ...shown,
        if (all.length > shown.length)
          _more(context, all.length - shown.length),
      ],
      actions: [
        if (table.kind == CaseKinds.tags)
          tableButton(
            context,
            cubit.setUpCases,
            'Set up the conflict tables',
            icon: LucideIcons.wandSparkles,
          ),
        if (table.kind == CaseKinds.progress) _Skew(skew: state.skew),
      ],
      empty:
          'No rows on this device yet. "Set up the conflict tables" adds the '
          'cases\' records and sends them.',
    );
  }
}

/// How far this device's clock is off — what lastWriteWins compares.
class _Skew extends StatelessWidget {
  const new({required this.skew});

  final Duration skew;

  @override
  Widget build(BuildContext context) => SegmentedButton<Duration>(
    showSelectedIcon: false,
    segments: const [
      ButtonSegment(
        value: Duration(hours: -2),
        label: Text('Clock 2 h behind'),
      ),
      ButtonSegment(value: Duration.zero, label: Text('On time')),
      ButtonSegment(value: Duration(hours: 2), label: Text('2 h ahead')),
    ],
    selected: {skew},
    onSelectionChanged: (picked) =>
        context.read<TablesCubit>().setSkew(picked.first),
  );
}

/// The checklists and, under each, its items.
class _Checklists extends StatelessWidget {
  const new({required this.table, required this.session});

  final ShownTable table;
  final Session session;

  @override
  Widget build(BuildContext context) {
    final cubit = context.read<TablesCubit>();
    final state = cubit.value;
    final ItemSyncStateStore store = session.sync.itemStates;
    final self = cubit.device;
    final rows = <Widget>[];
    for (final (:checklist, :items) in state.checklists) {
      final deletedHere = checklist.deletedAtLocal != null;
      final deletedThere = checklist.deletedAt != null;
      rows.add(
        TableRowView(
          rowKey: (FeatureKinds.checklists, checklist.id),
          title: checklist.title,
          json: checklist.toJson(),
          updatedAt: checklist.updatedAt,
          deviceId: checklist.deviceId,
          self: self,
          store: store,
          deleted: deletedHere || deletedThere,
          leading: const Icon(LucideIcons.listChecks, size: AppTokens.iconSm),
          editHere: 'Rename here',
          editElsewhere: 'Rename elsewhere',
          extraMeta: [
            Text('${items.length} ${items.length == 1 ? 'item' : 'items'}'),
            if (deletedHere)
              const AppStamp('Deleted here', tone: AppTone.caution)
            else if (deletedThere)
              const AppStamp('Tombstone', tone: AppTone.neutral),
          ],
          extraActions: [
            if (!deletedHere && !deletedThere) ...[
              tableButton(
                context,
                () => cubit.deleteChecklistHere(checklist.id),
                'Delete here',
                icon: LucideIcons.trash2,
              ),
              tableButton(
                context,
                () => cubit.deleteChecklistElsewhere(checklist.id),
                'Delete elsewhere',
                icon: LucideIcons.trash,
              ),
            ],
            if (deletedThere && !deletedHere)
              tableButton(
                context,
                () => cubit.restoreChecklist(checklist.id),
                'Restore',
                icon: LucideIcons.undo2,
              ),
          ],
        ),
      );
      for (final item in items) {
        rows.add(
          TableRowView(
            rowKey: (FeatureKinds.checklistItems, item.id),
            title: item.title,
            json: item.toJson(),
            updatedAt: item.updatedAt,
            deviceId: item.deviceId,
            self: self,
            store: store,
            depth: 1,
            deleted: item.isDeleted,
            leading: Icon(
              item.done ? LucideIcons.squareCheck : LucideIcons.square,
              size: AppTokens.iconSm,
            ),
            editHere: item.done ? 'Untick here' : 'Tick here',
            editElsewhere: item.done ? 'Untick elsewhere' : 'Tick elsewhere',
            extraMeta: [
              Text(
                'key (${item.checklistId.substring(0, 8)}…, ${item.position})',
              ),
            ],
          ),
        );
      }
    }
    return _section(
      context,
      table,
      count: state.checklists.length,
      rows: rows,
      actions: [
        tableButton(
          context,
          cubit.addChecklist,
          'Add a checklist',
          icon: LucideIcons.listPlus,
        ),
        tableButton(
          context,
          cubit.sendNow,
          'Send now',
          icon: LucideIcons.cloudUpload,
        ),
        tableButton(
          context,
          cubit.getChanges,
          'Get changes',
          icon: LucideIcons.cloudDownload,
        ),
        tableButton(
          context,
          cubit.purgeServerTombstones,
          'The server forgets its tombstones',
          icon: LucideIcons.eraser,
        ),
        tableButton(
          context,
          cubit.fullResyncClearing,
          'Full resync, every table cleared first',
          icon: LucideIcons.refreshCcwDot,
        ),
      ],
      empty: 'No checklist on this device yet: add one.',
    );
  }
}

/// The readings, the newest first, and what their last send took.
class _Readings extends StatelessWidget {
  const new({required this.table, required this.session});

  final ShownTable table;
  final Session session;

  @override
  Widget build(BuildContext context) {
    final cubit = context.read<TablesCubit>();
    final state = cubit.value;
    final readings = state.readings;
    final shown = readings.take(TablesCubit.shownRows).toList();
    final send = state.lastSend;
    // The readings the server refused wait here, not in the sync panel's
    // count: only "Send the readings" sends them (QA round 4, N32). A
    // refusal is a counted failure; a wait for the connection is none.
    final refused = state.readingEntries.values
        .where((entry) => entry.tryCount > 0)
        .length;
    return _section(
      context,
      table,
      count: readings.length,
      rows: [
        if (send != null)
          Padding(
            padding: const .all(AppTokens.spaceMd),
            child: AppTableNote(
              label: 'The last send',
              tone: send.rejected.isEmpty ? AppTone.positive : AppTone.caution,
              child: Text(send.summary),
            ),
          ),
        if (refused > 0)
          Padding(
            padding: const .fromLTRB(
              AppTokens.spaceMd,
              0,
              AppTokens.spaceMd,
              AppTokens.spaceMd,
            ),
            child: AppTableNote(
              label: '$refused refused — fix and retry',
              tone: AppTone.caution,
              child: Text(
                'The server refused ${refused == 1 ? 'it' : 'them'}: '
                '${refused == 1 ? 'it stays' : 'they stay'} queued on this '
                'device, and only Send the readings tries again — the sync '
                "panel's Send now does not send the readings, nor counts "
                "them. A reading refused as out of range is refused again "
                'until its value is fixed.',
              ),
            ),
          ),
        for (final reading in shown)
          TableRowView(
            rowKey: (FeatureKinds.readings, reading.id),
            title: '${reading.sensor} ${reading.value.toStringAsFixed(1)}',
            json: reading.toJson(),
            updatedAt: reading.updatedAt,
            deviceId: reading.deviceId,
            self: cubit.device,
            store: session.sync.itemStates,
            editHere: null,
            editElsewhere: null,
          ),
        if (readings.length > shown.length)
          _more(context, readings.length - shown.length),
      ],
      actions: [
        tableButton(
          context,
          cubit.addReadings,
          'Add 20 readings',
          icon: LucideIcons.thermometer,
        ),
        tableButton(
          context,
          () => cubit.addReadings(withRefusals: true),
          'Add 20, two out of range',
          icon: LucideIcons.triangleAlert,
        ),
        tableButton(
          context,
          cubit.throttleReadings,
          'Answer the next send 429',
          icon: LucideIcons.hourglass,
        ),
        tableButton(
          context,
          cubit.sendReadings,
          'Send the readings',
          icon: LucideIcons.send,
          filled: true,
        ),
      ],
      empty: 'No readings on this device yet: add twenty.',
    );
  }
}

/// The labels, by name.
class _Labels extends StatelessWidget {
  const new({required this.table, required this.session});

  final ShownTable table;
  final Session session;

  static AppTone _tone(String colour) => switch (colour) {
    'lime' => AppTone.positive,
    'sky' => AppTone.info,
    'orange' => AppTone.caution,
    'pink' => AppTone.conflict,
    'putty' => AppTone.neutral,
    _ => AppTone.accent,
  };

  @override
  Widget build(BuildContext context) {
    final cubit = context.read<TablesCubit>();
    final state = cubit.value;
    final colors = AppColors.of(context);
    return _section(
      context,
      table,
      count: state.labels.length,
      rows: [
        for (final label in state.labels)
          TableRowView(
            rowKey: (FeatureKinds.labels, label.id),
            title: label.name,
            json: label.toJson(),
            updatedAt: label.updatedAt,
            deviceId: label.deviceId,
            self: cubit.device,
            store: session.sync.itemStates,
            deleted: label.deletedAt != null || label.deletedAtLocal != null,
            leading: Container(
              width: AppTokens.iconSm,
              height: AppTokens.iconSm,
              decoration: AppDecorations.sticker(colors, _tone(label.colour)),
            ),
            extraMeta: [
              Text('colour ${label.colour}'),
              if (label.note.isNotEmpty) Text('note “${label.note}”'),
            ],
            editHere: 'New colour here',
            editElsewhere: 'Note elsewhere',
            givenUp: state.gaveUp(label.id, label.updatedAt),
          ),
      ],
      actions: [
        tableButton(
          context,
          cubit.addLabel,
          'Add a label',
          icon: LucideIcons.tag,
        ),
        tableButton(
          context,
          cubit.sendNow,
          'Send now',
          icon: LucideIcons.cloudUpload,
        ),
        tableButton(
          context,
          () => cubit.giveUpOldLabelEdits(
            () => DI.coordinator.push<int>(TablesPurgeDialogRoute()),
          ),
          'Give up on edits older than a minute…',
          icon: LucideIcons.eraser,
        ),
      ],
      empty: 'No label on this device yet: add one.',
    );
  }
}
