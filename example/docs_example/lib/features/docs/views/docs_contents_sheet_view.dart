import 'dart:async';

import 'package:bloc_signals_flutter/bloc_signals_flutter.dart';
import 'package:docs_example/config/di.dart';
import 'package:docs_example/config/router/app_route.dart';
import 'package:docs_example/config/router/coordinator.dart';
import 'package:docs_example/config/router/module.dart';
import 'package:docs_example/config/router/stacked_route.dart';
import 'package:docs_example/core/loadable.dart';
import 'package:docs_example/design/design.dart';
import 'package:docs_example/features/docs/cubit/docs_cubits.dart';
import 'package:docs_example/features/docs/data/docs_source.dart';
import 'package:docs_example/features/docs/model/doc_page.dart';
import 'package:docs_example/features/docs/views/docs_page_view.dart';
import 'package:docs_example/features/docs/widgets/doc_outline.dart';
import 'package:docs_example/features/docs/widgets/docs_sidebar.dart';
import 'package:flutter/material.dart';

/// `/docs/:slug/contents`: the sidebar and the page's headings, as a sheet
/// over the page — how a phone reaches them. ire's sheet route: pushed over
/// the page on screen, presented as the design's sheet, named for the log.
/// Opened from its URL, it finds its page beneath it ([StackedRoute]).
final class DocsContentsSheetRoute extends AppRoute
    with StackedRoute, RouteSheet {
  new({required this.slug});

  /// The page the sheet is over.
  final String slug;

  @override
  String get sheetName => 'DocsContentsSheet';

  @override
  List<Object?> get props => [slug];

  @override
  AppRoute get parent => DocsPageRoute(slug: slug);

  @override
  Uri toUri() =>
      appLocation(DocsRouteId.contents, pathParameters: {'slug': slug});

  @override
  Widget build(covariant AppCoordinator coordinator, BuildContext context) =>
      DocsContentsSheetView(slug: slug);
}

/// `/docs/:slug/contents`: the page's headings and the list of pages, as a
/// sheet over the page — what a narrow window has instead of the sidebar.
///
/// Picking a heading closes the sheet and scrolls the page; picking another
/// page puts it in the sheet's place, so back from the new page returns to
/// the one the sheet was over.
final class DocsContentsSheetView extends StatelessWidget {
  const new({super.key, required this.slug});

  final String slug;

  /// The page beneath the sheet.
  DocsPageRoute? get _page => DI.coordinator.module.docsPath.stack
      .whereType<DocsPageRoute>()
      .where((page) => page.slug == slug)
      .lastOrNull;

  void _showHeading(DocHeading heading) {
    final coordinator = DI.coordinator;
    final page = _page;
    unawaited(
      coordinator.pop().then(
        (_) => page?.showAnchor(coordinator, heading.anchor),
      ),
    );
  }

  void _openPage(DocsManifestEntry entry) {
    final coordinator = DI.coordinator;
    unawaited(
      entry.slug == slug
          ? coordinator.pop()
          : coordinator.pushReplacement(DocsPageRoute(slug: entry.slug)),
    );
  }

  @override
  Widget build(BuildContext context) {
    final docs = DI.docs;
    return MultiBlocSignalProvider(
      providers: [
        BlocSignalProvider<DocsManifestCubit>(
          create: (_) => DocsManifestCubit(docs)..load(),
        ),
        BlocSignalProvider<DocPageCubit>(
          create: (_) => DocPageCubit(docs, slug)..load(),
        ),
      ],
      child: BlocSignalBuilder<DocsManifestCubit, Loadable<DocsManifest>>(
        builder: (context, manifest) =>
            BlocSignalBuilder<DocPageCubit, Loadable<DocPage>>(
              // The page's headings and the list of pages come together:
              // within the design's delay they are simply there.
              builder: (context, page) => AppPending(
                pending: manifest is Loading || page is Loading,
                label: 'Loading the contents',
                builder: (context) {
                  final colors = AppColors.of(context);
                  final eyebrow = AppTypography.of(context).eyebrow
                      .copyWith(color: colors.inkMuted);
                  return AppSheetLayout(
                    title: 'Contents',
                    subtitle: manifest is Loaded<DocsManifest>
                        ? manifest.value[slug]?.label
                        : null,
                    body: Column(
                      crossAxisAlignment: .stretch,
                      children: [
                        if (page case Loaded(value: final page)
                            when page.outline.isNotEmpty) ...[
                          Text('ON THIS PAGE', style: eyebrow),
                          const SizedBox(height: AppTokens.spaceXs),
                          DocOutline(
                            page: page,
                            route: _page,
                            shrinkWrap: true,
                            onSelect: _showHeading,
                          ),
                        ],
                        if (manifest case Loaded(value: final manifest))
                          for (final row in manifest.rows)
                            switch (row) {
                              DocsGroupRow(:final name) => DocsGroupLabel(
                                name,
                                key: ValueKey('group $name'),
                              ),
                              DocsPageRow(:final page) => DocsPageLink(
                                key: ValueKey('page ${page.slug}'),
                                page: page,
                                selected: page.slug == slug,
                                onTap: () => _openPage(page),
                              ),
                            },
                      ],
                    ),
                  );
                },
              ),
            ),
      ),
    );
  }
}
