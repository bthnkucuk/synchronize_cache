import 'package:flutter/widgets.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

/// Where the window's navigation puts a section: the demo itself, or the
/// tools that look inside it.
enum DemoSectionGroup {
  demo('Demo'),
  inside('Look inside', icon: LucideIcons.telescope);

  const new(this.title, {this.icon});

  /// The group's title over its sections in the sidebar.
  final String title;

  /// On a phone, a group with an icon is one entry of the window's bottom
  /// bar — its [title] and this icon — which opens a sheet of its sections
  /// (`/app/inside`): the bar keeps to five entries however many sections
  /// the group gets. Without one, each of its sections is an entry.
  final IconData? icon;

  /// What the bottom bar reports when the group's entry is picked.
  String get id => 'group-$name';

  /// Its sections, in the navigation's order.
  List<DemoSection> get sections => [
    for (final section in DemoSection.values)
      if (section.group == this) section,
  ];

  /// The group [id] names, or null.
  static DemoSectionGroup? byId(String id) {
    for (final group in values) {
      if (group.id == id) return group;
    }
    return null;
  }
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
  ),
  tables(
    label: 'Tables',
    icon: LucideIcons.table2,
    selectedIcon: LucideIcons.table2,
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
