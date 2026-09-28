import 'package:docs_example/design/design.dart';
import 'package:flutter/widgets.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

/// A todo's priority as a stamp: "P1" tomato — the most urgent — to "P5"
/// putty.
final class PriorityStamp extends StatelessWidget {
  const new(this.priority, {super.key});

  final int priority;

  /// The tone of [priority].
  static AppTone toneOf(int priority) => switch (priority) {
    1 => AppTone.negative,
    2 => AppTone.caution,
    3 => AppTone.info,
    4 => AppTone.positive,
    _ => AppTone.neutral,
  };

  /// [priority] in words, for a diff or a screen reader.
  static String describe(int priority) => switch (priority) {
    1 => '1 (highest)',
    2 => '2 (high)',
    3 => '3 (medium)',
    4 => '4 (low)',
    5 => '5 (lowest)',
    _ => '$priority',
  };

  @override
  Widget build(BuildContext context) => Semantics(
    label: 'Priority ${describe(priority)}',
    excludeSemantics: true,
    child: AppStamp('P$priority', tone: toneOf(priority)),
  );
}

/// When a todo is due, as a stamp: tomato once it is overdue, orange on
/// the day, putty before.
final class DueDateStamp extends StatelessWidget {
  const new(this.dueDate, {super.key, this.now});

  final DateTime dueDate;

  /// Today, for a test; the clock otherwise.
  final DateTime? now;

  /// `28/9/2026`: a due date is read, not computed with.
  static String format(DateTime date) {
    final local = date.toLocal();
    return '${local.day}/${local.month}/${local.year}';
  }

  @override
  Widget build(BuildContext context) {
    final local = dueDate.toLocal();
    final today = (now ?? DateTime.now()).toLocal();
    final sameDay =
        local.year == today.year &&
        local.month == today.month &&
        local.day == today.day;
    final overdue = !sameDay && local.isBefore(today);
    return AppStamp(
      sameDay ? 'Due today' : 'Due ${format(local)}',
      icon: LucideIcons.calendar,
      tone: overdue
          ? AppTone.negative
          : sameDay
          ? AppTone.caution
          : AppTone.neutral,
    );
  }
}
