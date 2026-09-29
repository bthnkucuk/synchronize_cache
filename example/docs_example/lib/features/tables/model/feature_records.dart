import 'package:drift/drift.dart' show Value;
import 'package:flutter/foundation.dart' show immutable;
import 'package:json_annotation/json_annotation.dart';

part 'feature_records.g.dart';

// The records of the tables that exist for a feature of the sync packages
// rather than for a conflict strategy — the Tables page's Writing,
// Relations and Transport groups. As few tables as the features need:
// `labels` carries partial updates and giving up on old edits, `checklists`
// with their `checklist_items` carry the relations (foreign-key children,
// a composite key, tombstones), `readings` carries the transport (batch
// push, push concurrency, `Retry-After`). Like `Todo`, each is the row
// class of its table and what travels, snake_case on the wire;
// `deleted_at_local` is this device's own and never sent.

/// A label: a name, a colour and a note — three fields that change on their
/// own, which is what the feature is about (`labels`). An edit sends the
/// fields it changed (`changedFields`); a conflict with a change of another
/// field elsewhere merges field by field (`autoPreserve`).
@immutable
@JsonSerializable(fieldRename: FieldRename.snake)
final class Label {
  const new({
    required this.id,
    this.userId,
    this.deviceId,
    required this.name,
    this.colour = 'yellow',
    this.note = '',
    required this.updatedAt,
    this.deletedAt,
    this.deletedAtLocal,
  });

  factory fromJson(Map<String, dynamic> json) => _$LabelFromJson(json);

  /// The longest name the table stores.
  static const maxNameLength = 60;

  /// The colours a label may have — sticker colours of the design.
  static const colours = ['yellow', 'lime', 'sky', 'orange', 'pink', 'putty'];

  final String id;
  final String? userId;

  /// The device that wrote this version — see `Todo.deviceId`.
  final String? deviceId;
  final String name;

  /// One of [colours].
  final String colour;
  final String note;
  final DateTime updatedAt;
  final DateTime? deletedAt;
  @JsonKey(includeToJson: false)
  final DateTime? deletedAtLocal;

  Map<String, dynamic> toJson() => _$LabelToJson(this);

  Label copyWith({
    Value<String?> deviceId = const Value.absent(),
    String? name,
    String? colour,
    String? note,
    DateTime? updatedAt,
  }) => Label(
    id: id,
    userId: userId,
    deviceId: deviceId.present ? deviceId.value : this.deviceId,
    name: name ?? this.name,
    colour: colour ?? this.colour,
    note: note ?? this.note,
    updatedAt: updatedAt ?? this.updatedAt,
    deletedAt: deletedAt,
    deletedAtLocal: deletedAtLocal,
  );

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is Label &&
          other.id == id &&
          other.userId == userId &&
          other.deviceId == deviceId &&
          other.name == name &&
          other.colour == colour &&
          other.note == note &&
          other.updatedAt == updatedAt &&
          other.deletedAt == deletedAt &&
          other.deletedAtLocal == deletedAtLocal;

  @override
  int get hashCode => Object.hash(
    id,
    userId,
    deviceId,
    name,
    colour,
    note,
    updatedAt,
    deletedAt,
    deletedAtLocal,
  );

  @override
  String toString() => 'Label($id, $name, $colour)';
}

/// A checklist: the parent of its [ChecklistItem]s, which reference it with
/// a foreign key (`checklists`).
@immutable
@JsonSerializable(fieldRename: FieldRename.snake)
final class Checklist {
  const new({
    required this.id,
    this.userId,
    this.deviceId,
    required this.title,
    required this.updatedAt,
    this.deletedAt,
    this.deletedAtLocal,
  });

  factory fromJson(Map<String, dynamic> json) => _$ChecklistFromJson(json);

  final String id;
  final String? userId;

  /// The device that wrote this version — see `Todo.deviceId`.
  final String? deviceId;
  final String title;
  final DateTime updatedAt;
  final DateTime? deletedAt;
  @JsonKey(includeToJson: false)
  final DateTime? deletedAtLocal;

  /// Whether it is deleted, here or on the server.
  bool get isDeleted => deletedAt != null || deletedAtLocal != null;

  Map<String, dynamic> toJson() => _$ChecklistToJson(this);

  Checklist copyWith({
    Value<String?> deviceId = const Value.absent(),
    String? title,
    DateTime? updatedAt,
    Value<DateTime?> deletedAtLocal = const Value.absent(),
  }) => Checklist(
    id: id,
    userId: userId,
    deviceId: deviceId.present ? deviceId.value : this.deviceId,
    title: title ?? this.title,
    updatedAt: updatedAt ?? this.updatedAt,
    deletedAt: deletedAt,
    deletedAtLocal: deletedAtLocal.present
        ? deletedAtLocal.value
        : this.deletedAtLocal,
  );

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is Checklist &&
          other.id == id &&
          other.userId == userId &&
          other.deviceId == deviceId &&
          other.title == title &&
          other.updatedAt == updatedAt &&
          other.deletedAt == deletedAt &&
          other.deletedAtLocal == deletedAtLocal;

  @override
  int get hashCode => Object.hash(
    id,
    userId,
    deviceId,
    title,
    updatedAt,
    deletedAt,
    deletedAtLocal,
  );

  @override
  String toString() => 'Checklist($id, $title)';
}

/// One line of a checklist (`checklist_items`). Its table is keyed on
/// `(checklist_id, position)` — its place in its list, which never changes
/// — and references its checklist with a foreign key; the id the server
/// keys it on is in its own `id` column ([idFor]), which is the column the
/// sync engine keys its operations on (`SyncableTable.entityIdColumn`).
@immutable
@JsonSerializable(fieldRename: FieldRename.snake)
final class ChecklistItem {
  const new({
    required this.checklistId,
    required this.position,
    required this.id,
    this.userId,
    this.deviceId,
    required this.title,
    this.done = false,
    required this.updatedAt,
    this.deletedAt,
    this.deletedAtLocal,
  });

  factory fromJson(Map<String, dynamic> json) => _$ChecklistItemFromJson(json);

  /// The id of the item at [position] of the checklist [checklistId]: the
  /// two parts of its key, in one text.
  static String idFor(String checklistId, int position) =>
      '$checklistId:$position';

  final String checklistId;

  /// Where it is in its checklist, from 1.
  final int position;
  final String id;
  final String? userId;

  /// The device that wrote this version — see `Todo.deviceId`.
  final String? deviceId;

  /// What is to be done.
  final String title;
  final bool done;
  final DateTime updatedAt;
  final DateTime? deletedAt;
  @JsonKey(includeToJson: false)
  final DateTime? deletedAtLocal;

  /// Whether it is deleted, here or on the server.
  bool get isDeleted => deletedAt != null || deletedAtLocal != null;

  Map<String, dynamic> toJson() => _$ChecklistItemToJson(this);

  ChecklistItem copyWith({
    Value<String?> deviceId = const Value.absent(),
    String? title,
    bool? done,
    DateTime? updatedAt,
  }) => ChecklistItem(
    checklistId: checklistId,
    position: position,
    id: id,
    userId: userId,
    deviceId: deviceId.present ? deviceId.value : this.deviceId,
    title: title ?? this.title,
    done: done ?? this.done,
    updatedAt: updatedAt ?? this.updatedAt,
    deletedAt: deletedAt,
    deletedAtLocal: deletedAtLocal,
  );

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is ChecklistItem &&
          other.checklistId == checklistId &&
          other.position == position &&
          other.id == id &&
          other.userId == userId &&
          other.deviceId == deviceId &&
          other.title == title &&
          other.done == done &&
          other.updatedAt == updatedAt &&
          other.deletedAt == deletedAt &&
          other.deletedAtLocal == deletedAtLocal;

  @override
  int get hashCode => Object.hash(
    checklistId,
    position,
    id,
    userId,
    deviceId,
    title,
    done,
    updatedAt,
    deletedAt,
    deletedAtLocal,
  );

  @override
  String toString() => 'ChecklistItem($id, $title${done ? ', done' : ''})';
}

/// A measurement, written once and never edited (`readings`): the kind
/// whose many small rows show how they travel — in one batch request, a few
/// batches at a time, and what the server's `Retry-After` does.
@immutable
@JsonSerializable(fieldRename: FieldRename.snake)
final class Reading {
  const new({
    required this.id,
    this.userId,
    this.deviceId,
    required this.sensor,
    required this.value,
    required this.takenAt,
    required this.updatedAt,
    this.deletedAt,
    this.deletedAtLocal,
  });

  factory fromJson(Map<String, dynamic> json) => _$ReadingFromJson(json);

  /// The values the server takes: a reading outside them is refused
  /// (`400`), alone — the batch's other readings are stored.
  static const lowest = -100.0;
  static const highest = 100.0;

  /// A value the server refuses.
  static const outOfRange = 999.0;

  final String id;
  final String? userId;

  /// The device that wrote this version — see `Todo.deviceId`.
  final String? deviceId;

  /// What measured it: `thermometer`, `hygrometer`.
  final String sensor;
  final double value;

  /// When it was measured, by this device's clock.
  final DateTime takenAt;
  final DateTime updatedAt;
  final DateTime? deletedAt;
  @JsonKey(includeToJson: false)
  final DateTime? deletedAtLocal;

  Map<String, dynamic> toJson() => _$ReadingToJson(this);

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is Reading &&
          other.id == id &&
          other.userId == userId &&
          other.deviceId == deviceId &&
          other.sensor == sensor &&
          other.value == value &&
          other.takenAt == takenAt &&
          other.updatedAt == updatedAt &&
          other.deletedAt == deletedAt &&
          other.deletedAtLocal == deletedAtLocal;

  @override
  int get hashCode => Object.hash(
    id,
    userId,
    deviceId,
    sensor,
    value,
    takenAt,
    updatedAt,
    deletedAt,
    deletedAtLocal,
  );

  @override
  String toString() => 'Reading($id, $sensor $value)';
}
