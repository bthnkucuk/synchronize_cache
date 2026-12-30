import 'package:docs_example/design/src/colors.dart';
import 'package:docs_example/design/src/focus_traversal.dart';
import 'package:docs_example/design/src/tokens.dart';
import 'package:material_ui/material_ui.dart';

/// Which columns a docs page shows at the window's width.
enum AppDocsColumns {
  /// Below [AppTokens.expandedBreakpoint]: the text alone. The page list
  /// opens from a "Contents" button as a sheet, the table of contents sits
  /// folded over the text.
  single,

  /// From [AppTokens.expandedBreakpoint]: the page list at the start.
  withSidebar,

  /// From [AppTokens.wideBreakpoint]: the page list, the text, and the
  /// on-page table of contents at the end.
  full;

  static AppDocsColumns of(BuildContext context) {
    final width = MediaQuery.sizeOf(context).width;
    if (width >= AppTokens.wideBreakpoint) return AppDocsColumns.full;
    if (width >= AppTokens.expandedBreakpoint) {
      return AppDocsColumns.withSidebar;
    }
    return AppDocsColumns.single;
  }

  bool get showsSidebar => this != AppDocsColumns.single;
  bool get showsToc => this == AppDocsColumns.full;
}

/// The frame of a docs page: the page list ([sidebar]), the text
/// ([content]) and the on-page table of contents ([toc]), each shown when
/// the window is wide enough for it (see [AppDocsColumns]).
///
/// The sidebar is [AppTokens.sidebarWidth] wide with the search field on
/// top; the text column is centered and at most [AppTokens.readingMaxWidth]
/// wide; the table of contents is [AppTokens.tocWidth] wide. Each column
/// scrolls on its own, so [sidebar], [content] and [toc] are scroll views
/// (or contain one). It takes the whole width it is given: the docs'
/// layout route puts it under the masthead, uncapped.
///
/// Each column is a region of the frame for the keyboard
/// ([AppFocusRegion]): Tab goes through the sidebar, then the page, then
/// the table of contents, however far each is scrolled.
class AppDocsLayout extends StatelessWidget {
  const new({super.key, required this.content, this.sidebar, this.toc});

  final Widget content;
  final Widget? sidebar;
  final Widget? toc;

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    final columns = AppDocsColumns.of(context);
    final text = Align(
      alignment: .topCenter,
      child: ConstrainedBox(
        constraints: const BoxConstraints(
          maxWidth: AppTokens.readingMaxWidth + 2 * AppTokens.spaceXl,
        ),
        child: content,
      ),
    );
    final rule = VerticalDivider(
      width: AppTokens.borderWidth,
      thickness: AppTokens.borderWidth,
      color: colors.ink,
    );
    return Row(
      crossAxisAlignment: .stretch,
      children: [
        if (columns.showsSidebar && sidebar != null) ...[
          SizedBox(
            width: AppTokens.sidebarWidth,
            child: AppFocusRegion(
              region: AppFrameRegion.sidebar,
              child: sidebar!,
            ),
          ),
          rule,
        ],
        // Keyed: the page keeps its state while the columns around it come
        // and go with the window's width. A semantics container of its own:
        // the content is usually a navigator, whose pages lie over a modal
        // barrier that drops what was painted before it in the same
        // container — the sidebar.
        Expanded(
          key: const ValueKey('content'),
          child: Semantics(
            container: true,
            child: AppFocusRegion(region: AppFrameRegion.page, child: text),
          ),
        ),
        if (columns.showsToc && toc != null) ...[
          VerticalDivider(
            width: AppTokens.hairline,
            thickness: AppTokens.hairline,
            color: colors.rule,
          ),
          SizedBox(
            width: AppTokens.tocWidth,
            child: AppFocusRegion(region: AppFrameRegion.outline, child: toc!),
          ),
        ],
      ],
    );
  }
}
