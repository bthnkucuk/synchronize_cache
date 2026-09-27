import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:todo_advanced_frontend/database/device_database.dart';
import 'package:todo_advanced_frontend/session/device_settings.dart';

void main() {
  late DeviceDatabase db;
  late DeviceSettings settings;

  setUp(() {
    db = DeviceDatabase(NativeDatabase.memory());
    settings = DeviceSettings(db);
  });

  tearDown(() => db.close());

  test(
    'a sign-in is remembered as the last one, and as a known user',
    () async {
      await settings.rememberSignIn('alice');
      await settings.rememberSignIn('bob');
      await settings.rememberSignIn('alice');

      expect(await settings.lastUser(), 'alice');
      expect(await settings.knownUsers(), ['alice', 'bob']);
    },
  );

  test('forgetting the last user keeps them known', () async {
    await settings.rememberSignIn('alice');

    await settings.forgetLastUser();

    expect(await settings.lastUser(), isNull);
    expect(await settings.knownUsers(), ['alice']);
  });

  test('forgetting a user drops them from both', () async {
    await settings.rememberSignIn('alice');
    await settings.rememberSignIn('bob');

    await settings.forgetUser('bob');

    expect(await settings.lastUser(), isNull);
    expect(await settings.knownUsers(), ['alice']);
  });
}
