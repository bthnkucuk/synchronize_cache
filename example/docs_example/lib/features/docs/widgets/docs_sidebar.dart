import 'dart:async';

import 'package:bloc_signals_flutter/bloc_signals_flutter.dart';
import 'package:docs_example/config/di.dart';
import 'package:docs_example/core/loadable.dart';
import 'package:docs_example/core/loadable_view.dart';
import 'package:docs_example/design/design.dart';
import 'package:docs_example/features/docs/cubit/docs_cubits.dart';
import 'package:docs_example/features/docs/data/docs_source.dart';
import 'package:docs_example/features/docs/model/doc_page.dart';
import 'package:docs_example/features/docs/views/docs_page_view.dart';
import 'package:docs_example/features/docs/widgets/doc_outline.dart';
import 'package:material_ui/material_ui.dart';
import 'package:super_sliver_list/super_sliver_list.dart';

/// The docs' sidebar: the pages in their groups, the current one marked —
/// and, while the window has no room for a column of headings, the current
/// page's headings under it. The search is the masthead's.
final class DocsSidebar extends StatelessWidget {
  const new({super.key, required this.current, required this.showOutline});

  /// The page on screen, when a page is.
  final DocsPageRoute? current;

  /// Whether the current page's headings are listed under it.
  final bool showOutline;

  @override
  Widget build(BuildContext context) =>
      BlocSignalBuilder<DocsManifestCubit, Loadable<DocsManifest>>(
        builder: (context, manifest) => LoadableView<DocsManifest>(
          value: manifest,
          label: 'Loading the pages',
          loaded: _list,
          failed: (context, _) => AppEmptyState.error(
            title: 'The pages could not be read',
            action: TextButton(
              onPressed: () => context.read<DocsManifestCubit>().load(),
              child: const Text('Try again'),
            ),
          ),
        ),
      );

  Widget _list(BuildContext context, DocsManifest manifest) {
    final current = this.current;
    final rows = manifest.rows;
    return SuperListView.builder(
      padding: const .fromLTRB(
        AppTokens.spaceSm,
        AppTokens.spaceSm,
        AppTokens.spaceSm,
        AppTokens.spaceLg,
      ),
      itemCount: rows.length,
      itemBuilder: (context, index) => switch (rows[index]) {
        DocsGroupRow(:final name) => DocsGroupLabel(
          name,
          key: ValueKey('group $name'),
        ),
        DocsPageRow(:final page) => DocsPageLink(
          key: ValueKey('page ${page.slug}'),
          page: page,
          selected: page.slug == current?.slug,
          onTap: () => unawaited(
            DI.coordinator.navigate(DocsPageRoute(slug: page.slug)),
          ),
          below: showOutline && current != null && page.slug == current.slug
              ? _CurrentOutline(route: current)
              : null,
        ),
      },
    );
  }
}

/// A group's name over its pages, in a list of the docs' pages: the
/// sidebar, the contents sheet.
final class DocsGroupLabel extends StatelessWidget {
  const new(this.group, {super.key});

  final String group;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const .fromLTRB(
      AppTokens.spaceSm,
      AppTokens.spaceMd,
      AppTokens.spaceSm,
      AppTokens.spaceXs,
    ),
    // A heading at its level: on the web `header` alone is a <header>.
    child: Semantics(
      container: true,
      header: true,
      headingLevel: 2,
      child: Text(
        group.toUpperCase(),
        style: AppTypography.of(context).eyebrow
            .copyWith(color: AppColors.of(context).inkMuted),
      ),
    ),
  );
}

/// A page in a list of the docs' pages, marked when it is [selected] —
/// with [below] under it, the current page's headings in the sidebar.
///
/// To a screen reader it is a button, the page on screen selected. Not a
/// link: on the web a link is announced as one only with its address, as
/// an `<a href>`, and the browser then follows that address itself — a
/// full load of the site — as well as the app.
final class DocsPageLink extends StatelessWidget {
  const new({
    super.key,
    required this.page,
    required this.selected,
    required this.onTap,
    this.below,
  });

  final DocsManifestEntry page;
  final bool selected;
  final VoidCallback onTap;
  final Widget? below;

  @override
  Widget build(BuildContext context) {
    final link = Semantics(
      button: true,
      child: AppListRow(
        dense: true,
        showDivider: false,
        selected: selected,
        title: Text(page.label),
        onTap: onTap,
      ),
    );
    // The current page's headings open under it, and close, over the
    // design's duration: the rows below slide instead of jumping.
    return Column(
      crossAxisAlignment: .stretch,
      mainAxisSize: .min,
      children: [
        link,
        AppAnimatedBody(child: below ?? const SizedBox.shrink()),
      ],
    );
  }
}

class _CurrentOutline extends StatelessWidget {
  const new({required this.route});

  final DocsPageRoute route;

  @override
  Widget build(BuildContext context) => BlocSignalProvider<DocPageCubit>(
    key: ValueKey(route.slug),
    create: (_) => DocPageCubit(DI.docs, route.slug)..load(),
    child: BlocSignalBuilder<DocPageCubit, Loadable<DocPage>>(
      builder: (context, page) => switch (page) {
        Loaded(value: final page) => Padding(
          padding: const EdgeInsetsDirectional.only(
            start: AppTokens.spaceSmPlus,
          ),
          child: DocOutline(
            page: page,
            route: route,
            shrinkWrap: true,
            onSelect: (heading) =>
                route.showAnchor(DI.coordinator, heading.anchor),
          ),
        ),
        _ => const SizedBox.shrink(),
      },
    ),
  );
}
