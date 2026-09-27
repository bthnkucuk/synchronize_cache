import 'package:docs_example/features/design/views/design_view.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers/docs_bundle.dart';
import '../helpers/test_app.dart';

void main() {
  late DocsTestBundle bundle;
  setUpAll(() => bundle = DocsTestBundle.load());

  testWidgets('debug', (tester) async {
    final app = TestApp(bundle: bundle);
    await app.pump(tester, location: '/design', screen: TestScreen.phone);
    final label = 'Open a sheet route';
    await tester.scrollUntilVisible(
      find.text(label),
      400,
      scrollable: find
          .descendant(
            of: find.byType(DesignView),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    print(tester.getRect(find.text(label)));
    print(find.text(label).hitTestable().evaluate().length);
    final button = find.ancestor(of: find.text(label), matching: find.byWidgetPredicate((w) => w is ButtonStyleButton));
    print(tester.widget<ButtonStyleButton>(button).enabled);
    await tester.tap(find.text(label));
    await app.settle(tester);
    print(app.location);
    print(app.coordinator.module.homePath.stack);
    await app.close(tester);
  });
}
