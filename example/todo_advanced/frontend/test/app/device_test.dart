import 'package:flutter_test/flutter_test.dart';
import 'package:todo_advanced_frontend/app/device.dart';

void main() {
  test('every user has a database of their own on every device', () {
    expect(const Device('A').databaseNameFor('alice'), 'todo_advanced_a_alice');
    expect(const Device('B').databaseNameFor('alice'), 'todo_advanced_b_alice');
    expect(const Device('A').databaseNameFor('bob'), 'todo_advanced_a_bob');
  });

  test('the device\'s own database cannot be any user\'s, nor one from '
      'before users', () {
    const device = Device('A');

    expect(device.settingsDatabaseName, 'todo_advanced_a__device');
    // A user id never starts with "_", so no user is called "_device".
    expect(
      device.settingsDatabaseName,
      isNot(device.databaseNameFor('device')),
    );
    expect(device.settingsDatabaseName, isNot('todo_advanced_a'));
  });
}
