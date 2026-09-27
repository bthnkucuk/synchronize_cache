import 'package:docs_example/config/router/app_route.dart';
import 'package:docs_example/config/router/coordinator.dart';
import 'package:docs_example/config/router/module.dart';
import 'package:docs_example/config/router/rules/sign_in_required_rule.dart';
import 'package:docs_example/config/router/stacked_route.dart';
import 'package:docs_example/features/demo/model/demo_feature.dart';
import 'package:docs_example/features/demo/views/demo_view.dart';
import 'package:docs_example/features/demo/widgets/coming_next_view.dart';
import 'package:docs_example/features/lab/views/lab_view.dart';
import 'package:flutter/widgets.dart';

/// `/app/lab/users`: two users on one device, pushed over the lab tab.
final class UsersLabRoute extends AppRoute with RequiresSignIn, StackedRoute {
  @override
  AppRoute get parent => LabTab();

  @override
  Type? get layout => DemoLayout;

  @override
  Uri toUri() => appLocation(DemoRouteId.usersLab);

  @override
  Widget build(covariant AppCoordinator coordinator, BuildContext context) =>
      const UsersLabView();
}

/// What the page will be — ported from todo_advanced in the next phase; for
/// now it says so.
final class const UsersLabView({super.key}) extends StatelessWidget {
  @override
  Widget build(BuildContext context) =>
      const ComingNextView(feature: DemoFeature.usersLab);
}
