import 'package:flutter/widgets.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

/// A kind the demo's search finds, as its chips, its group heads and its
/// hits name it — in the order the chips show them
/// (`AppSearchQuery.allKinds`).
enum SearchKind {
  todos('Todos', LucideIcons.squareCheck),
  notes('Notes', LucideIcons.stickyNote),
  articles('Articles', LucideIcons.newspaper),
  quotes('Quotes', LucideIcons.quote),
  messages('Messages', LucideIcons.messagesSquare);

  const new(this.label, this.icon);

  final String label;
  final IconData icon;

  /// The kind as the index and the URL name it.
  String get id => name;

  /// The kind the index calls [kind], or null.
  static SearchKind? of(String kind) => values.asNameMap()[kind];

  /// What to call [kind] — its label, or the name the index knows it by.
  static String labelOf(String kind) => of(kind)?.label ?? kind;
}
