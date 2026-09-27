@Tags(['widget'])
library;

import 'dart:async';

import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:todo_advanced_frontend/app/device.dart';
import 'package:todo_advanced_frontend/database/device_database.dart';
import 'package:todo_advanced_frontend/session/device_settings.dart';
import 'package:todo_advanced_frontend/session/session.dart';
import 'package:todo_advanced_frontend/session/session_controller.dart';
import 'package:todo_advanced_frontend/ui/screens/sign_in_screen.dart';

/// The screen a device shows while nobody is signed in.
///
/// Opening a session is the controller's job and has its own tests; here it
/// never finishes unless a test completes `opening`, so the tests see what
/// the screen does while a sign-in is under way, and no database work runs
/// in the fake-async zone of `testWidgets`.
void main() {
  late DeviceDatabase deviceDb;
  late SessionController controller;
  late List<String> opened;
  late Completer<Session> opening;

  setUp(() async {
    deviceDb = DeviceDatabase(NativeDatabase.memory());
    opened = [];
    controller = SessionController(
      device: const Device('A'),
      settings: DeviceSettings(deviceDb),
      // Made when the sign-in asks for it, inside the test's own zone: a
      // completer from `setUp` would deliver its answer to a zone no pump
      // ever runs.
      openSession: (userId) {
        opened.add(userId);
        return (opening = Completer()).future;
      },
    );
    await DeviceSettings(deviceDb).rememberSignIn('dave');
    await DeviceSettings(deviceDb).forgetLastUser();
    await controller.restore();
  });

  tearDown(() async {
    // A sign-in the test left open stays open: nothing is waiting for it
    // once the controller is gone.
    controller.dispose();
    await deviceDb.close();
  });

  Widget app() => MultiProvider(
    providers: [
      Provider<Device>.value(value: const Device('A')),
      ChangeNotifierProvider<SessionController>.value(value: controller),
    ],
    child: const MaterialApp(home: SignInScreen()),
  );

  testWidgets('offers whoever signed in here before, then the demo users', (
    tester,
  ) async {
    await tester.pumpWidget(app());

    expect(find.text('dave · data on this device'), findsOneWidget);
    for (final user in ['alice', 'bob', 'carol']) {
      expect(find.text(user), findsOneWidget);
    }
  });

  testWidgets('tapping a user signs them in, and says whose data is '
      'opening', (tester) async {
    await tester.pumpWidget(app());

    await tester.tap(find.text('bob'));
    await tester.pump();

    expect(opened, ['bob']);
    expect(find.text('Opening bob\'s data on this device…'), findsOneWidget);
  });

  testWidgets('any name can sign in', (tester) async {
    await tester.pumpWidget(app());

    await tester.enterText(find.byType(TextField), 'Erin');
    await tester.tap(find.text('Sign in'));
    await tester.pump();

    expect(opened, ['erin']);
  });

  testWidgets('a name the backend would refuse is explained, and nothing '
      'opens', (tester) async {
    await tester.pumpWidget(app());

    await tester.enterText(find.byType(TextField), 'not a name');
    await tester.tap(find.text('Sign in'));
    await tester.pump();

    expect(opened, isEmpty);
    expect(find.textContaining('A user name is 1–32 letters'), findsOneWidget);
  });

  testWidgets('a sign-in that failed says why', (tester) async {
    // Tall enough for the list to build its last line.
    tester.view
      ..physicalSize = const Size(800, 1400)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(app());

    await tester.tap(find.text('alice'));
    await tester.pump();
    opening.completeError(StateError('the disk is full'));
    await tester.pump();
    await tester.pump();

    expect(find.textContaining('the disk is full'), findsOneWidget);
  });
}
