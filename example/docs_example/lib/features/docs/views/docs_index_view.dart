import 'dart:async';

import 'package:bloc_signals_flutter/bloc_signals_flutter.dart';
import 'package:docs_example/config/di.dart';
import 'package:docs_example/config/router/app_route.dart';
import 'package:docs_example/config/router/coordinator.dart';
import 'package:docs_example/config/router/module.dart';
import 'package:docs_example/core/loadable.dart';
import 'package:docs_example/design/design.dart';
import 'package:docs_example/features/docs/cubit/docs_cubits.dart';
import 'package:docs_example/features/docs/data/docs_source.dart';
import 'package:docs_example/features/docs/views/docs_page_view.dart';
import 'package:docs_example/features/docs/views/docs_view.dart';
import 'package:flutter/material.dart';
import 'package:super_sliver_list/super_sliver_list.dart';

/// `/docs`: every page, in the sidebar's order.
final class DocsIndexRoute extends AppRoute {
  @override
  Type? get layout => DocsLayout;

  @override
  Uri toUri() => appLocation(DocsRouteId.overview);

  @override
  Widget build(covariant AppCoordinator coordinator, BuildContext context) =>
      const DocsIndexView();
}

/// `/docs`: every page, grouped as the sidebar groups them, each with its
/// first paragraph.
final class const DocsIndexView({super.key}) extends StatelessWidget {
  @override
  Widget build(BuildContext context) => BlocSignalProvider<DocsOverviewCubit>(
    create: (_) => DocsOverviewCubit(DI.docs)..load(),
    child: BlocSignalBuilder<DocsManifestCubit, Loadable<DocsManifest>>(
      builder: (context, manifest) =>
          BlocSignalBuilder<DocsOverviewCubit, Loadable<Map<String, String>>>(
            builder: (context, overview) {
              final theme = Theme.of(context);
              final descriptions = switch (overview) {
                Loaded(:final value) => value,
                _ => const <String, String>{},
              };
              final rows = <Widget>[
                const AppSectionHeader(
                  eyebrow: 'Documentation',
                  title: 'Every page',
                  subtitle:
                      'How to keep a drift database in sync with a server, '
                      'settle what two devices changed at once, and search '
                      'it all — from the first table to the internals.',
                ),
                if (manifest case Loaded(value: final manifest))
                  for (final (group, pages) in manifest.groups) ...[
                    Padding(
                      key: ValueKey('group $group'),
                      padding: const EdgeInsets.only(top: AppTokens.spaceLg),
                      child: AppSectionHeader(
                        title: group,
                        count: pages.length,
                        dense: true,
                      ),
                    ),
                    for (final page in pages)
                      AppListRow(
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
                  ]
                else if (manifest is LoadFailed<DocsManifest>)
                  Padding(
                    padding: const EdgeInsets.only(top: AppTokens.spaceLg),
                    child: AppEmptyState.error(
                      title: 'The pages could not be read',
                      action: TextButton(
                        onPressed: () =>
                            context.read<DocsManifestCubit>().load(),
                        child: const Text('Try again'),
                      ),
                    ),
                  ),
              ];
              return DefaultTextStyle.merge(
                style: theme.textTheme.bodyMedium,
                child: SuperListView.builder(
                  padding: const EdgeInsets.fromLTRB(
                    AppTokens.spaceXl,
                    AppTokens.spaceLg,
                    AppTokens.spaceXl,
                    AppTokens.space2xl,
                  ),
                  itemCount: rows.length,
                  itemBuilder: (context, index) => rows[index],
                ),
              );
            },
          ),
    ),
  );
}
