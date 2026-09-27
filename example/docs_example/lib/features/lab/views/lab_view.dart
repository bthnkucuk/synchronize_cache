import 'package:docs_example/config/router/app_route.dart';
import 'package:docs_example/config/router/coordinator.dart';
import 'package:docs_example/config/router/module.dart';
import 'package:docs_example/config/router/rules/sign_in_required_rule.dart';
import 'package:docs_example/features/demo/model/demo_feature.dart';
import 'package:docs_example/features/demo/views/demo_tabs_view.dart';
import 'package:docs_example/features/demo/widgets/coming_next_view.dart';
import 'package:flutter/widgets.dart';

/// `/app/lab`: the lab tab — the experiments.
final class LabTab extends AppRoute with RequiresSignIn, DemoTab {
  @override
  Uri toUri() => appLocation(DemoRouteId.lab);

  @override
  Widget build(covariant AppCoordinator coordinator, BuildContext context) =>
      const LabView();
}

/// What the tab will be — ported from todo_advanced in the next phase; for
/// now it says so.
final class const LabView({super.key}) extends StatelessWidget {
  @override
  Widget build(BuildContext context) =>
      const ComingNextView(feature: DemoFeature.lab);
}
