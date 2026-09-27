import 'package:docs_example/config/router/app_route.dart';
import 'package:docs_example/config/router/coordinator.dart';
import 'package:docs_example/config/router/module.dart';
import 'package:docs_example/config/router/rules/sign_in_required_rule.dart';
import 'package:docs_example/config/router/stacked_route.dart';
import 'package:docs_example/features/demo/model/demo_feature.dart';
import 'package:docs_example/features/demo/views/demo_view.dart';
import 'package:docs_example/features/demo/widgets/coming_next_view.dart';
import 'package:docs_example/features/todos/views/todos_view.dart';
import 'package:flutter/widgets.dart';

/// `/app/todos/:id`: one todo, pushed over the todos tab.
final class TodoDetailRoute extends AppRoute with RequiresSignIn, StackedRoute {
  new({required this.id});

  final String id;

  @override
  List<Object?> get props => [id];

  @override
  AppRoute get parent => TodosTab();

  @override
  Type? get layout => DemoLayout;

  @override
  Uri toUri() => appLocation(DemoRouteId.todo, pathParameters: {'id': id});

  @override
  Widget build(covariant AppCoordinator coordinator, BuildContext context) =>
      TodoDetailView(id: id);
}

/// What the page will be — ported from todo_advanced in the next phase; for
/// now it says so.
final class TodoDetailView extends StatelessWidget {
  const new({super.key, required this.id});

  final String id;

  @override
  Widget build(BuildContext context) =>
      const ComingNextView(feature: DemoFeature.todo);
}
