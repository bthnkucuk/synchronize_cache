import 'package:docs_example/design/design.dart';
import 'package:docs_example/features/search/model/search_kind.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';
import 'package:search_engine/search_engine.dart';

/// One search hit — the earlier demo's `SearchHitTile` in the design's list
/// row: the kind's icon, the title and the piece of text the match is in
/// with the matched parts marked, and the channel of a message. A tap opens
/// the row behind it.
///
/// The engine hands the text over as segments rather than markup, so
/// nothing here parses, escapes or trusts anything — and the glyphs are the
/// ones the row was written with, accents and all, however the query was
/// spelled.
final class SearchHitRow extends StatelessWidget {
  const new({super.key, required this.hit, required this.onOpen});

  final SearchHit hit;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final kind = SearchKind.of(hit.kind);
    // The snippet is the piece of the downloaded or assembled text the
    // match is in; it is empty when the match was in the row itself.
    final summary = hit.snippet.isEmpty ? hit.description : hit.snippet;
    final scope = hit.scope;
    return AppListRow(
      onTap: onOpen,
      leading: Icon(
        kind?.icon ?? LucideIcons.fileQuestion,
        semanticLabel: SearchKind.labelOf(hit.kind),
      ),
      title: AppSearchMark(
        segments: hit.title,
        style: theme.textTheme.titleMedium,
      ),
      subtitle: summary.isEmpty
          ? null
          : AppSearchMark(segments: summary, style: theme.textTheme.bodyMedium),
      meta: scope == null ? null : AppStamp('#$scope'),
    );
  }
}
