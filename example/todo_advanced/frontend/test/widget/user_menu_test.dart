@Tags(['widget'])
library;

import 'dart:async';

import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:todo_advanced_frontend/app/device.dart';
import 'package:todo_advanced_frontend/auth/auth_client.dart';
import 'package:todo_advanced_frontend/database/database.dart';
import 'package:todo_advanced_frontend/database/device_database.dart';
import 'package:todo_advanced_frontend/services/sync_service.dart';
import 'package:todo_advanced_frontend/session/device_settings.dart';
import 'package:todo_advanced_frontend/session/session.dart';
import 'package:todo_advanced_frontend/session/session_controller.dart';
import 'package:todo_advanced_frontend/ui/widgets/user_menu.dart';

import '../helpers/fake_backend.dart';

/// The user in the app bar: who is signed in, and the way to somebody else.
///
/// Alice's session is real and opened in `setUp`, outside the fake-async
/// zone of `testWidgets`. What the menu asks of the controller is recorded
/// instead of carried out: switching and forgetting have tests of their own.
void main() {
  late Session session;
  late DeviceDatabase deviceDb;
  late SessionController controller;
  late List<String> opened;
  late List<String> deleted;

  setUp(() async {
    final backend = FakeBackend();
    session = await Session.open(
      SessionEnvironment(
        backendUrl: Uri.parse('http://backend.test'),
        device: const Device('A'),
        auth: AuthClient(
          backendUrl: Uri.parse('http://backend.test'),
          client: backend.client,
        ),
        openDatabase: (_) => AppDatabase(NativeDatabase.memory()),
        client: backend.client,
        liveUpdates: false,
      ),
      userId: 'alice',
    );
    await session.todos.create(title: 'Not sent yet');
    final deadline = DateTime.now().add(const Duration(seconds: 3));
    while (session.sync.pendingCount != 1 &&
        DateTime.now().isBefore(deadline)) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }

    deviceDb = DeviceDatabase(NativeDatabase.memory());
    final settings = DeviceSettings(deviceDb);
    await settings.rememberSignIn('dave');
    await settings.forgetLastUser();
    opened = [];
    deleted = [];
    controller = SessionController(
      device: const Device('A'),
      settings: settings,
      openSession: (userId) {
        opened.add(userId);
        return Completer<Session>().future;
      },
      deleteDatabase: (name) async => deleted.add(name),
    );
    await controller.restore();
  });

  tearDown(() async {
    controller.dispose();
    await session.close();
    await deviceDb.close();
  });

  Widget app() => MultiProvider(
    providers: [
      Provider<Session>.value(value: session),
      ChangeNotifierProvider<SessionController>.value(value: controller),
      ChangeNotifierProvider<SyncService>.value(value: session.sync),
    ],
    child: MaterialApp(
      home: Scaffold(appBar: AppBar(actions: const [UserMenu()])),
    ),
  );

  Future<void> openMenu(WidgetTester tester) async {
    await tester.tap(find.text('alice'));
    await tester.pumpAndSettle();
  }

  testWidgets('shows who is signed in, the others by name, and the way '
      'out', (tester) async {
    await tester.pumpWidget(app());
    await openMenu(tester);

    expect(find.text('Signed in as alice'), findsOneWidget);
    for (final other in ['dave', 'bob', 'carol']) {
      expect(find.text('Switch to $other'), findsOneWidget);
    }
    expect(find.text('Switch to alice'), findsNothing);
    expect(find.text('Another user…'), findsOneWidget);
    expect(find.text('Sign out'), findsOneWidget);
    expect(find.text('Forget alice on this device'), findsOneWidget);
  });

  testWidgets('switching asks for the other user', (tester) async {
    await tester.pumpWidget(app());
    await openMenu(tester);

    await tester.tap(find.text('Switch to bob'));
    await tester.pumpAndSettle();

    expect(opened, ['bob']);
  });

  testWidgets('another user can be any name', (tester) async {
    await tester.pumpWidget(app());
    await openMenu(tester);

    await tester.tap(find.text('Another user…'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'Erin');
    await tester.tap(find.widgetWithText(FilledButton, 'Sign in'));
    await tester.pumpAndSettle();

    expect(opened, ['erin']);
  });

  testWidgets('forgetting says what would be lost, and asks first', (
    tester,
  ) async {
    await tester.pumpWidget(app());
    await openMenu(tester);
    await tester.tap(find.text('Forget alice on this device'));
    await tester.pumpAndSettle();

    expect(
      find.textContaining('the 1 change(s) that were never sent are lost'),
      findsOneWidget,
    );
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(deleted, isEmpty);

    await openMenu(tester);
    await tester.tap(find.text('Forget alice on this device'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(TextButton, 'Forget'));
    await tester.pumpAndSettle();

    expect(deleted, ['todo_advanced_a_alice']);
  });
}
