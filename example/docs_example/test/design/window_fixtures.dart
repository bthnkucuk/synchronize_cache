import 'package:docs_example/design/design.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

/// The demo's sections as the window's navigation shows them: counts on
/// the todos (3 waiting, 1 conflict) and the notes (1 waiting).
const demoSections = [
  AppSidebarSection(
    title: 'Demo',
    items: [
      AppSidebarItem(
        id: 'todos',
        label: 'Todos',
        icon: LucideIcons.listTodo,
        selectedIcon: LucideIcons.listChecks,
        badges: [AppSidebarBadge.pending(3), AppSidebarBadge.conflicts(1)],
      ),
      AppSidebarItem(
        id: 'notes',
        label: 'Notes',
        icon: LucideIcons.stickyNote,
        badges: [AppSidebarBadge.pending(1)],
      ),
      AppSidebarItem(id: 'search', label: 'Search', icon: LucideIcons.search),
    ],
  ),
  AppSidebarSection(
    title: 'Look inside',
    items: [
      AppSidebarItem(id: 'lab', label: 'Lab', icon: LucideIcons.flaskConical),
      AppSidebarItem(id: 'log', label: 'Sync log', icon: LucideIcons.history),
    ],
  ),
];

/// The same items, for the bottom bar.
final demoItems = [for (final section in demoSections) ...section.items];

/// Twelve tabs: the five sections pinned, then seven todos — the first
/// and the sixth with unsaved changes.
List<AppTab> demoTabs() => [
  for (final item in demoItems)
    AppTab(id: item.id, label: item.label, icon: item.icon, pinned: true),
  for (var i = 1; i <= 7; i++)
    AppTab(
      id: 'todo:$i',
      label: 'Todo $i, with a title too long for a tab',
      icon: LucideIcons.squareCheck,
      dirty: i == 1 || i == 6,
    ),
];
