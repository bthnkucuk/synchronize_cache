import 'dart:async';

import 'package:docs_example/config/di.dart';
import 'package:docs_example/design/design.dart';
import 'package:docs_example/features/demo/model/demo_section.dart';
import 'package:docs_example/features/demo/views/demo_tabs_view.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

/// The head of an item tab of the demo's window — a todo, a note, a page of
/// the lab: the way back to its [section], and what the page is. The window's
/// title bar stays the one bar above it.
///
/// Back goes through the coordinator, never a navigator of its own: it
/// pops what the demo's stack can pop (`tryPop`), and where there is
/// nothing to pop — an item is a tab, not a page pushed on a stack — it
/// opens the tab's section, the way its link would ([DemoTabs.open]). The
/// item's tab stays open.
final class DemoPageHeader extends StatelessWidget {
  const new({
    super.key,
    required this.title,
    required this.section,
    this.actions = const [],
  });

  final String title;

  /// Where back goes when nothing is over the window.
  final DemoSection section;

  /// Buttons at the end of the head: edit, delete…
  final List<Widget> actions;

  /// Back: a pop, or else the section.
  static Future<void> back(DemoSection section) async {
    final popped = await DI.coordinator.tryPop();
    if (popped == null) await DemoTabs.open(DemoTabs.pinnedOf(section));
  }

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    return DecoratedBox(
      decoration: BoxDecoration(
        border: Border(
          bottom: BorderSide(color: colors.rule, width: AppTokens.hairline),
        ),
      ),
      child: Padding(
        padding: const .symmetric(
          horizontal: AppTokens.spaceSm,
          vertical: AppTokens.spaceXs,
        ),
        child: Row(
          children: [
            AppIconButton(
              tooltip: 'Back to ${section.label.toLowerCase()}',
              icon: const Icon(LucideIcons.arrowLeft),
              onPressed: () => unawaited(back(section)),
            ),
            const SizedBox(width: AppTokens.spaceSm),
            Expanded(
              child: Text(
                title,
                style: Theme.of(context).textTheme.titleLarge,
                overflow: .ellipsis,
                maxLines: 1,
              ),
            ),
            ...actions,
          ],
        ),
      ),
    );
  }
}
