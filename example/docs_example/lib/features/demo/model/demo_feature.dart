import 'package:flutter/widgets.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

/// A screen of the demo that is not ported yet, and what it will be: the
/// todo_advanced screen it comes from, feature by feature.
enum DemoFeature {
  todos(
    title: 'Todos',
    icon: LucideIcons.listChecks,
    tab: true,
    coming: [
      'The todo list, every row with its sync state: Synced, Queued, '
          'Waiting to retry, or a conflict to settle.',
      'Adding and editing a todo as a sheet over the list, with its own URL.',
      'The conflict dialog, field by field: keep yours, take theirs, or '
          'merge them.',
    ],
  ),
  todo(
    title: 'A todo',
    icon: LucideIcons.squareCheck,
    tab: false,
    coming: [
      'One todo, pushed over the list: its fields, its sync state, and '
          'why a change is still waiting.',
    ],
  ),
  notes(
    title: 'Notes',
    icon: LucideIcons.stickyNote,
    tab: true,
    coming: [
      'Notes that settle their own conflicts, without asking.',
      'Attachments whose text the search downloads and indexes.',
    ],
  ),
  note(
    title: 'A note',
    icon: LucideIcons.notebookPen,
    tab: false,
    coming: ['One note, pushed over the list, and its attachment.'],
  ),
  search(
    title: 'Search',
    icon: LucideIcons.search,
    tab: true,
    coming: [
      'One search over todos, notes and the lab\'s data, with the matches '
          'marked, channels as chips and #tags in the field.',
      'Everything in the URL: the text, the kinds, the channels, the order.',
    ],
  ),
  lab(
    title: 'Lab',
    icon: LucideIcons.flaskConical,
    tab: true,
    coming: [
      'Experiments that show what sync does when the network does not '
          'cooperate: airplane mode, a server that is down, a sign-in that '
          'expired.',
    ],
  ),
  syncLab(
    title: 'Sync lab',
    icon: LucideIcons.refreshCw,
    tab: false,
    coming: [
      'The sync scenarios, each run against the real backend with its '
          'result: PASS or FAIL, and what happened.',
    ],
  ),
  searchLab(
    title: 'Search lab',
    icon: LucideIcons.database,
    tab: false,
    coming: [
      'Generate a hundred thousand rows and watch the index keep up: '
          'documents per second, the time from a write to the first hit.',
    ],
  ),
  usersLab(
    title: 'Users lab',
    icon: LucideIcons.userPlus,
    tab: false,
    coming: [
      'Two users on one device: one\'s unsent changes wait in their own '
          'database while the other syncs.',
    ],
  ),
  syncLog(
    title: 'Sync log',
    icon: LucideIcons.history,
    tab: true,
    coming: [
      'Every sync event of this session, newest first — what was pushed, '
          'pulled, refused and resolved.',
    ],
  );

  const new({
    required this.title,
    required this.icon,
    required this.tab,
    required this.coming,
  });

  final String title;
  final IconData icon;

  /// Whether the screen is a tab of the tab shell, or pushed over it.
  final bool tab;

  /// What the screen will do.
  final List<String> coming;
}
