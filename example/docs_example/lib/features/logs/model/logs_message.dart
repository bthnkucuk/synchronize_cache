import 'package:docs_example/core/message/message.dart';
import 'package:equatable/equatable.dart';

/// What the log's actions say about how they went: toasts, sent through
/// the `MessageSink` by the log's cubits.
sealed class LogsMessage extends Message with HasToastDetail, Equatable {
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

/// Lines went to the clipboard.
final class LogsCopiedMessage extends LogsMessage {
  new(int count)
    : super(
        count == 1 ? 'Copied the line' : 'Copied $count lines',
        detail: 'As text, the way a download of them reads.',
        importance: MessageImportance.success,
        code: 'logs-copied',
      );
}

/// Lines were saved as a file.
final class LogsSavedMessage extends LogsMessage {
  new(int count, {required String file, required String where})
    : super(
        count == 1 ? 'Saved 1 line' : 'Saved $count lines',
        detail: '$file, in $where.',
        importance: MessageImportance.success,
        code: 'logs-saved',
      );
}

/// The log was emptied.
final class LogsClearedMessage extends LogsMessage {
  new(int count)
    : super(
        'The log is empty',
        detail: count == 1 ? '1 line went.' : '$count lines went.',
        importance: MessageImportance.info,
        code: 'logs-cleared',
      );
}

/// An action on the log did not go through.
final class LogsFailedMessage extends LogsMessage {
  new(String action, Object error)
    : super(
        'Could not $action',
        detail: 'Nothing was lost; try again.',
        importance: MessageImportance.error,
        message: '$error',
        code: 'logs-failed',
      );
}
