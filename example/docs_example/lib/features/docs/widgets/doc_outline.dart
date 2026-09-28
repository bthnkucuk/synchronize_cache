import 'package:bloc_signals_flutter/bloc_signals_flutter.dart';
import 'package:docs_example/design/design.dart';
import 'package:docs_example/features/docs/model/doc_page.dart';
import 'package:docs_example/features/docs/views/docs_page_view.dart';
import 'package:flutter/material.dart';
import 'package:signals_core/signals_core.dart' show SignalOptions;
import 'package:super_sliver_list/super_sliver_list.dart';

/// A page's `##` and `###` headings — the table of contents of one page —
/// as links, `###` indented, the heading the reader is at in ink with an
/// ink bar at its start, the others muted. To a screen reader each is a
/// button, the one the reader is at selected: a link would need its address
/// on the web, which the browser would then follow itself (`DocsPageLink`).
///
/// Every heading is set in the same type, whether the reader is at it or
/// not, hovered or not: marking one changes a color, never a line — the
/// outline does not move under the pointer as the reader scrolls.
///
/// [onSelect] is what a tap does: the page's column scrolls the page, the
/// contents sheet closes itself first.
final class DocOutline extends StatelessWidget {
  const new({
    super.key,
    required this.page,
    required this.route,
    required this.onSelect,
    this.shrinkWrap = false,
  });

  final DocPage page;

  /// The page on screen, whose [DocsPageRoute.reading] says where the reader
  /// is; `null` when the page is not on screen.
  final DocsPageRoute? route;

  final ValueChanged<DocHeading> onSelect;

  /// Inside another list (the sidebar, a sheet) the outline takes the
  /// height of its headings and does not scroll by itself.
  final bool shrinkWrap;

  @override
  Widget build(BuildContext context) {
    final outline = page.outline;
    if (outline.isEmpty) return const SizedBox.shrink();
    final route = this.route;
    Widget list(String? current) => SuperListView.builder(
      shrinkWrap: shrinkWrap,
      physics: shrinkWrap ? const NeverScrollableScrollPhysics() : null,
      padding: .zero,
      itemCount: outline.length,
      itemBuilder: (context, index) => _HeadingLink(
        key: ValueKey(outline[index].anchor),
        heading: outline[index],
        current: outline[index].anchor == current,
        onTap: () => onSelect(outline[index]),
      ),
    );
    if (route == null) return list(null);
    return BlocSignalProvider<SignalBlocSignal<String?>>(
      key: ObjectKey(route),
      create: (_) => route.reading.toBlocSignal(
        options: const SignalOptions(name: 'DocReadingPosition'),
      ),
      child: BlocSignalBuilder<SignalBlocSignal<String?>, String?>(
        builder: (context, current) => list(current),
      ),
    );
  }
}

class _HeadingLink extends StatelessWidget {
  const new({
    super.key,
    required this.heading,
    required this.current,
    required this.onTap,
  });

  final DocHeading heading;
  final bool current;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = AppColors.of(context);
    // One type for every heading: the current one is marked by its ink and
    // its bar alone, so it takes no more room than it did.
    final style = theme.textTheme.bodyMedium!.copyWith(
      color: current ? colors.ink : colors.inkMuted,
    );
    return Semantics(
      button: true,
      selected: current,
      child: InkWell(
        onTap: onTap,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: AppTokens.minTarget),
          child: DecoratedBox(
            decoration: BoxDecoration(
              border: BorderDirectional(
                start: BorderSide(
                  color: current ? colors.ink : Colors.transparent,
                  width: AppTokens.borderWidth,
                ),
              ),
            ),
            child: Padding(
              padding: EdgeInsetsDirectional.only(
                start: heading.level == 3
                    ? AppTokens.spaceSmPlus + AppTokens.spaceSmPlus
                    : AppTokens.spaceSmPlus,
                top: AppTokens.spaceXs,
                bottom: AppTokens.spaceXs,
              ),
              child: Align(
                alignment: AlignmentDirectional.centerStart,
                child: Text(
                  heading.text,
                  maxLines: 2,
                  overflow: .ellipsis,
                  style: style,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
