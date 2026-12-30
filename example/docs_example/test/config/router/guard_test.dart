import 'package:docs_example/core/device.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../helpers/docs_bundle.dart';
import '../../helpers/test_app.dart';

/// The demo needs somebody signed in: a visitor of `/app/**` is sent to the
/// sign-in with the way back in `?next=`, and taken there once signed in.
void main() {
  late DocsTestBundle bundle;
  setUpAll(() => bundle = DocsTestBundle.load());

  testWidgets('a visitor of /app/notes signs in and is back at the notes', (
    tester,
  ) async {
    final app = TestApp(bundle: bundle);
    await app.pump(tester, location: '/app/notes', screen: TestScreen.phone);

    expect(app.location.path, '/app/sign-in');
    expect(app.location.queryParameters['next'], '/app/notes');
    expect(find.text('Who is using this device?'), findsOneWidget);

    await tester.tap(find.text('ALICE'));
    await app.settle(tester);

    expect(app.session.value.userId, 'alice');
    expect(app.location.path, '/app/notes');
    expect(tester.takeException(), isNull);

    await app.close(tester);
  });

  testWidgets('the device in the URL stays through the sign-in', (
    tester,
  ) async {
    final app = TestApp(bundle: bundle, device: const Device('B'));
    await app.pump(tester, location: '/app/lab?device=B');

    expect(app.location.path, '/app/sign-in');
    expect(app.location.queryParameters, {'next': '/app/lab', 'device': 'B'});

    await tester.tap(find.text('BOB'));
    await app.settle(tester);

    expect(app.location.toString(), '/app/lab?device=B');
    expect(app.session.value.session!.databaseName, 'docs_example_b_bob');

    await app.close(tester);
  });

  testWidgets('any name signs in; one the backend would refuse is '
      'explained', (tester) async {
    final app = TestApp(bundle: bundle);
    await app.pump(tester, location: '/app/sign-in', screen: TestScreen.phone);

    // The field's rule wraps (DESIGN.md, Inputs): Sign in is scrolled to.
    final signIn = find.widgetWithText(FilledButton, 'Sign in');
    await tester.enterText(find.byType(TextField), 'no spaces please');
    await tester.ensureVisible(signIn);
    await tester.pump();
    await tester.tap(signIn);
    await app.settle(tester);
    expect(find.textContaining('A user name is'), findsOneWidget);
    expect(app.session.value.signedIn, isFalse);

    await tester.enterText(find.byType(TextField), 'dora');
    await tester.ensureVisible(signIn);
    await tester.pump();
    await tester.tap(signIn);
    await app.settle(tester);
    expect(app.session.value.userId, 'dora');
    expect(app.location.path, '/app/todos');

    await app.close(tester);
  });

  testWidgets('someone signed in who opens the sign-in goes on to where it '
      'leads', (tester) async {
    final app = TestApp(bundle: bundle, signedIn: 'alice');
    await app.pump(tester, location: '/app/sign-in?next=/app/lab');

    expect(app.location.path, '/app/lab');

    await app.close(tester);
  });

  testWidgets('signing out on a screen of the demo shows the sign-in, with '
      'the way back', (tester) async {
    final app = TestApp(bundle: bundle, signedIn: 'alice');
    await app.pump(tester, location: '/app/notes', screen: TestScreen.phone);

    await tester.tap(find.byTooltip('Signed in as alice'));
    await app.settle(tester);
    await tester.tap(find.text('Sign out'));
    await app.settle(tester);

    expect(app.session.value.signedIn, isFalse);
    expect(app.location.path, '/app/sign-in');
    expect(app.location.queryParameters['next'], '/app/notes');
    expect(tester.takeException(), isNull);

    await app.close(tester);
  });
}
