import 'dart:async';

import 'package:bloc_signals_flutter/bloc_signals_flutter.dart';
import 'package:docs_example/config/di.dart';
import 'package:docs_example/core/loadable.dart';
import 'package:docs_example/design/design.dart';
import 'package:docs_example/features/docs/cubit/docs_cubits.dart';
import 'package:docs_example/features/docs/cubit/docs_search_field_cubit.dart';
import 'package:docs_example/features/docs/data/docs_source.dart';
import 'package:docs_example/features/docs/model/doc_page.dart';
import 'package:docs_example/features/docs/views/docs_page_view.dart';
import 'package:docs_example/features/docs/widgets/doc_outline.dart';
import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:super_sliver_list/super_sliver_list.dart';

/// The docs' sidebar: the search field on top, then the pages in their
/// groups, the current one marked — and, while the window has no room for
/// a column of headings, the current page's headings under it.
final class DocsSidebar extends StatelessWidget {
  const new({super.key, required this.current, required this.showOutline});

  /// The page on screen, when a page is.
  final DocsPageRoute? current;

  /// Whether the current page's headings are listed under it.
  final bool showOutline;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      const Padding(
        padding: EdgeInsets.all(AppTokens.spaceMd),
        child: DocsSearchField(),
      ),
      Expanded(
        child: BlocSignalBuilder<DocsManifestCubit, Loadable<DocsManifest>>(
          builder: (context, manifest) => switch (manifest) {
            Loaded(value: final manifest) => _list(context, manifest),
            LoadFailed() => AppEmptyState.error(
              title: 'The pages could not be read',
              action: TextButton(
                onPressed: () => context.read<DocsManifestCubit>().load(),
                child: const Text('Try again'),
              ),
            ),
            Loading() => const SizedBox.shrink(),
          },
        ),
      ),
    ],
  );

  Widget _list(BuildContext context, DocsManifest manifest) {
    final current = this.current;
    final rows = docsPageRows(
      context,
      manifest: manifest,
      current: current?.slug,
      onSelect: (page) =>
          unawaited(DI.coordinator.navigate(DocsPageRoute(slug: page.slug))),
      below: showOutline && current != null
          ? _CurrentOutline(route: current)
          : null,
    );
    return SuperListView.builder(
      padding: const EdgeInsets.fromLTRB(
        AppTokens.spaceSm,
        0,
        AppTokens.spaceSm,
        AppTokens.spaceLg,
      ),
      itemCount: rows.length,
      itemBuilder: (context, index) => rows[index],
    );
  }
}

/// The docs' search field: what the sidebar has on top, and the search page
/// where there is no sidebar — one field, whose text and typing are the
/// docs' [DocsSearchFieldCubit]'s.
final class DocsSearchField extends StatelessWidget {
  const new({super.key, this.autofocus = false});

  final bool autofocus;

  @override
  Widget build(BuildContext context) {
    final field = context.read<DocsSearchFieldCubit>();
    return TextField(
      controller: field.controller,
      onChanged: (text) => field.typed(DI.coordinator, text),
      autofocus: autofocus,
      textInputAction: TextInputAction.search,
      decoration: const InputDecoration(
        hintText: 'Search the docs',
        prefixIcon: Icon(LucideIcons.search),
      ),
    );
  }
}

/// The pages, grouped as the sidebar lists them, the current one marked;
/// [below] is shown under the current page. Rows of one list, so the
/// sidebar and the contents sheet scroll as one.
List<Widget> docsPageRows(
  BuildContext context, {
  required DocsManifest manifest,
  required String? current,
  required ValueChanged<DocsManifestEntry> onSelect,
  Widget? below,
}) {
  final typography = AppTypography.of(context);
  final colors = AppColors.of(context);
  return [
    for (final (group, pages) in manifest.groups) ...[
      Padding(
        key: ValueKey('group $group'),
        padding: const EdgeInsets.fromLTRB(
          AppTokens.spaceSm,
          AppTokens.spaceMd,
          AppTokens.spaceSm,
          AppTokens.spaceXs,
        ),
        child: Semantics(
          header: true,
          child: Text(
            group.toUpperCase(),
            style: typography.eyebrow.copyWith(color: colors.inkMuted),
          ),
        ),
      ),
      for (final page in pages) ...[
        AppListRow(
          key: ValueKey('page ${page.slug}'),
          dense: true,
          showDivider: false,
          selected: page.slug == current,
          title: Text(page.label),
          onTap: () => onSelect(page),
        ),
        if (page.slug == current && below != null) below,
      ],
    ],
  ];
}

class _CurrentOutline extends StatelessWidget {
  const _CurrentOutline({required this.route});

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
