import 'package:docs_example/core/message/message.dart';
import 'package:docs_example/features/sync/model/failure_reason.dart';
import 'package:docs_example/features/sync/model/last_sync.dart';
import 'package:equatable/equatable.dart';
import 'package:offline_first_sync_drift/offline_first_sync_drift.dart';

/// What a sync says about how it went: a toast sent by
/// `SyncStatusCubit.syncNow`, or the message a run leaves in
/// `SyncService`'s state for the screen that asked for it.
sealed class SyncMessage extends Message with HasToastDetail, Equatable {
  new(
    super.localized, {
    required this.detail,
    required super.importance,
    super.message,
    super.code,
  });

  @override
  final String detail;

  @override
  List<Object?> get props => [...baseProps, detail];
}

/// The run went through.
final class SyncedMessage extends SyncMessage {
  new(SyncStats stats)
    : super(
        'Synced',
        detail: '${stats.pushed} sent, ${stats.pulled} received',
        importance: MessageImportance.success,
        code: 'synced',
      );
}

/// A run somebody asked for — a button of the sync panel — went through;
/// how it went, and the first thing that went wrong on the way, if anything
/// did.
final class SyncRanMessage extends SyncMessage {
  new(LastSyncSummary summary)
    : super(
        '${summary.what} finished',
        detail: [
          summary.counts,
          ?summary.firstError?.words,
          if (summary.stuckOps > 0) '${summary.stuckOps} stuck',
        ].join(' — '),
        importance: summary.isClean
            ? MessageImportance.success
            : MessageImportance.warning,
        code: 'sync-ran',
      );
}

/// The run did not get through; the changes stay in the outbox. [what] is
/// the run: `Sync`, `Send now`, …
final class SyncFailedMessage extends SyncMessage {
  new(Object error, {String what = 'Sync'})
    : super(
        '$what failed — your changes are still queued',
        detail: describeFailure(SyncErrorInfo.fromError(error)).words,
        importance: MessageImportance.error,
        message: '$error',
        code: 'sync-failed',
      );
}

/// A button that sends, pressed in a tab that follows: the tab of this
/// device that runs the sync was asked to run it ([what]: `Send now`, …).
final class SyncAskedMessage extends SyncMessage {
  new(String what)
    : super(
        '$what: asked the tab that runs the sync',
        detail:
            'Another tab of this device runs the sync of this user, and asks '
            'the conflicts there: this one sends nothing itself.',
        importance: MessageImportance.info,
        code: 'sync-asked',
      );
}
