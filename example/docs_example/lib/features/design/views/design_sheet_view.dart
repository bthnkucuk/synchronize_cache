import 'dart:async';

import 'package:docs_example/config/di.dart';
import 'package:docs_example/config/router/app_route.dart';
import 'package:docs_example/config/router/coordinator.dart';
import 'package:docs_example/config/router/module.dart';
import 'package:docs_example/config/router/stacked_route.dart';
import 'package:docs_example/design/design.dart';
import 'package:docs_example/features/design/views/design_view.dart';
import 'package:material_ui/material_ui.dart';

/// `/design/sheet`: a form as a sheet route over the gallery — the shape of
/// `/app/todos/:id/edit` to come. Pushed from the gallery, the gallery stays
/// beneath it; opened from its URL, it finds the gallery beneath it
/// ([StackedRoute]).
final class DesignSheetRoute extends AppRoute with StackedRoute, RouteSheet {
  @override
  String get sheetName => 'DesignSheet';

  @override
  AppRoute get parent => DesignRoute();

  @override
  Uri toUri() => appLocation(DesignRouteId.sheet);

  @override
  Widget build(covariant AppCoordinator coordinator, BuildContext context) =>
      const DesignSheetView();
}

/// "Edit todo": two fields and the design's note on where an edit goes.
/// Save closes the sheet.
final class const DesignSheetView({super.key}) extends StatelessWidget {
  @override
  Widget build(BuildContext context) => AppSheetLayout(
    title: 'Edit todo',
    subtitle: '/app/todos/7f3a/edit',
    body: const Column(
      crossAxisAlignment: .stretch,
      children: [
        TextField(
          autofillHints: null,
          key: ValueKey('title'),
          decoration: InputDecoration(labelText: 'Title'),
        ),
        SizedBox(height: AppTokens.spaceMd),
        TextField(
          autofillHints: null,
          maxLines: 3,
          decoration: InputDecoration(labelText: 'Description (optional)'),
        ),
        SizedBox(height: AppTokens.spaceMd),
        AppCallout(
          tone: AppTone.info,
          child: Text('Saved here first; sent with the next sync.'),
        ),
      ],
    ),
    actions: [
      FilledButton(
        onPressed: () => unawaited(DI.coordinator.pop()),
        child: const Text('Save'),
      ),
    ],
  );
}
