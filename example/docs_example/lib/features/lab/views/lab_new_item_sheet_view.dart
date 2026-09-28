import 'dart:async';

import 'package:bloc_signals_flutter/bloc_signals_flutter.dart';
import 'package:docs_example/config/di.dart';
import 'package:docs_example/config/router/app_route.dart';
import 'package:docs_example/config/router/coordinator.dart';
import 'package:docs_example/config/router/module.dart';
import 'package:docs_example/config/router/rules/sign_in_required_rule.dart';
import 'package:docs_example/config/router/stacked_route.dart';
import 'package:docs_example/design/design.dart';
import 'package:docs_example/features/demo/views/demo_view.dart';
import 'package:docs_example/features/lab/cubit/lab_new_item_cubit.dart';
import 'package:docs_example/features/lab/data/search_lab_data.dart';
import 'package:docs_example/features/lab/views/search_lab_view.dart';
import 'package:docs_example/features/search/model/search_kind.dart';
import 'package:docs_example/features/session/cubit/session_cubit.dart';
import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

/// `/app/lab/search/new`: the Search lab's "Add one item" — a form in a
/// sheet over the window: one row written by hand, and how long it took to
/// turn up in a search.
final class LabNewItemSheetRoute extends AppRoute
    with RequiresSignIn, StackedRoute, RouteSheet {
  @override
  String get sheetName => 'LabNewItemSheet';

  /// Opened by its URL, over the Search lab.
  @override
  AppRoute get parent => SearchLabRoute();

  /// Over the window, on the demo's stack.
  @override
  Type? get layout => DemoLayout;

  @override
  Uri toUri() => appLocation(DemoRouteId.labNewItem);

  @override
  Widget build(covariant AppCoordinator coordinator, BuildContext context) {
    final session = DI.session.value.session;
    if (session == null) return const SizedBox.shrink();
    return BlocSignalProvider<LabNewItemCubit>(
      create: (_) =>
          LabNewItemCubit(data: session.labData, search: session.search),
      child: const LabNewItemSheetView(),
    );
  }
}

/// The kind, the channel of a message, its two fields, and the time it
/// took — nobody tells the index about the row.
final class const LabNewItemSheetView({super.key}) extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    final form = context.read<LabNewItemCubit>();
    return BlocSignalBuilder<LabNewItemCubit, LabNewItemState>(
      builder: (context, state) {
        final enabled = !state.running;
        final result = state.result;
        return AppSheetLayout(
          title: 'Add one item',
          subtitle:
              'Write a single row and watch how long it takes to turn up in '
              'a search. Nobody tells the index about it.',
          body: Column(
            crossAxisAlignment: .stretch,
            children: [
              SegmentedButton<String>(
                showSelectedIcon: false,
                segments: [
                  for (final kind in labKinds)
                    ButtonSegment(
                      value: kind,
                      label: Text(SearchKind.labelOf(kind)),
                    ),
                ],
                selected: {state.kind},
                onSelectionChanged: enabled
                    ? (kind) => form.setKind(kind.single)
                    : null,
              ),
              if (state.kind == 'messages') ...[
                const SizedBox(height: AppTokens.spaceSmPlus),
                Wrap(
                  spacing: AppTokens.spaceSm,
                  runSpacing: AppTokens.spaceSm,
                  children: [
                    for (final channel in labChannels)
                      ChoiceChip(
                        label: Text('#$channel'),
                        selected: state.channel == channel,
                        onSelected: enabled
                            ? (_) => form.setChannel(channel)
                            : null,
                      ),
                  ],
                ),
              ],
              const SizedBox(height: AppTokens.spaceMd),
              TextField(
                controller: form.title,
                enabled: enabled,
                decoration: InputDecoration(labelText: state.titleLabel),
              ),
              const SizedBox(height: AppTokens.spaceSmPlus),
              TextField(
                controller: form.body,
                enabled: enabled,
                minLines: 2,
                maxLines: 5,
                decoration: const InputDecoration(labelText: 'Text'),
              ),
              if (result != null) ...[
                const SizedBox(height: AppTokens.spaceMd),
                AppCallout(
                  tone: state.found ? AppTone.positive : AppTone.caution,
                  child: Text(result),
                ),
              ],
            ],
          ),
          actions: [
            FilledButton.icon(
              onPressed: enabled ? () => unawaited(form.addAndTime()) : null,
              icon: state.running
                  ? const SizedBox.square(
                      dimension: AppTokens.iconSm,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(LucideIcons.timer),
              label: Text(state.running ? 'Timing…' : 'Add it and time it'),
            ),
          ],
        );
      },
    );
  }
}
