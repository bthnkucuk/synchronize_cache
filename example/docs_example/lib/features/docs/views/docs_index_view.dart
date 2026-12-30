import 'dart:async';

import 'package:bloc_signals_flutter/bloc_signals_flutter.dart';
import 'package:docs_example/config/di.dart';
import 'package:docs_example/config/router/app_route.dart';
import 'package:docs_example/config/router/coordinator.dart';
import 'package:docs_example/config/router/module.dart';
import 'package:docs_example/config/router/route_seo.dart';
import 'package:docs_example/core/loadable.dart';
import 'package:docs_example/design/design.dart';
import 'package:docs_example/features/docs/cubit/docs_cubits.dart';
import 'package:docs_example/features/docs/data/docs_source.dart';
import 'package:docs_example/features/docs/views/docs_page_view.dart';
import 'package:docs_example/features/docs/views/docs_view.dart';
import 'package:material_ui/material_ui.dart';
import 'package:super_sliver_list/super_sliver_list.dart';

/// `/docs`: every page, in the sidebar's order.
final class DocsIndexRoute extends AppRoute with RouteSeo {
  /// What the documentation is about — the index's own words over its list.
  static const summary =
      'How to keep a drift database in sync with a server, settle what two '
      'devices changed at once, and search it all — from the first table '
      'to the internals.';

  @override
  Type? get layout => DocsLayout;

  @override
  Uri toUri() => appLocation(DocsRouteId.overview);

  @override
  String get title => 'Documentation';

  @override
  String get description => summary;

  @override
  Widget build(covariant AppCoordinator coordinator, BuildContext context) =>
      const DocsIndexView();
}

/// `/docs`: every page, grouped as the sidebar groups them, each with its
/// first paragraph.
///
/// The list builds a row when it shows it, from the manifest's rows
/// ([DocsManifest.rows]). It waits for the pages and their paragraphs
/// together ([AppPending]): a row never shows without its paragraph and
/// grows when it comes, pushing every row below it down.
final class const DocsIndexView({super.key}) extends StatelessWidget {
  @override
  Widget build(BuildContext context) => BlocSignalProvider<DocsOverviewCubit>(
    create: (_) => DocsOverviewCubit(DI.docs)..load(),
    child: BlocSignalBuilder<DocsManifestCubit, Loadable<DocsManifest>>(
      builder: (context, manifest) =>
          BlocSignalBuilder<DocsOverviewCubit, Loadable<Map<String, String>>>(
            builder: (context, overview) {
              final descriptions = switch (overview) {
                Loaded(:final value) => value,
                _ => const <String, String>{},
              };
              final rows = switch (manifest) {
                Loaded(:final value) => value.rows,
                _ => const <DocsListRow>[],
              };
              final failed = manifest is LoadFailed<DocsManifest>;
              return AppPending(
                pending: manifest is Loading || overview is Loading,
                label: 'Loading the pages',
                builder: (context) => DefaultTextStyle.merge(
                  style: Theme.of(context).textTheme.bodyMedium,
                  child: SuperListView.builder(
                    padding: const .fromLTRB(
                      AppTokens.spaceXl,
                      AppTokens.spaceLg,
                      AppTokens.spaceXl,
                      AppTokens.space2xl,
                    ),
                    itemCount: 1 + (failed ? 1 : rows.length),
                    itemBuilder: (context, index) {
                      if (index == 0) return const _Head();
                      if (failed) {
                        return Padding(
                          padding: const .only(top: AppTokens.spaceLg),
                          child: AppEmptyState.error(
                            title: 'The pages could not be read',
                            action: TextButton(
                              onPressed: () =>
                                  context.read<DocsManifestCubit>().load(),
                              child: const Text('Try again'),
                            ),
                          ),
                        );
                      }
                      return switch (rows[index - 1]) {
                        DocsGroupRow(:final name, :final pages) => Padding(
                          key: ValueKey('group $name'),
                          padding: const .only(top: AppTokens.spaceLg),
                          child: AppSectionHeader(
                            title: name,
                            count: pages,
                            dense: true,
                          ),
                        ),
                        DocsPageRow(:final page) => AppListRow(
                          key: ValueKey('page ${page.slug}'),
                          title: Text(page.title),
                          subtitle: switch (descriptions[page.slug]) {
                            final description? when description.isNotEmpty =>
                              Text(description),
                            _ => null,
                          },
                          onTap: () => unawaited(
                            DI.coordinator.navigate(
                              DocsPageRoute(slug: page.slug),
                            ),
                          ),
                        ),
                      };
                    },
                  ),
                ),
              );
            },
          ),
    ),
  );
}

/// What the docs are about, over the list of pages.
class _Head extends StatelessWidget {
  const new();

  @override
  Widget build(BuildContext context) => const AppSectionHeader(
    eyebrow: 'Documentation',
    title: 'Every page',
    subtitle: DocsIndexRoute.summary,
  );
}
