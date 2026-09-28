/// The docs pages' renderer: markdown_widget in the design's Markdown style
/// ([AppMarkdownStyle]) — with the highlighter its code blocks bring, a
/// fifth of the app.
///
/// `docs_page_view.dart` imports it `deferred as doc_blocks`: on the web it
/// is a part of its own, downloaded when the first page of the docs opens,
/// never on the landing page. The pages' routes, their list and their
/// search stay in the main bundle.
library;

import 'package:docs_example/design/markdown.dart';
import 'package:flutter/widgets.dart';
import 'package:markdown_widget/markdown_widget.dart';

/// [markdown] as the docs show it: one widget per block of the page, and
/// the block each heading is, in the order of the page. [onLinkTap] gets
/// every link's `href`.
({List<Widget> blocks, List<int> headings}) buildDocBlocks(
  BuildContext context,
  String markdown, {
  required ValueChanged<String> onLinkTap,
}) {
  var toc = <Toc>[];
  final blocks = AppMarkdownStyle.generator().buildWidgets(
    markdown,
    config: AppMarkdownStyle.of(context, onLinkTap: onLinkTap),
    onTocList: (list) => toc = list,
  );
  return (
    blocks: blocks,
    headings: [for (final entry in toc) entry.widgetIndex],
  );
}
