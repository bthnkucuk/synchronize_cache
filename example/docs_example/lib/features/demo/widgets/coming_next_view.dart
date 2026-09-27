import 'package:docs_example/design/design.dart';
import 'package:docs_example/features/demo/model/demo_feature.dart';
import 'package:docs_example/features/demo/widgets/demo_page_header.dart';
import 'package:flutter/material.dart';
import 'package:super_sliver_list/super_sliver_list.dart';

/// Stands in for a screen of the demo that is not ported yet: says what it
/// will be — the part of todo_advanced it comes from — under the site's
/// masthead, with the sign-in and the sync status that already work.
///
/// A tab sits under the strip of tabs; a screen pushed over the tabs has a
/// header with the way back.
final class ComingNextView extends StatelessWidget {
  const new({super.key, required this.feature});

  final DemoFeature feature;

  @override
  Widget build(BuildContext context) {
    final rows = <Widget>[
      AppSectionHeader(
        eyebrow: 'Coming next',
        title: feature.title,
        subtitle: 'Ported from the todo_advanced example.',
      ),
      const SizedBox(height: AppTokens.spaceMd),
      for (final line in feature.coming)
        AppListRow(
          key: ValueKey(line),
          leading: Icon(feature.icon),
          title: Text(line),
          titleMaxLines: 4,
        ),
    ];
    final body = SuperListView.builder(
      padding: const EdgeInsets.all(AppTokens.spaceLg),
      itemCount: rows.length,
      itemBuilder: (context, index) => rows[index],
    );
    if (feature.tab) return body;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        DemoPageHeader(title: feature.title),
        Expanded(child: body),
      ],
    );
  }
}
