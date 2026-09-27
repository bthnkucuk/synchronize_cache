import 'package:bloc_signals_flutter/bloc_signals_flutter.dart';
import 'package:docs_example/config/di.dart';
import 'package:docs_example/config/router/app_route.dart';
import 'package:docs_example/config/router/coordinator.dart';
import 'package:docs_example/design/design.dart';
import 'package:docs_example/features/docs/cubit/docs_cubits.dart';
import 'package:docs_example/features/docs/cubit/docs_search_field_cubit.dart';
import 'package:docs_example/features/docs/views/docs_page_view.dart';
import 'package:docs_example/features/docs/widgets/docs_sidebar.dart';
import 'package:docs_example/features/docs/widgets/docs_toc.dart';
import 'package:docs_example/features/shell/views/site_shell_view.dart';
import 'package:flutter/material.dart';
import 'package:zenrouter/zenrouter.dart';

/// The documentation's section: its stack of pages, framed by [DocsView].
final class DocsLayout extends AppRoute with RouteLayout<AppRoute> {
  @override
  Type? get layout => SiteShellLayout;

  @override
  StackPath<RouteUnique> resolvePath(covariant AppCoordinator coordinator) =>
      coordinator.module.docsPath;

  @override
  Widget build(covariant AppCoordinator coordinator, BuildContext context) =>
      DocsView(body: buildPath(coordinator));
}

/// The documentation's frame, laid out by `AppDocsLayout`: the list of
/// pages with the search field on top, the page, and the page's headings —
/// each where the window has room for it. Below that width the masthead
/// opens the contents as a sheet and the search as its page.
///
/// The frame owns what its columns share: the list of pages, and the docs'
/// one search field ([DocsSearchFieldCubit]) — on the search page it edits
/// the page's query in place; anywhere else, typing opens the search page
/// with what was typed.
final class DocsView extends StatelessWidget {
  const new({super.key, required this.body});

  /// The docs' navigator: the page, or the search, on screen.
  final Widget body;

  @override
  Widget build(BuildContext context) {
    final docsPath = DI.coordinator.module.docsPath;
    return MultiBlocSignalProvider(
      providers: [
        BlocSignalProvider<DocsManifestCubit>(
          create: (_) => DocsManifestCubit(DI.docs)..load(),
        ),
        BlocSignalProvider<DocsSearchFieldCubit>(
          create: (_) => DocsSearchFieldCubit(docsPath),
        ),
      ],
      child: ListenableBuilder(
        listenable: docsPath,
        builder: (context, _) {
          final page = switch (docsPath.activeRoute) {
            final DocsPageRoute page => page,
            _ => null,
          };
          return AppDocsLayout(
            sidebar: DocsSidebar(
              current: page,
              showOutline: !AppDocsColumns.of(context).showsToc,
            ),
            content: body,
            toc: page == null ? null : DocsToc(route: page),
          );
        },
      ),
    );
  }
}
