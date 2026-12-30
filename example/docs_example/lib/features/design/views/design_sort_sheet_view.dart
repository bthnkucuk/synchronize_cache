import 'dart:async';

import 'package:bloc_signals_flutter/bloc_signals_flutter.dart';
import 'package:docs_example/config/di.dart';
import 'package:docs_example/config/router/app_route.dart';
import 'package:docs_example/config/router/coordinator.dart';
import 'package:docs_example/config/router/module.dart';
import 'package:docs_example/config/router/stacked_route.dart';
import 'package:docs_example/core/message/message.dart';
import 'package:docs_example/core/message/message_sink.dart';
import 'package:docs_example/core/value_cubit.dart';
import 'package:docs_example/design/design.dart';
import 'package:docs_example/features/design/views/design_view.dart';
import 'package:material_ui/material_ui.dart';
import 'package:zenrouter/zenrouter.dart';

/// `/design/sort`: a picker as a sheet route over the gallery. It pops the
/// order picked — a `String` — or `null` when it is closed; whoever pushed
/// it goes on from there: the gallery says what came back ([picked]).
///
/// Opened from its URL, nobody waits for its answer: it lies over the
/// gallery ([StackedRoute]), and says what was picked itself — the pick is
/// still an event (QA 2026-09-28 #10).
final class DesignSortSheetRoute extends AppRoute
    with StackedRoute, RouteSheet {
  @override
  String get sheetName => 'DesignSortSheet';

  /// What a pick of [sort] says.
  static Message picked(String sort) =>
      Message('Sorted by $sort', importance: MessageImportance.info);

  bool _said = false;

  @override
  void onDidPop(Object? result, covariant CoordinatorCore? coordinator) {
    super.onDidPop(result, coordinator);
    // Once — the path's pop and the navigator's both call this — and after
    // the navigator's update, which the second comes from.
    if (_said || !openedFromUrl || result is! String) return;
    _said = true;
    scheduleMicrotask(picked(result).send);
  }

  @override
  AppRoute get parent => DesignRoute();

  @override
  Uri toUri() => appLocation(DesignRouteId.sort);

  /// The orders offered, with what each does.
  static const sorts = [
    ('best match', 'Grouped by kind, best first'),
    ('newest', 'Newest first, across kinds'),
  ];

  @override
  Widget build(covariant AppCoordinator coordinator, BuildContext context) =>
      const DesignSortSheetView();
}

/// "Sort results": the orders as choice cards — the picked one is what
/// Apply pops.
final class const DesignSortSheetView({super.key}) extends StatelessWidget {
  @override
  Widget build(BuildContext context) => BlocSignalProvider<ValueCubit<String>>(
    create: (_) =>
        ValueCubit(DesignSortSheetRoute.sorts.first.$1, name: 'DesignSortPick'),
    child: BlocSignalBuilder<ValueCubit<String>, String>(
      builder: (context, picked) => AppSheetLayout(
        title: 'Sort results',
        subtitle: 'A picker with a path of its own; it pops what you pick.',
        body: Column(
          crossAxisAlignment: .stretch,
          children: [
            for (final (sort, value) in DesignSortSheetRoute.sorts) ...[
              AppChoiceCard(
                key: ValueKey(sort),
                label: sort,
                value: value,
                selected: picked == sort,
                onTap: () => context.read<ValueCubit<String>>().set(sort),
              ),
              const SizedBox(height: AppTokens.spaceSm),
            ],
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => unawaited(DI.coordinator.pop()),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => unawaited(DI.coordinator.pop(picked)),
            child: const Text('Apply'),
          ),
        ],
      ),
    ),
  );
}
