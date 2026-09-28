import 'package:docs_example/core/message/message.dart';
import 'package:equatable/equatable.dart';

/// What the demo tells a user about their todos and notes.
sealed class ItemMessage extends Message with HasToastDetail, Equatable {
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

/// An item was deleted on this device; the server learns it at the next
/// sync.
final class ItemDeletedMessage extends ItemMessage {
  new(String title)
    : super(
        'Deleted “$title” here',
        detail: 'The server still has it until the delete is sent.',
        importance: MessageImportance.success,
        code: 'item-deleted',
      );
}

/// Something done to an item did not work — marking it done, deleting it.
/// [what] says what, in words: `Marking “Buy milk” done`.
final class ItemFailedMessage extends ItemMessage {
  new(String what, Object error)
    : super(
        '$what did not work',
        detail: '$error',
        importance: MessageImportance.error,
        message: '$error',
        code: 'item-failed',
      );
}

/// A conflict was settled; what goes out next.
final class ConflictSettledMessage extends ItemMessage {
  new(String title, {required String how})
    : super(
        'Settled: “$title”',
        detail: how,
        importance: MessageImportance.success,
        code: 'conflict-settled',
      );
}
