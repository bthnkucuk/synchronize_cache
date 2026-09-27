import 'package:docs_example/core/message/message.dart';
import 'package:docs_example/features/sync/model/failure_reason.dart';
import 'package:equatable/equatable.dart';
import 'package:offline_first_sync_drift/offline_first_sync_drift.dart';

/// What a "sync now" says about how it went: a toast, sent through the
/// `MessageSink` by `SyncStatusCubit.syncNow`.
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

/// The run did not get through; the changes stay in the outbox.
final class SyncFailedMessage extends SyncMessage {
  new(Object error)
    : super(
        'Sync failed — your changes are still queued',
        detail: describeFailure(SyncErrorInfo.fromError(error)).words,
        importance: MessageImportance.error,
        message: '$error',
        code: 'sync-failed',
      );
}
