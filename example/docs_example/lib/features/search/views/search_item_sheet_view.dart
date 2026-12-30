import 'package:bloc_signals_flutter/bloc_signals_flutter.dart';
import 'package:docs_example/config/router/app_route.dart';
import 'package:docs_example/config/router/coordinator.dart';
import 'package:docs_example/config/router/module.dart';
import 'package:docs_example/config/router/rules/sign_in_required_rule.dart';
import 'package:docs_example/config/router/stacked_route.dart';
import 'package:docs_example/core/loadable.dart';
import 'package:docs_example/core/loadable_view.dart';
import 'package:docs_example/design/design.dart';
import 'package:docs_example/features/demo/device_scope.dart';
import 'package:docs_example/features/demo/views/demo_view.dart';
import 'package:docs_example/features/lab/data/search_lab_data.dart';
import 'package:docs_example/features/search/model/search_kind.dart';
import 'package:docs_example/features/search/views/search_tab_view.dart';
import 'package:docs_example/features/session/cubit/session_cubit.dart';
import 'package:material_ui/material_ui.dart';

/// `/app/search/items/:kind/:id`: one of the Search lab's rows — an
/// article, a quote, a message — as a search hit opens it: a sheet over the
/// search tab. The lab's kinds have nothing to edit, so they are shown as
/// they are, an article with the text of its sections, which is what the
/// hit usually matched.
final class SearchItemSheetRoute extends AppRoute
    with RequiresSignIn, StackedRoute, RouteSheet {
  new({required this.kind, required this.id});

  /// `articles`, `quotes` or `messages`.
  final String kind;
  final String id;

  @override
  List<Object?> get props => [kind, id];

  @override
  String get sheetName => 'SearchItemSheet';

  /// Opened by its URL, over the search tab.
  @override
  AppRoute get parent => SearchTab();

  /// Over the window, on the demo's stack.
  @override
  Type? get layout => DemoLayout;

  @override
  Uri toUri() => appLocation(
    DemoRouteId.searchItem,
    pathParameters: {'kind': kind, 'id': id},
  );

  @override
  Widget build(covariant AppCoordinator coordinator, BuildContext context) {
    final session = DeviceScope.of(context).session.value.session;
    if (session == null) return const SizedBox.shrink();
    return BlocSignalProvider<LoadCubit<LabItem?>>(
      create: (_) => LoadCubit<LabItem?>(
        () => session.labData.item(kind: kind, id: id),
        name: 'SearchItemLoad',
      )..load(),
      child: SearchItemSheetView(route: this),
    );
  }
}

/// The row, as it is: its title — the author of a quote, the sender of a
/// message — its channel, and its text.
final class SearchItemSheetView extends StatelessWidget {
  const new({super.key, required this.route});

  final SearchItemSheetRoute route;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final kind = SearchKind.labelOf(route.kind);
    // Read from the device's database: within the design's delay the row
    // is simply there; a longer read keeps the sheet's header and shows the
    // loading stamp under it.
    return BlocSignalBuilder<LoadCubit<LabItem?>, Loadable<LabItem?>>(
      builder: (context, item) => LoadableView<LabItem?>(
        value: item,
        label: 'Loading the row',
        placeholder: AppSheetLayout(
          title: kind,
          subtitle: route.id,
          body: const Padding(
            padding: .all(AppTokens.spaceLg),
            child: Center(child: AppLoadingStamp('Loading the row')),
          ),
        ),
        failed: (context, error) => AppSheetLayout(
          title: kind,
          subtitle: route.id,
          body: AppCallout(
            tone: AppTone.negative,
            title: 'Could not read it',
            child: Text('$error'),
          ),
        ),
        loaded: (context, item) => item == null
            ? AppSheetLayout(
                key: const ValueKey<Symbol>(#gone),
                title: kind,
                subtitle: route.id,
                body: const AppCallout(
                  tone: AppTone.caution,
                  title: 'Not on this device any more',
                  child: Text(
                    'The Search lab wiped it, or it was never here: a '
                    'search finds only what the index holds.',
                  ),
                ),
              )
            : AppSheetLayout(
                key: const ValueKey<Symbol>(#item),
                title: item.title,
                subtitle: switch (item.scope) {
                  final scope? => '$kind in #$scope',
                  null => kind,
                },
                body: SelectableText(
                  item.body,
                  style: theme.textTheme.bodyLarge,
                ),
              ),
      ),
    );
  }
}
