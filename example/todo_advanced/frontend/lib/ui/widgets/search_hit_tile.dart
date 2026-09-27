import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:search_engine/search_engine.dart';

import '../../database/database.dart';
import '../../search/app_search.dart';
import '../../search/search_lab_data.dart';
import '../screens/note_edit_screen.dart';
import '../screens/todo_edit_screen.dart';

/// One search result: the parts that matched in bold, and a tap that opens
/// the row behind it.
///
/// The engine hands the text over as segments rather than markup, so nothing
/// here parses, escapes or trusts anything — and the glyphs are the ones the
/// row was written with, accents and all, however the query was spelled.
class SearchHitTile extends StatelessWidget {
  const SearchHitTile({required this.hit, super.key});

  final SearchHit hit;

  static const _icons = {
    'todos': Icons.check_box_outlined,
    'notes': Icons.sticky_note_2_outlined,
    'articles': Icons.article_outlined,
    'quotes': Icons.format_quote_outlined,
    'messages': Icons.forum_outlined,
  };

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    // The snippet is the piece of the downloaded or assembled text the match
    // is in; it is empty when the match was in the row itself.
    final summary = hit.snippet.isEmpty ? hit.description : hit.snippet;

    return ListTile(
      leading: Icon(_icons[hit.kind] ?? Icons.help_outline),
      title: HighlightedText(
        segments: hit.title,
        style: theme.textTheme.titleMedium,
      ),
      subtitle: HighlightedText(
        segments: summary,
        style: theme.textTheme.bodySmall,
      ),
      trailing: Chip(
        label: Text(hit.scope == null ? hit.kind : '#${hit.scope}'),
        visualDensity: VisualDensity.compact,
      ),
      onTap: () => _open(context),
    );
  }

  /// Which screen a hit opens is the app's decision — the index only knows
  /// the kind and the id, and hands the row over through `rowOf`.
  Future<void> _open(BuildContext context) async {
    final search = context.read<AppSearch>();
    switch (hit.kind) {
      case 'todos':
        final todo = await search.rowOf<Todo>(hit);
        if (todo == null || !context.mounted) return;
        await Navigator.push(
          context,
          MaterialPageRoute<void>(builder: (_) => TodoEditScreen(todo: todo)),
        );
      case 'notes':
        final note = await search.rowOf<Note>(hit);
        if (note == null || !context.mounted) return;
        await Navigator.push(
          context,
          MaterialPageRoute<void>(builder: (_) => NoteEditScreen(note: note)),
        );
      default:
        // The Search lab's kinds have nothing to edit, so they are shown as
        // they are — an article with the section text that matched.
        final db = context.read<AppDatabase>();
        final item = await SearchLabData(db).item(kind: hit.kind, id: hit.id);
        if (item == null || !context.mounted) return;
        await showModalBottomSheet<void>(
          context: context,
          showDragHandle: true,
          isScrollControlled: true,
          builder: (_) => _LabItemSheet(item: item),
        );
    }
  }
}

/// Renders the segments the engine marked as matched in bold.
class HighlightedText extends StatelessWidget {
  const HighlightedText({
    required this.segments,
    this.style,
    this.maxLines = 2,
    super.key,
  });

  final List<SearchSegment> segments;
  final TextStyle? style;
  final int maxLines;

  @override
  Widget build(BuildContext context) {
    return Text.rich(
      TextSpan(
        children: [
          for (final segment in segments)
            TextSpan(
              text: segment.text,
              style: segment.isMatch
                  ? style?.copyWith(
                      fontWeight: FontWeight.bold,
                      color: Theme.of(context).colorScheme.primary,
                    )
                  : style,
            ),
        ],
      ),
      maxLines: maxLines,
      overflow: TextOverflow.ellipsis,
    );
  }
}

class _LabItemSheet extends StatelessWidget {
  const _LabItemSheet({required this.item});

  final LabItem item;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(24, 0, 24, 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(item.title, style: theme.textTheme.titleLarge),
            if (item.scope != null)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text(
                  'in #${item.scope}',
                  style: theme.textTheme.bodySmall,
                ),
              ),
            const SizedBox(height: 12),
            Flexible(
              child: SingleChildScrollView(
                child: Text(item.body, style: theme.textTheme.bodyMedium),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
