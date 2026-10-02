import 'dart:async';

import 'package:docs_example/features/demo/views/demo_tabs_view.dart';
import 'package:docs_example/features/todos/views/todo_detail_view.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers/docs_bundle.dart';
import '../helpers/test_app.dart';

/// The app brought back by Flutter's restoration — what Android does when
/// it killed the app's process while the app was away and the reader comes
/// back to it: the activity made again with its saved state, the router's
/// paths restored in the first frame, under the router that listens to
/// them.
///
/// On the emulator the demo came back on its tab, and the first frame
/// reported "setState() or markNeedsBuild() called during build … Router"
/// from `TabsPath.restore`, which told its listeners while the frame was
/// being built (the Android round's A5).
void main() {
  late DocsTestBundle bundle;
  setUpAll(() => bundle = DocsTestBundle.load());

  testWidgets('a restart restores the demo where it was — the tab opened, '
      'the active one — in a first frame that builds nothing twice', (
    tester,
  ) async {
    final app = TestApp(bundle: bundle, signedIn: 'alice');
    await app.pump(tester, location: '/app/todos', screen: TestScreen.phone);
    final todo = await TestApp.drive(
      tester,
      app.session.value.session!.todos.create(title: 'Harbour inspection'),
    );
    unawaited(DemoTabs.open(TodoDetailRoute(id: todo.id)));
    await app.settle(tester);
    expect(app.location.path, '/app/todos/${todo.id}');

    await tester.restartAndRestore();
    final error = tester.takeException();
    await app.settle(tester);

    expect(error, isNull, reason: 'the first frame after the restart');
    expect(app.location.path, '/app/todos/${todo.id}');
    expect(
      DemoTabs.byId('/app/todos/${todo.id}'),
      isNotNull,
      reason: 'the tab opened is open again',
    );

    await app.close(tester);
  });
}
