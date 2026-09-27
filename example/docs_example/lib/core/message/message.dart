import 'package:flutter/foundation.dart' show immutable;

// No widgets here, as in ire's toastz: rendering (`showToast`) is in
// message_toast.dart and the delivery channel in message_sink.dart, so a
// domain class can import this file alone.

/// How loudly a message is presented. [empty] is a message that never
/// shows: the initial state of the one place that shows them.
enum MessageImportance { info, success, warning, error, empty }

/// Everything the app can put in front of a user as a toast or an inline
/// notice, and everything a domain layer can hand back as a failure — one
/// type, ire's `Message`.
///
/// Subclass it per failure and hand the text to `super`: the text is a
/// field, resolved when the message is made.
@immutable
class Message {
  const new(
    this.localized, {
    this.importance = MessageImportance.error,
    this.message,
    this.code,
  });

  /// The text a user reads.
  final String localized;

  /// Raw diagnostic text — a server's error string, an exception. For the
  /// log; never shown. Kept apart from [localized] because the raw wording
  /// is what makes a failure debuggable afterwards.
  final String? message;

  /// A stable machine-readable identifier (`sign-in-failed`, …), owned by
  /// whoever made the message.
  final String? code;

  final MessageImportance importance;

  /// Spread this in a subclass that adds fields and mixes in `Equatable`, so
  /// the base fields stay part of equality:
  ///
  /// ```dart
  /// @override
  /// List<Object?> get props => [...baseProps, detail];
  /// ```
  List<Object?> get baseProps => [localized, message, code, importance];

  /// Value equality, with [runtimeType]: two message types that happen to
  /// say the same thing are not the same message.
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is Message &&
          runtimeType == other.runtimeType &&
          localized == other.localized &&
          message == other.message &&
          code == other.code &&
          importance == other.importance;

  @override
  int get hashCode =>
      Object.hash(runtimeType, localized, message, code, importance);

  @override
  String toString() =>
      '$runtimeType(code: $code, importance: $importance, '
      'localized: $localized)';
}

/// A message with a second line for its toast — the design's toasts have
/// one (`AppToast.show(detail:)`). ire's `HasToastTrailing`, for a detail.
mixin HasToastDetail on Message {
  String get detail;
}

/// A message that never shows.
const emptyMessage = Message('', importance: MessageImportance.empty);
