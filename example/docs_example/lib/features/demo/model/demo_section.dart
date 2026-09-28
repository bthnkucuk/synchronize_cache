import 'package:flutter/widgets.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

/// Where the window's navigation puts a section: the demo itself, or the
/// tools that look inside it.
enum DemoSectionGroup {
  demo('Demo'),
  inside('Look inside');

  const new(this.title);

  /// The group's title over its sections in the sidebar.
  final String title;
}

/// A section of the demo: a pinned tab of its window, an entry of its
/// sidebar or bottom bar. Every tab belongs to one — a todo to the todos —
/// and the navigation selects the section of the tab on screen.
enum DemoSection {
  todos(
    label: 'Todos',
    icon: LucideIcons.listTodo,
    selectedIcon: LucideIcons.listChecks,
    group: DemoSectionGroup.demo,
  ),
  notes(
    label: 'Notes',
    icon: LucideIcons.stickyNote,
    selectedIcon: LucideIcons.notebookPen,
    group: DemoSectionGroup.demo,
  ),
  search(
    label: 'Search',
    icon: LucideIcons.search,
    selectedIcon: LucideIcons.searchCheck,
    group: DemoSectionGroup.demo,
  ),
  lab(
    label: 'Lab',
    icon: LucideIcons.flaskConical,
    selectedIcon: LucideIcons.flaskConical,
    group: DemoSectionGroup.inside,
  ),
  syncLog(
    label: 'Sync log',
    icon: LucideIcons.history,
    selectedIcon: LucideIcons.history,
    group: DemoSectionGroup.inside,
  );

  const new({
    required this.label,
    required this.icon,
    required this.selectedIcon,
    required this.group,
  });

  final String label;
  final IconData icon;
  final IconData selectedIcon;
  final DemoSectionGroup group;

  /// What the navigation reports when the section is picked.
  String get id => name;

  /// The section [id] names, or null.
  static DemoSection? byId(String id) => values.asNameMap()[id];
}
