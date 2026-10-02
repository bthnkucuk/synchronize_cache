import 'dart:convert';
import 'dart:math' as math;

import 'package:drift/drift.dart';
import 'package:offline_first_sync_drift/offline_first_sync_drift.dart';
import 'package:soak/src/device/device_database.dart';

/// A synced kind of the device: its table, how a row travels (snake_case on
/// the wire, as the demo's models), how the soak makes and edits one, and
/// the canonical form two copies of a row are compared in.
abstract base class SoakKind<T extends DataClass> {
  const new();

  /// The kind, as the backend serves it (`/todos`).
  String get kind;

  /// The fields of the canonical form, in order: what a device and the
  /// server must agree on once everything is synced.
  List<String> get fields;

  TableInfo<Table, T> table(DeviceDatabase db);

  T fromWire(Map<String, dynamic> json);

  Map<String, dynamic> toWire(T row);

  String idOf(T row);

  DateTime updatedAtOf(T row);

  /// A new row, the [n]th this device writes.
  T create({
    required String id,
    required String user,
    required String device,
    required int n,
    required DateTime now,
    required math.Random random,
  });

  /// [row] edited for the [n]th time by [device].
  T edit(
    T row, {
    required String device,
    required int n,
    required DateTime now,
  });

  /// How the engine syncs this kind on [db].
  SyncableTable<T> syncTable(DeviceDatabase db) => SyncableTable<T>(
    kind: kind,
    table: table(db),
    fromJson: fromWire,
    toJson: toWire,
    getId: idOf,
    getUpdatedAt: updatedAtOf,
  );

  /// Makes the [n]th row of this device and queues it, as an app's
  /// `insertAndEnqueue` does.
  Future<T> createAndEnqueue(
    SyncWriter<DeviceDatabase> writer,
    DeviceDatabase db, {
    required String id,
    required String user,
    required String device,
    required int n,
    required DateTime now,
    required math.Random random,
  }) async {
    final row = create(
      id: id,
      user: user,
      device: device,
      n: n,
      now: now,
      random: random,
    );
    await writer.forTable<T>(syncTable(db)).insertAndEnqueue(row);
    return row;
  }

  /// Edits a live row picked at random and queues the edit, based on the
  /// version the row has here — as an app's edit form does. False when
  /// there is no live row yet.
  Future<bool> editRandomAndEnqueue(
    SyncWriter<DeviceDatabase> writer,
    DeviceDatabase db, {
    required String device,
    required int n,
    required DateTime now,
    required math.Random random,
  }) async {
    final row = await randomLive(db, random);
    if (row == null) return false;
    await writer
        .forTable<T>(syncTable(db))
        .replaceAndEnqueueDiff(
          before: row,
          after: edit(row, device: device, n: n, now: now),
          baseUpdatedAt: updatedAtOf(row),
        );
    return true;
  }

  /// Deletes a live row picked at random, as the demo does: the row is
  /// marked deleted here and a delete is queued. False when there is none.
  Future<bool> deleteRandomAndEnqueue(
    SyncWriter<DeviceDatabase> writer,
    DeviceDatabase db, {
    required DateTime now,
    required math.Random random,
  }) async {
    final row = await randomLive(db, random);
    if (row == null) return false;
    final t = table(db);
    final id = idOf(row);
    await writer
        .forTable<T>(syncTable(db))
        .writeAndEnqueueDelete(
          localWrite: () => db.customUpdate(
            'UPDATE "${t.actualTableName}" SET deleted_at_local = ? '
            'WHERE id = ?',
            variables: [
              Variable.withString(now.toUtc().toIso8601String()),
              Variable.withString(id),
            ],
            updates: {t},
            updateKind: UpdateKind.update,
          ),
          id: id,
          baseUpdatedAt: updatedAtOf(row),
        );
    return true;
  }

  /// A live row of this kind picked at random — by rowid, without a scan —
  /// or null when there is none.
  Future<T?> randomLive(DeviceDatabase db, math.Random random) async {
    final t = table(db);
    final name = t.actualTableName;
    final max = await db
        .customSelect('SELECT max(rowid) AS m FROM "$name"', readsFrom: {t})
        .getSingle();
    final top = max.data['m'] as int?;
    if (top == null) return null;
    final from = 1 + random.nextInt(top);
    for (final (where, start) in [('rowid >= ?', from), ('rowid >= ?', 1)]) {
      final rows = await db
          .customSelect(
            'SELECT * FROM "$name" WHERE $where AND deleted_at IS NULL AND '
            'deleted_at_local IS NULL ORDER BY rowid LIMIT 1',
            variables: [Variable.withInt(start)],
            readsFrom: {t},
          )
          .get();
      if (rows.isNotEmpty) return t.map(rows.single.data);
    }
    return null;
  }

  /// How many rows of this kind are alive here, and how many are deleted.
  Future<({int live, int deleted})> counts(DeviceDatabase db) async {
    final t = table(db);
    final row = await db
        .customSelect(
          'SELECT count(*) AS n, '
          'sum(deleted_at IS NOT NULL OR deleted_at_local IS NOT NULL) AS d '
          'FROM "${t.actualTableName}"',
          readsFrom: {t},
        )
        .getSingle();
    final n = row.data['n'] as int;
    final d = (row.data['d'] as int?) ?? 0;
    return (live: n - d, deleted: d);
  }

  /// The canonical form of every live row here, by id.
  Future<Map<String, String>> canonicalRows(DeviceDatabase db) async => {
    for (final row in await live(db)) idOf(row): canonical(toWire(row)),
  };

  /// [json] as the server sent it, read the way this device reads it and in
  /// the canonical form: defaults the device fills in are filled in.
  String canonicalOfServer(Map<String, dynamic> json) =>
      canonical(toWire(fromWire(json)));

  /// [wire] — a row as the server sends it, or as [toWire] makes it — in
  /// the form two copies are compared in: [fields] only, times as UTC
  /// ISO-8601, numbers as JSON has them.
  String canonical(Map<String, Object?> wire) =>
      jsonEncode([for (final field in fields) _normal(field, wire[field])]);

  /// The rows of this kind on [db] that are alive here: neither deleted by
  /// the server nor by this device.
  Future<List<T>> live(DeviceDatabase db) {
    final t = table(db);
    final columns = t.columnsByName;
    return (db.select(t)..where(
          (_) =>
              columns['deleted_at']!.isNull() &
              columns['deleted_at_local']!.isNull(),
        ))
        .get();
  }

  static Object? _normal(String field, Object? value) {
    if (value == null) return null;
    if (field.endsWith('_at') || field == 'due_date') {
      final time = value is DateTime ? value : DateTime.parse('$value');
      return time.toUtc().toIso8601String();
    }
    if (value is num) return value.toDouble();
    return value;
  }
}

String? _time(DateTime? value) => value?.toUtc().toIso8601String();
DateTime? _parse(Object? value) =>
    value == null ? null : DateTime.parse('$value').toUtc();

final class TodoKind extends SoakKind<Todo> {
  const new();

  @override
  String get kind => 'todos';

  @override
  List<String> get fields => const [
    'id',
    'user_id',
    'device_id',
    'title',
    'description',
    'completed',
    'priority',
    'due_date',
    'updated_at',
  ];

  @override
  TableInfo<Table, Todo> table(DeviceDatabase db) => db.todos;

  @override
  Todo fromWire(Map<String, dynamic> json) => Todo(
    id: json['id'] as String,
    userId: json['user_id'] as String?,
    deviceId: json['device_id'] as String?,
    title: json['title'] as String,
    description: json['description'] as String?,
    completed: json['completed'] as bool? ?? false,
    priority: (json['priority'] as num?)?.toInt() ?? 3,
    dueDate: _parse(json['due_date']),
    updatedAt: _parse(json['updated_at'])!,
    deletedAt: _parse(json['deleted_at']),
  );

  @override
  Map<String, dynamic> toWire(Todo row) => {
    'id': row.id,
    'user_id': row.userId,
    'device_id': row.deviceId,
    'title': row.title,
    'description': row.description,
    'completed': row.completed,
    'priority': row.priority,
    'due_date': _time(row.dueDate),
    'updated_at': _time(row.updatedAt),
    'deleted_at': _time(row.deletedAt),
  };

  @override
  String idOf(Todo row) => row.id;

  @override
  DateTime updatedAtOf(Todo row) => row.updatedAt;

  @override
  Todo create({
    required String id,
    required String user,
    required String device,
    required int n,
    required DateTime now,
    required math.Random random,
  }) => Todo(
    id: id,
    userId: user,
    deviceId: device,
    title: '$device todo $n ${_words(random)}',
    description: n.isEven ? null : 'written by $device, number $n',
    completed: false,
    priority: 1 + random.nextInt(5),
    updatedAt: now,
  );

  @override
  Todo edit(
    Todo row, {
    required String device,
    required int n,
    required DateTime now,
  }) => row.copyWith(
    deviceId: Value(device),
    title: '${row.title.split(' · ').first} · $device edit $n',
    completed: !row.completed,
    updatedAt: now,
  );
}

final class NoteKind extends SoakKind<Note> {
  const new({this.bodyBytes = 0});

  /// The size of a new note's body; 0 for a short one.
  final int bodyBytes;

  @override
  String get kind => 'notes';

  @override
  List<String> get fields => const [
    'id',
    'user_id',
    'device_id',
    'title',
    'body',
    'pinned',
    'attachment_url',
    'updated_at',
  ];

  @override
  TableInfo<Table, Note> table(DeviceDatabase db) => db.notes;

  @override
  Note fromWire(Map<String, dynamic> json) => Note(
    id: json['id'] as String,
    userId: json['user_id'] as String?,
    deviceId: json['device_id'] as String?,
    title: json['title'] as String,
    body: json['body'] as String?,
    pinned: json['pinned'] as bool? ?? false,
    attachmentUrl: json['attachment_url'] as String?,
    updatedAt: _parse(json['updated_at'])!,
    deletedAt: _parse(json['deleted_at']),
  );

  @override
  Map<String, dynamic> toWire(Note row) => {
    'id': row.id,
    'user_id': row.userId,
    'device_id': row.deviceId,
    'title': row.title,
    'body': row.body,
    'pinned': row.pinned,
    'attachment_url': row.attachmentUrl,
    'updated_at': _time(row.updatedAt),
    'deleted_at': _time(row.deletedAt),
  };

  @override
  String idOf(Note row) => row.id;

  @override
  DateTime updatedAtOf(Note row) => row.updatedAt;

  @override
  Note create({
    required String id,
    required String user,
    required String device,
    required int n,
    required DateTime now,
    required math.Random random,
  }) => Note(
    id: id,
    userId: user,
    deviceId: device,
    title: '$device note $n',
    body: bodyBytes > 0
        ? bigText(bodyBytes, seed: n)
        : 'A note from $device: ${_words(random)} ${_words(random)}',
    pinned: false,
    updatedAt: now,
  );

  @override
  Note edit(
    Note row, {
    required String device,
    required int n,
    required DateTime now,
  }) => row.copyWith(
    deviceId: Value(device),
    pinned: !row.pinned,
    title: '${row.title.split(' · ').first} · $device edit $n',
    updatedAt: now,
  );
}

final class TagKind extends SoakKind<Tag> {
  const new();

  @override
  String get kind => 'tags';

  @override
  List<String> get fields => const [
    'id',
    'user_id',
    'device_id',
    'name',
    'color',
    'updated_at',
  ];

  @override
  TableInfo<Table, Tag> table(DeviceDatabase db) => db.tags;

  @override
  Tag fromWire(Map<String, dynamic> json) => Tag(
    id: json['id'] as String,
    userId: json['user_id'] as String?,
    deviceId: json['device_id'] as String?,
    name: json['name'] as String,
    color: json['color'] as String? ?? 'yellow',
    updatedAt: _parse(json['updated_at'])!,
    deletedAt: _parse(json['deleted_at']),
  );

  @override
  Map<String, dynamic> toWire(Tag row) => {
    'id': row.id,
    'user_id': row.userId,
    'device_id': row.deviceId,
    'name': row.name,
    'color': row.color,
    'updated_at': _time(row.updatedAt),
    'deleted_at': _time(row.deletedAt),
  };

  @override
  String idOf(Tag row) => row.id;

  @override
  DateTime updatedAtOf(Tag row) => row.updatedAt;

  @override
  Tag create({
    required String id,
    required String user,
    required String device,
    required int n,
    required DateTime now,
    required math.Random random,
  }) => Tag(
    id: id,
    userId: user,
    deviceId: device,
    name: '$device tag $n',
    color: _colors[random.nextInt(_colors.length)],
    updatedAt: now,
  );

  @override
  Tag edit(
    Tag row, {
    required String device,
    required int n,
    required DateTime now,
  }) => row.copyWith(
    deviceId: Value(device),
    color: _colors[n % _colors.length],
    updatedAt: now,
  );
}

final class LabelKind extends SoakKind<Label> {
  const new();

  @override
  String get kind => 'labels';

  @override
  List<String> get fields => const [
    'id',
    'user_id',
    'device_id',
    'name',
    'colour',
    'note',
    'updated_at',
  ];

  @override
  TableInfo<Table, Label> table(DeviceDatabase db) => db.labels;

  @override
  Label fromWire(Map<String, dynamic> json) => Label(
    id: json['id'] as String,
    userId: json['user_id'] as String?,
    deviceId: json['device_id'] as String?,
    name: json['name'] as String,
    colour: json['colour'] as String? ?? 'yellow',
    note: json['note'] as String? ?? '',
    updatedAt: _parse(json['updated_at'])!,
    deletedAt: _parse(json['deleted_at']),
  );

  @override
  Map<String, dynamic> toWire(Label row) => {
    'id': row.id,
    'user_id': row.userId,
    'device_id': row.deviceId,
    'name': row.name,
    'colour': row.colour,
    'note': row.note,
    'updated_at': _time(row.updatedAt),
    'deleted_at': _time(row.deletedAt),
  };

  @override
  String idOf(Label row) => row.id;

  @override
  DateTime updatedAtOf(Label row) => row.updatedAt;

  @override
  Label create({
    required String id,
    required String user,
    required String device,
    required int n,
    required DateTime now,
    required math.Random random,
  }) => Label(
    id: id,
    userId: user,
    deviceId: device,
    name: '$device label $n',
    colour: _colors[random.nextInt(_colors.length)],
    note: _words(random),
    updatedAt: now,
  );

  @override
  Label edit(
    Label row, {
    required String device,
    required int n,
    required DateTime now,
  }) => row.copyWith(
    deviceId: Value(device),
    note: '$device edit $n',
    updatedAt: now,
  );
}

final class ReadingKind extends SoakKind<Reading> {
  const new();

  @override
  String get kind => 'readings';

  @override
  List<String> get fields => const [
    'id',
    'user_id',
    'device_id',
    'sensor',
    'value',
    'taken_at',
    'updated_at',
  ];

  @override
  TableInfo<Table, Reading> table(DeviceDatabase db) => db.readings;

  @override
  Reading fromWire(Map<String, dynamic> json) => Reading(
    id: json['id'] as String,
    userId: json['user_id'] as String?,
    deviceId: json['device_id'] as String?,
    sensor: json['sensor'] as String,
    value: (json['value'] as num).toDouble(),
    takenAt: _parse(json['taken_at'])!,
    updatedAt: _parse(json['updated_at'])!,
    deletedAt: _parse(json['deleted_at']),
  );

  @override
  Map<String, dynamic> toWire(Reading row) => {
    'id': row.id,
    'user_id': row.userId,
    'device_id': row.deviceId,
    'sensor': row.sensor,
    'value': row.value,
    'taken_at': _time(row.takenAt),
    'updated_at': _time(row.updatedAt),
    'deleted_at': _time(row.deletedAt),
  };

  @override
  String idOf(Reading row) => row.id;

  @override
  DateTime updatedAtOf(Reading row) => row.updatedAt;

  @override
  Reading create({
    required String id,
    required String user,
    required String device,
    required int n,
    required DateTime now,
    required math.Random random,
  }) => Reading(
    id: id,
    userId: user,
    deviceId: device,
    sensor: 'sensor-${n % 8}',
    // Whole hundredths: a double that survives JSON both ways unchanged.
    value: (random.nextInt(20000) - 10000) / 100,
    takenAt: now,
    updatedAt: now,
  );

  @override
  Reading edit(
    Reading row, {
    required String device,
    required int n,
    required DateTime now,
  }) => row.copyWith(
    deviceId: Value(device),
    value: ((row.value * 100).round() % 9000 + n % 100) / 100,
    updatedAt: now,
  );
}

/// Every kind a device knows, by name.
const allKinds = <String, SoakKind<DataClass>>{
  'todos': TodoKind(),
  'notes': NoteKind(),
  'tags': TagKind(),
  'labels': LabelKind(),
  'readings': ReadingKind(),
};

const _colors = ['yellow', 'sky', 'mint', 'rose', 'sand', 'slate'];

const _vocabulary = [
  'apple',
  'river',
  'stone',
  'cloud',
  'maple',
  'ember',
  'harbor',
  'violet',
  'cedar',
  'quartz',
  'meadow',
  'lantern',
  'falcon',
  'saffron',
  'glacier',
  'orchard',
  'pepper',
  'thunder',
  'willow',
  'zephyr',
];

String _words(math.Random random) => [
  for (var i = 0; i < 3; i++) _vocabulary[random.nextInt(_vocabulary.length)],
].join(' ');

/// A text of [length] UTF-16 code units: mostly ASCII, with a two-byte and a
/// four-byte character in every line, as P37's note — so that the length in
/// UTF-8 is not the length in characters.
String bigText(int length, {int seed = 0}) {
  final line =
      'Soak note $seed, a long body: ğüşıöç 🙂 lorem ipsum dolor sit.\n';
  final buffer = StringBuffer();
  while (buffer.length < length) {
    buffer.write(line);
  }
  final text = buffer.toString();
  // Never cut a surrogate pair in half: the writer refuses half an emoji.
  var end = length;
  final unit = text.codeUnitAt(end - 1);
  if (unit >= 0xD800 && unit <= 0xDBFF) end--;
  return text.substring(0, end);
}
