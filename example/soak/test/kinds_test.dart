import 'dart:convert';
import 'dart:math' as math;

import 'package:soak/src/device/generic_kinds.dart';
import 'package:soak/src/device/kinds.dart';
import 'package:test/test.dart';

void main() {
  final now = DateTime.utc(2026, 10, 2, 12, 0, 0, 123);
  final random = math.Random(3);

  test('every kind: a row on the wire and back is the same canonical row', () {
    for (final kind in [...allKinds.values, GenericKind('k07')]) {
      final row = kind.create(
        id: 'x-1',
        user: 'soak',
        device: 'D1',
        n: 7,
        now: now,
        random: random,
      );
      final wire = kind.toWire(row);
      final again = kind.fromWire(
        jsonDecode(jsonEncode(wire)) as Map<String, dynamic>,
      );
      expect(
        kind.canonical(kind.toWire(again)),
        kind.canonical(wire),
        reason: kind.kind,
      );
      final edited = kind.edit(row, device: 'D2', n: 1, now: now);
      expect(
        kind.canonical(kind.toWire(edited)),
        isNot(kind.canonical(wire)),
        reason: '${kind.kind}: an edit changes the row',
      );
    }
  });

  test('the server\'s row is read the way the device reads it', () {
    // A tag the backend seeded has no colour: the device stores its
    // default, and the comparison must not call that a difference.
    const tags = TagKind();
    final server = {
      'id': 'seed-1',
      'user_id': 'soak',
      'device_id': 'SERVER',
      'name': 'seed 1',
      'updated_at': '2026-10-02T12:00:00.123Z',
      'deleted_at': null,
    };
    final device = tags.fromWire(server);
    expect(device.color, 'yellow');
    expect(tags.canonicalOfServer(server), tags.canonical(tags.toWire(device)));
  });

  test('times compare as instants, numbers as numbers', () {
    const readings = ReadingKind();
    final a = readings.canonical({
      'id': 'r',
      'value': 3,
      'taken_at': '2026-10-02T12:00:00.000Z',
      'updated_at': '2026-10-02T14:00:00.000+02:00',
    });
    final b = readings.canonical({
      'id': 'r',
      'value': 3.0,
      'taken_at': DateTime.utc(2026, 10, 2, 12),
      'updated_at': '2026-10-02T12:00:00Z',
    });
    expect(a, b);
  });

  test('a big text is as long as asked, and never ends in half an emoji', () {
    for (final length in [1, 1000, 5 * 1024 * 1024, 59, 60, 61, 62]) {
      final text = bigText(length);
      expect(text.length, inInclusiveRange(length - 1, length));
      final last = text.codeUnitAt(text.length - 1);
      expect(last >= 0xD800 && last <= 0xDBFF, isFalse);
    }
  });

  test('soakKind names the demo\'s kinds and the generic ones', () {
    expect(soakKind('todos'), isA<TodoKind>());
    expect(soakKind('k12').kind, 'k12');
    expect(GenericKind.first(3), ['k01', 'k02', 'k03']);
    expect(() => soakKind('cats'), throwsArgumentError);
  });
}
