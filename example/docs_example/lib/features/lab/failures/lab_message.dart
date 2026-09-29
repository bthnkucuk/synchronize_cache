import 'package:docs_example/core/message/message.dart';
import 'package:equatable/equatable.dart';

/// What the lab tells a user about what its buttons did.
sealed class LabMessage extends Message with HasToastDetail, Equatable {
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

/// A button of the lab did what it says: armed an experiment, played the
/// other device. [next] is what to do now, when there is something.
final class LabDoneMessage extends LabMessage {
  new(super.localized, {String next = ''})
    : super(
        detail: next,
        importance: MessageImportance.success,
        code: 'lab-done',
      );
}

/// There is nothing for the button to act on yet — no todo, no note.
final class LabNeedsMessage extends LabMessage {
  new(super.localized, {required super.detail})
    : super(importance: MessageImportance.info, code: 'lab-needs');
}

/// A button of the lab could not do what it says: the server refused, or
/// could not be asked.
final class LabFailedMessage extends LabMessage {
  new(String what, Object error)
    : super(
        '$what did not work',
        detail: '$error',
        importance: MessageImportance.error,
        message: '$error',
        code: 'lab-failed',
      );
}

/// A button of the lab did part of what it says: the server took some of it
/// and refused the rest — "18 of 20 readings sent — 2 refused", not "did
/// not work" (QA round 3's N11). [detail] says what it took.
final class LabPartlyMessage extends LabMessage {
  new(super.localized, {required super.detail})
    : super(importance: MessageImportance.warning, code: 'lab-partly');
}
