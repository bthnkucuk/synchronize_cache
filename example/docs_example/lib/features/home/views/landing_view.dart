import 'dart:async';

import 'package:bloc_signals_flutter/bloc_signals_flutter.dart';
import 'package:docs_example/config/di.dart';
import 'package:docs_example/config/router/app_route.dart';
import 'package:docs_example/config/router/coordinator.dart';
import 'package:docs_example/config/router/module.dart';
import 'package:docs_example/config/router/route_seo.dart';
import 'package:docs_example/core/links.dart';
import 'package:docs_example/core/value_cubit.dart';
import 'package:docs_example/design/design.dart';
import 'package:docs_example/features/demo/views/demo_layout.dart';
import 'package:docs_example/features/docs/model/doc_link.dart';
import 'package:docs_example/features/docs/views/docs_index_view.dart';
import 'package:docs_example/features/docs/views/docs_page_view.dart';
import 'package:docs_example/features/home/model/landing_content.dart';
import 'package:docs_example/features/search/views/search_view.dart';
import 'package:docs_example/features/shell/views/site_shell_view.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';
import 'package:super_sliver_list/super_sliver_list.dart';
import 'package:zenrouter/zenrouter.dart';

/// The home section's stack: the landing page, the design gallery, and a URL
/// nobody knows. It has no frame of its own — the site's is around it.
final class HomeLayout extends AppRoute with RouteLayout<AppRoute> {
  @override
  Type? get layout => SiteShellLayout;

  @override
  StackPath<RouteUnique> resolvePath(covariant AppCoordinator coordinator) =>
      coordinator.module.homePath;
}

/// `/`: what the family of packages does.
final class LandingRoute extends AppRoute with RouteSeo {
  @override
  Type? get layout => HomeLayout;

  @override
  Uri toUri() => appLocation(HomeRouteId.landing);

  @override
  String get title => Site.name;

  /// The site's name and what it is — the title `web/index.html` has, so
  /// the tab reads the same before the app runs and after.
  @override
  String get documentTitle => '${Site.name} — ${Site.tagline}';

  @override
  String get description => Site.description;

  @override
  Widget build(covariant AppCoordinator coordinator, BuildContext context) =>
      const LandingView();
}

/// `/`: what the offline_first_sync_drift family does, its packages with a
/// taste of each, and the ways in — the docs, their search, the demo app.
///
/// Laid out as DESIGN.md's landing page: capped at the page width, the hero
/// in two columns on a desktop and one below, cards three, two or one to a
/// row.
final class const LandingView({super.key}) extends StatelessWidget {
  /// One policy for every landing page on screen; it holds no state of a
  /// list of its own.
  static final _extents = _LandingExtentPrecalculationPolicy();

  /// Opens `slug` or `slug#anchor`.
  static void _openDoc(String doc) {
    final hash = doc.indexOf('#');
    unawaited(
      DI.coordinator.navigate(
        hash < 0
            ? DocsPageRoute(slug: doc)
            : DocsPageRoute(
                slug: doc.substring(0, hash),
                anchor: doc.substring(hash + 1),
              ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final size = AppWindowSize.of(context);
    final columns = switch (size) {
      AppWindowSize.expanded => 3,
      AppWindowSize.medium => 2,
      AppWindowSize.compact => 1,
    };
    final gutter = size == AppWindowSize.compact
        ? AppTokens.spaceMd
        : AppTokens.spaceLg;
    Widget section(_LandingSection section) => switch (section) {
      _LandingSection.hero => _Hero(
        size: size,
        onQuickStart: () => _openDoc('quick-start'),
        onDemo: () => unawaited(DI.site.openLink(DemoIndexRoute())),
        onSearch: () =>
            unawaited(DI.coordinator.pushOrMoveToTop(SearchRoute.reopen())),
      ),
      _LandingSection.features => _Section(
        eyebrow: 'What it does',
        title: 'Offline first, in every part',
        child: _Grid(
          columns: columns,
          children: [
            for (final feature in landingFeatures)
              _FeatureCard(
                key: ValueKey(feature.title),
                feature: feature,
                onOpen: feature.doc == null
                    ? null
                    : () => _openDoc(feature.doc!),
              ),
          ],
        ),
      ),
      _LandingSection.howItWorks => _Section(
        eyebrow: 'How it works',
        title: 'Read locally. Sync when ready.',
        child: Column(
          crossAxisAlignment: .stretch,
          children: [
            _Steps(stacked: size == AppWindowSize.compact),
            const SizedBox(height: AppTokens.spaceLg),
            const _QuickStart(),
          ],
        ),
      ),
      _LandingSection.packages => _Section(
        eyebrow: 'The family',
        title: 'Three packages, one idea',
        child: _Grid(
          columns: columns == 3 ? 3 : 1,
          children: [
            for (final package in landingPackages)
              _PackageCard(
                key: ValueKey(package.name),
                package: package,
                onDocs: () => _openDoc(package.doc),
              ),
          ],
        ),
      ),
      _LandingSection.conflicts => _Section(
        eyebrow: 'Conflicts',
        title: 'Resolved field by field',
        child: _Merge(onMore: () => _openDoc('conflict-resolution')),
      ),
      _LandingSection.footer => const _Footer(),
    };
    return LayoutBuilder(
      builder: (context, constraints) {
        final spare = constraints.maxWidth - AppTokens.pageMaxWidth;
        final side = spare > 2 * gutter ? spare / 2 : gutter;
        return SuperListView.builder(
          padding: .fromLTRB(side, AppTokens.spaceXl, side, AppTokens.space2xl),
          // The page's few long sections, laid out ahead of the reader: the
          // scrollbar knows the page's length from the start.
          extentPrecalculationPolicy: _extents,
          itemCount: _LandingSection.values.length,
          itemBuilder: (context, index) =>
              section(_LandingSection.values[index]),
        );
      },
    );
  }
}

/// The landing page's sections, top to bottom: the list builds one when it
/// lays it out.
enum _LandingSection { hero, features, howItWorks, packages, conflicts, footer }

class _Hero extends StatelessWidget {
  const new({
    required this.size,
    required this.onQuickStart,
    required this.onDemo,
    required this.onSearch,
  });

  final AppWindowSize size;
  final VoidCallback onQuickStart;
  final VoidCallback onDemo;
  final VoidCallback onSearch;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = AppColors.of(context);
    final typography = AppTypography.of(context);
    final phone = size == AppWindowSize.compact;
    final quickStart = FilledButton.icon(
      onPressed: onQuickStart,
      icon: const Icon(LucideIcons.bookOpen),
      label: const Text('Quick start'),
    );
    final demo = OutlinedButton.icon(
      onPressed: onDemo,
      icon: const Icon(LucideIcons.listChecks),
      label: const Text('Try the demo'),
    );
    final words = Column(
      crossAxisAlignment: .stretch,
      children: [
        Text(
          'OFFLINE-FIRST SYNC FOR DART & FLUTTER',
          style: typography.eyebrow.copyWith(color: colors.inkMuted),
        ),
        const SizedBox(height: AppTokens.spaceSm),
        Text(
          'Read locally. Sync when ready.',
          style: phone
              ? theme.textTheme.displaySmall
              : theme.textTheme.displayLarge,
        ),
        const SizedBox(height: AppTokens.spaceMd),
        Text(
          'An outbox on drift, conflicts settled field by field, full-text '
          'search over your own tables, and a wake-up from the server when '
          'another device changed something.',
          style: typography.lead.copyWith(color: colors.ink),
        ),
        const SizedBox(height: AppTokens.spaceLg),
        if (phone) ...[
          quickStart,
          const SizedBox(height: AppTokens.spaceSm),
          demo,
        ] else
          Wrap(
            spacing: AppTokens.spaceSmPlus,
            runSpacing: AppTokens.spaceSmPlus,
            children: [quickStart, demo],
          ),
        const SizedBox(height: AppTokens.spaceSm),
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: TextButton.icon(
            onPressed: onSearch,
            icon: const Icon(LucideIcons.search),
            label: const Text('Search the docs'),
          ),
        ),
        const SizedBox(height: AppTokens.spaceMd),
        const AppCodeBlock(code: landingInstall, language: 'bash'),
      ],
    );
    // The two diagrams are one group at every width — the single client
    // above the multi-client, one gap apart: beside the words on a
    // desktop, under them anywhere narrower.
    const diagrams = Column(
      crossAxisAlignment: .stretch,
      children: [
        AppSyncDiagram(),
        SizedBox(height: AppTokens.spaceLg),
        AppSyncDiagram(scene: AppSyncScene.multi),
      ],
    );
    if (size != AppWindowSize.expanded) {
      return Column(
        crossAxisAlignment: .stretch,
        children: [
          words,
          const SizedBox(height: AppTokens.spaceLg),
          diagrams,
        ],
      );
    }
    return Row(
      crossAxisAlignment: .start,
      children: [
        Expanded(flex: 7, child: words),
        const SizedBox(width: AppTokens.spaceXl),
        const Expanded(flex: 5, child: diagrams),
      ],
    );
  }
}

class _Section extends StatelessWidget {
  const new({required this.eyebrow, required this.title, required this.child});

  final String eyebrow;
  final String title;
  final Widget child;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const .only(top: AppTokens.space3xl),
    child: Column(
      crossAxisAlignment: .stretch,
      children: [
        AppSectionHeader(eyebrow: eyebrow, title: title),
        const SizedBox(height: AppTokens.spaceLg),
        child,
      ],
    ),
  );
}

/// Children in [columns] equal columns, top-aligned, with room for the
/// cards' shadows.
class _Grid extends StatelessWidget {
  const new({required this.columns, required this.children});

  final int columns;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: .stretch,
    children: [
      for (var start = 0; start < children.length; start += columns)
        Padding(
          padding: const .only(bottom: AppTokens.spaceLg),
          child: Row(
            crossAxisAlignment: .start,
            children: [
              for (var i = start; i < start + columns; i++) ...[
                if (i > start) const SizedBox(width: AppTokens.spaceLg),
                Expanded(
                  child: i < children.length
                      ? children[i]
                      : const SizedBox.shrink(),
                ),
              ],
            ],
          ),
        ),
    ],
  );
}

class _FeatureCard extends StatelessWidget {
  const new({super.key, required this.feature, required this.onOpen});

  final LandingFeature feature;
  final VoidCallback? onOpen;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = AppColors.of(context);
    return AppCard(
      onTap: onOpen,
      semanticLabel: feature.title,
      child: Column(
        crossAxisAlignment: .start,
        children: [
          Row(
            children: [
              DecoratedBox(
                decoration: AppDecorations.sticker(colors, AppTone.accent),
                child: Padding(
                  // A 32 px sticker around a 20 px icon.
                  padding: const .all(AppTokens.spaceSmPlus / 2),
                  child: Icon(
                    feature.icon,
                    size: AppTokens.iconMd,
                    color: colors.stickerInk,
                  ),
                ),
              ),
              const SizedBox(width: AppTokens.spaceSmPlus),
              Expanded(
                child: Text(feature.title, style: theme.textTheme.titleMedium),
              ),
            ],
          ),
          const SizedBox(height: AppTokens.spaceSmPlus),
          Text(feature.details, style: theme.textTheme.bodyMedium),
        ],
      ),
    );
  }
}

class _Steps extends StatelessWidget {
  const new({required this.stacked});

  final bool stacked;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final steps = [
      for (final (index, (title, sentence)) in landingSteps.indexed)
        Column(
          crossAxisAlignment: .start,
          children: [
            AppStamp('0${index + 1}', tone: AppTone.accent),
            const SizedBox(height: AppTokens.spaceSm),
            Text(title, style: theme.textTheme.titleMedium),
            const SizedBox(height: AppTokens.spaceXs),
            Text(sentence, style: theme.textTheme.bodyMedium),
          ],
        ),
    ];
    if (stacked) {
      return Column(
        crossAxisAlignment: .stretch,
        children: [
          for (final step in steps)
            Padding(
              padding: const .only(bottom: AppTokens.spaceLg),
              child: step,
            ),
        ],
      );
    }
    return Row(
      crossAxisAlignment: .start,
      children: [
        for (final (index, step) in steps.indexed) ...[
          if (index > 0) const SizedBox(width: AppTokens.spaceLg),
          Expanded(child: step),
        ],
      ],
    );
  }
}

/// The quick start's files, one at a time: which one is shown is kept in a
/// [ValueCubit] its provider owns.
class _QuickStart extends StatelessWidget {
  const new();

  @override
  Widget build(BuildContext context) => BlocSignalProvider<ValueCubit<int>>(
    create: (_) => ValueCubit(0, name: 'QuickStartFile'),
    child: BlocSignalBuilder<ValueCubit<int>, int>(
      builder: (context, shown) {
        final (name, language, code) = landingQuickStart[shown];
        return Column(
          crossAxisAlignment: .stretch,
          children: [
            Wrap(
              spacing: AppTokens.spaceSm,
              runSpacing: AppTokens.spaceSm,
              children: [
                for (final (index, (label, _, _)) in landingQuickStart.indexed)
                  ChoiceChip(
                    key: ValueKey(label),
                    label: Text(label),
                    selected: index == shown,
                    onSelected: (_) =>
                        context.read<ValueCubit<int>>().set(index),
                  ),
              ],
            ),
            const SizedBox(height: AppTokens.spaceMd),
            AppCodeBlock(code: code, language: language, title: name),
          ],
        );
      },
    ),
  );
}

class _PackageCard extends StatelessWidget {
  const new({super.key, required this.package, required this.onDocs});

  final LandingPackage package;
  final VoidCallback onDocs;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = AppColors.of(context);
    final typography = AppTypography.of(context);
    final companion = package.companion;
    return AppCard(
      raised: false,
      child: Column(
        crossAxisAlignment: .stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  package.name,
                  style: typography.data.copyWith(
                    color: colors.ink,
                    fontWeight: .w700,
                  ),
                ),
              ),
              AppStamp(package.version, tone: AppTone.info),
            ],
          ),
          const SizedBox(height: AppTokens.spaceSm),
          Text(package.summary, style: theme.textTheme.bodyMedium),
          if (companion != null) ...[
            const SizedBox(height: AppTokens.spaceXs),
            Text('With $companion.', style: theme.textTheme.bodySmall),
          ],
          const SizedBox(height: AppTokens.spaceMd),
          AppCodeBlock(code: package.snippet, language: 'dart'),
          const SizedBox(height: AppTokens.spaceSm),
          Wrap(
            spacing: AppTokens.spaceSm,
            children: [
              TextButton(
                onPressed: onDocs,
                child: const Text('Read the guide'),
              ),
              TextButton(
                onPressed: () => unawaited(
                  openExternal(
                    Uri.parse('https://pub.dev/packages/${package.name}'),
                  ),
                ),
                child: const Text('pub.dev'),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _Merge extends StatelessWidget {
  const new({required this.onMore});

  final VoidCallback onMore;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: .stretch,
    children: [
      Text(
        'Each write says which fields it changed. When the server answers '
        "with a conflict, autoPreserve keeps your fields and the server's "
        'others — a change made on another device survives yours.',
        style: AppTypography.of(context).prose
            .copyWith(color: AppColors.of(context).ink),
      ),
      const SizedBox(height: AppTokens.spaceMd),
      const AppCodeBlock(code: landingMerge, title: 'autoPreserve'),
      const SizedBox(height: AppTokens.spaceSm),
      Align(
        alignment: AlignmentDirectional.centerStart,
        child: TextButton.icon(
          onPressed: onMore,
          icon: const Icon(LucideIcons.arrowRight),
          label: const Text('Conflict resolution'),
        ),
      ),
    ],
  );
}

class _Footer extends StatelessWidget {
  const new();

  @override
  Widget build(BuildContext context) {
    final coordinator = DI.coordinator;
    final theme = Theme.of(context);
    final colors = AppColors.of(context);
    return Padding(
      padding: const .only(top: AppTokens.space3xl),
      child: DecoratedBox(
        decoration: BoxDecoration(
          border: Border(
            top: BorderSide(color: colors.ink, width: AppTokens.borderWidth),
          ),
        ),
        child: Padding(
          padding: const .only(top: AppTokens.spaceLg),
          child: Wrap(
            spacing: AppTokens.spaceLg,
            runSpacing: AppTokens.spaceSm,
            crossAxisAlignment: .center,
            children: [
              const AppLogo.mark(),
              Text(
                'MIT license. Built with the packages it documents: the '
                'docs search is search_engine.',
                style: theme.textTheme.bodySmall,
              ),
              TextButton(
                onPressed: () =>
                    unawaited(coordinator.navigate(DocsIndexRoute())),
                child: const Text('Documentation'),
              ),
              TextButton(
                onPressed: () => unawaited(
                  coordinator.navigate(DocsPageRoute(slug: 'comparison')),
                ),
                child: const Text('vs alternatives'),
              ),
              TextButton(
                onPressed: () =>
                    unawaited(openExternal(Uri.parse(DocLink.repositoryBlob))),
                child: const Text('Source'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Lays out the landing page's sections ahead of the reader.
final class _LandingExtentPrecalculationPolicy
    extends ExtentPrecalculationPolicy {
  @override
  bool shouldPrecalculateExtents(ExtentPrecalculationContext context) =>
      context.numberOfItemsWithEstimatedExtent > 0;
}
