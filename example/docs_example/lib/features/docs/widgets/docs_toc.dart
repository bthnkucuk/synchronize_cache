import 'package:bloc_signals_flutter/bloc_signals_flutter.dart';
import 'package:docs_example/config/di.dart';
import 'package:docs_example/core/loadable.dart';
import 'package:docs_example/design/design.dart';
import 'package:docs_example/features/docs/cubit/docs_cubits.dart';
import 'package:docs_example/features/docs/model/doc_page.dart';
import 'package:docs_example/features/docs/views/docs_page_view.dart';
import 'package:docs_example/features/docs/widgets/doc_outline.dart';
import 'package:flutter/material.dart';

/// The docs' third column: the headings of the page on screen, the one the
/// reader is at marked, each a link to itself.
final class DocsToc extends StatelessWidget {
  const new({super.key, required this.route});

  final DocsPageRoute route;

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    return BlocSignalProvider<DocPageCubit>(
      key: ValueKey(route.slug),
      create: (_) => DocPageCubit(DI.docs, route.slug)..load(),
      child: Padding(
        padding: const .fromLTRB(
          AppTokens.spaceMd,
          AppTokens.spaceLg,
          AppTokens.spaceMd,
          0,
        ),
        child: Column(
          crossAxisAlignment: .stretch,
          children: [
            // A heading node of its own: without `container` its flags went
            // up to the node around the docs page, and a screen reader's
            // heading "ON THIS PAGE" held the whole page (QA 2026-09-28 F2).
            Semantics(
              container: true,
              header: true,
              headingLevel: 2,
              child: Text(
                'ON THIS PAGE',
                style: AppTypography.of(context).eyebrow
                    .copyWith(color: colors.inkMuted),
              ),
            ),
            const SizedBox(height: AppTokens.spaceSm),
            Expanded(
              child: BlocSignalBuilder<DocPageCubit, Loadable<DocPage>>(
                builder: (context, page) => switch (page) {
                  Loaded(value: final page) => DocOutline(
                    page: page,
                    route: route,
                    onSelect: (heading) =>
                        route.showAnchor(DI.coordinator, heading.anchor),
                  ),
                  _ => const SizedBox.shrink(),
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}
