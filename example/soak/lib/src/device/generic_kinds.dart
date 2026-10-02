import 'dart:math' as math;

import 'package:drift/drift.dart';
import 'package:soak/src/device/device_database.dart';
import 'package:soak/src/device/kinds.dart';

/// The table of a kind beyond the demo's five — `k01` … `k50`, all alike —
/// for a run of many kinds. The demo's schema has five synced kinds and the
/// demo backend serves ten; fifty kinds are fifty tables of this one shape,
/// made when the device starts (`CREATE TABLE IF NOT EXISTS`).
///
/// Written by hand the way drift_dev writes a table class (compare
/// `$TagsTable` in `device_database.drift.dart`), with the table's name as a
/// parameter: fifty generated classes would be fifty copies of this.
final class GenericTable extends Table
    with TableInfo<GenericTable, GenericRow> {
  new(this.attachedDatabase, this._name, [this._alias]);

  @override
  final GeneratedDatabase attachedDatabase;
  final String _name;
  final String? _alias;

  late final GeneratedColumn<DateTime> updatedAt = GeneratedColumn<DateTime>(
    'updated_at',
    aliasedName,
    false,
    type: DriftSqlType.dateTime,
    requiredDuringInsert: true,
  );
  late final GeneratedColumn<DateTime> deletedAt = GeneratedColumn<DateTime>(
    'deleted_at',
    aliasedName,
    true,
    type: DriftSqlType.dateTime,
    requiredDuringInsert: false,
  );
  late final GeneratedColumn<DateTime> deletedAtLocal =
      GeneratedColumn<DateTime>(
        'deleted_at_local',
        aliasedName,
        true,
        type: DriftSqlType.dateTime,
        requiredDuringInsert: false,
      );
  late final GeneratedColumn<String> id = GeneratedColumn<String>(
    'id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  late final GeneratedColumn<String> userId = GeneratedColumn<String>(
    'user_id',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  late final GeneratedColumn<String> deviceId = GeneratedColumn<String>(
    'device_id',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  late final GeneratedColumn<String> name = GeneratedColumn<String>(
    'name',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  late final GeneratedColumn<String> note = GeneratedColumn<String>(
    'note',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
    defaultValue: const Constant(''),
  );

  @override
  List<GeneratedColumn> get $columns => [
    updatedAt,
    deletedAt,
    deletedAtLocal,
    id,
    userId,
    deviceId,
    name,
    note,
  ];

  @override
  String get aliasedName => _alias ?? actualTableName;

  @override
  String get actualTableName => _name;

  @override
  VerificationContext validateIntegrity(
    Insertable<GenericRow> instance, {
    bool isInserting = false,
  }) => VerificationContext();

  @override
  Set<GeneratedColumn> get $primaryKey => {id};

  @override
  GenericRow map(Map<String, dynamic> data, {String? tablePrefix}) {
    final prefix = tablePrefix != null ? '$tablePrefix.' : '';
    final types = attachedDatabase.typeMapping;
    return GenericRow(
      updatedAt: types.read(
        DriftSqlType.dateTime,
        data['${prefix}updated_at'],
      )!,
      deletedAt: types.read(DriftSqlType.dateTime, data['${prefix}deleted_at']),
      deletedAtLocal: types.read(
        DriftSqlType.dateTime,
        data['${prefix}deleted_at_local'],
      ),
      id: types.read(DriftSqlType.string, data['${prefix}id'])!,
      userId: types.read(DriftSqlType.string, data['${prefix}user_id']),
      deviceId: types.read(DriftSqlType.string, data['${prefix}device_id']),
      name: types.read(DriftSqlType.string, data['${prefix}name'])!,
      note: types.read(DriftSqlType.string, data['${prefix}note'])!,
    );
  }

  @override
  GenericTable createAlias(String alias) =>
      GenericTable(attachedDatabase, _name, alias);

  /// The table, as SQLite is to make it.
  String get createStatement =>
      'CREATE TABLE IF NOT EXISTS "$_name" ('
      'updated_at TEXT NOT NULL, deleted_at TEXT, deleted_at_local TEXT, '
      'id TEXT NOT NULL PRIMARY KEY, user_id TEXT, device_id TEXT, '
      "name TEXT NOT NULL, note TEXT NOT NULL DEFAULT '')";
}

/// A row of a [GenericTable].
final class GenericRow extends DataClass implements Insertable<GenericRow> {
  const new({
    required this.updatedAt,
    this.deletedAt,
    this.deletedAtLocal,
    required this.id,
    this.userId,
    this.deviceId,
    required this.name,
    this.note = '',
  });

  final DateTime updatedAt;
  final DateTime? deletedAt;
  final DateTime? deletedAtLocal;
  final String id;
  final String? userId;
  final String? deviceId;
  final String name;
  final String note;

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) => {
    'updated_at': Variable<DateTime>(updatedAt),
    if (!nullToAbsent || deletedAt != null)
      'deleted_at': Variable<DateTime>(deletedAt),
    if (!nullToAbsent || deletedAtLocal != null)
      'deleted_at_local': Variable<DateTime>(deletedAtLocal),
    'id': Variable<String>(id),
    if (!nullToAbsent || userId != null) 'user_id': Variable<String>(userId),
    if (!nullToAbsent || deviceId != null)
      'device_id': Variable<String>(deviceId),
    'name': Variable<String>(name),
    'note': Variable<String>(note),
  };

  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) => {
    'id': id,
    'user_id': userId,
    'device_id': deviceId,
    'name': name,
    'note': note,
    'updated_at': updatedAt.toUtc().toIso8601String(),
    'deleted_at': deletedAt?.toUtc().toIso8601String(),
  };

  GenericRow copyWith({String? deviceId, String? note, DateTime? updatedAt}) =>
      GenericRow(
        updatedAt: updatedAt ?? this.updatedAt,
        deletedAt: deletedAt,
        deletedAtLocal: deletedAtLocal,
        id: id,
        userId: userId,
        deviceId: deviceId ?? this.deviceId,
        name: name,
        note: note ?? this.note,
      );

  @override
  int get hashCode => Object.hash(id, updatedAt, name, note, deviceId);

  @override
  bool operator ==(Object other) =>
      other is GenericRow &&
      other.id == id &&
      other.updatedAt == updatedAt &&
      other.deletedAt == deletedAt &&
      other.deletedAtLocal == deletedAtLocal &&
      other.userId == userId &&
      other.deviceId == deviceId &&
      other.name == name &&
      other.note == note;
}

/// A kind of the many-kinds run: `k01` … — a [GenericTable] of its own.
final class GenericKind extends SoakKind<GenericRow> {
  new(this.kind);

  /// Whether [name] is one of these kinds' names.
  static bool names(String name) => RegExp(r'^k\d+$').hasMatch(name);

  /// The first [count] of them: `k01` … `k<count>`.
  static List<String> first(int count) => [
    for (var i = 1; i <= count; i++) 'k${i.toString().padLeft(2, '0')}',
  ];

  @override
  final String kind;

  GenericTable? _table;

  @override
  List<String> get fields => const [
    'id',
    'user_id',
    'device_id',
    'name',
    'note',
    'updated_at',
  ];

  @override
  GenericTable table(DeviceDatabase db) => _table ??= GenericTable(db, kind);

  /// Makes the table on [db] when it is not there yet.
  Future<void> createTable(DeviceDatabase db) =>
      db.customStatement(table(db).createStatement);

  @override
  GenericRow fromWire(Map<String, dynamic> json) => GenericRow(
    id: json['id'] as String,
    userId: json['user_id'] as String?,
    deviceId: json['device_id'] as String?,
    name: json['name'] as String,
    note: json['note'] as String? ?? '',
    updatedAt: DateTime.parse(json['updated_at'] as String).toUtc(),
    deletedAt: json['deleted_at'] == null
        ? null
        : DateTime.parse(json['deleted_at'] as String).toUtc(),
  );

  @override
  Map<String, dynamic> toWire(GenericRow row) => row.toJson();

  @override
  String idOf(GenericRow row) => row.id;

  @override
  DateTime updatedAtOf(GenericRow row) => row.updatedAt;

  @override
  GenericRow create({
    required String id,
    required String user,
    required String device,
    required int n,
    required DateTime now,
    required math.Random random,
  }) => GenericRow(
    id: id,
    userId: user,
    deviceId: device,
    name: '$device $kind $n',
    note: 'row $n of $kind',
    updatedAt: now,
  );

  @override
  GenericRow edit(
    GenericRow row, {
    required String device,
    required int n,
    required DateTime now,
  }) => row.copyWith(deviceId: device, note: '$device edit $n', updatedAt: now);
}

/// The kind named [name]: one of the demo's ([allKinds]) or a generic one.
SoakKind<DataClass> soakKind(String name) =>
    allKinds[name] ??
    (GenericKind.names(name)
        ? GenericKind(name)
        : throw ArgumentError.value(name, 'kind'));
