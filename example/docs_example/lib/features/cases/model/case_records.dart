import 'package:drift/drift.dart' show Value;
import 'package:flutter/foundation.dart' show immutable, mapEquals;
import 'package:json_annotation/json_annotation.dart';

part 'case_records.g.dart';

// The records of the conflict-strategy cases: one small kind per strategy
// the demo's todos (`manual`) and notes (`autoPreserve`) do not use. Each is
// the smallest record for which its strategy is the natural choice — see
// `caseConflictConfigs` for the strategies and `docs/cases.md` for the
// cases. Like `Todo`, each is the row class of its table and what travels,
// snake_case on the wire; `deleted_at_local` is this device's own and never
// sent.

/// Case "serverWins": a label the team curates on the server. A rename made
/// here is a suggestion — on a conflict the server's version is kept, every
/// field of it (`tags`).
@immutable
@JsonSerializable(fieldRename: FieldRename.snake)
final class Tag {
  const new({
    required this.id,
    this.userId,
    this.deviceId,
    required this.name,
    this.color = 'yellow',
    required this.updatedAt,
    this.deletedAt,
    this.deletedAtLocal,
  });

  factory fromJson(Map<String, dynamic> json) => _$TagFromJson(json);

  /// The longest name the table stores.
  static const maxNameLength = 60;

  /// The colors a tag may have — sticker colors of the design.
  static const colors = ['yellow', 'lime', 'sky', 'orange', 'pink', 'putty'];

  final String id;
  final String? userId;

  /// The device that wrote this version — see `Todo.deviceId`.
  final String? deviceId;
  final String name;

  /// One of [colors].
  final String color;
  final DateTime updatedAt;
  final DateTime? deletedAt;
  @JsonKey(includeToJson: false)
  final DateTime? deletedAtLocal;

  Map<String, dynamic> toJson() => _$TagToJson(this);

  Tag copyWith({
    Value<String?> deviceId = const Value.absent(),
    String? name,
    String? color,
    DateTime? updatedAt,
    Value<DateTime?> deletedAtLocal = const Value.absent(),
  }) => Tag(
    id: id,
    userId: userId,
    deviceId: deviceId.present ? deviceId.value : this.deviceId,
    name: name ?? this.name,
    color: color ?? this.color,
    updatedAt: updatedAt ?? this.updatedAt,
    deletedAt: deletedAt,
    deletedAtLocal: deletedAtLocal.present
        ? deletedAtLocal.value
        : this.deletedAtLocal,
  );

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is Tag &&
          other.id == id &&
          other.userId == userId &&
          other.deviceId == deviceId &&
          other.name == name &&
          other.color == color &&
          other.updatedAt == updatedAt &&
          other.deletedAt == deletedAt &&
          other.deletedAtLocal == deletedAtLocal;

  @override
  int get hashCode => Object.hash(
    id,
    userId,
    deviceId,
    name,
    color,
    updatedAt,
    deletedAt,
    deletedAtLocal,
  );

  @override
  String toString() => 'Tag($id, $name)';
}

/// Case "clientWins": this device's settings, one row per device
/// ([idFor]). The device is their authority: on a conflict its version is
/// forced onto the server — every field, a change made elsewhere to another
/// field included (`preferences`).
@immutable
@JsonSerializable(fieldRename: FieldRename.snake)
final class Preference {
  const new({
    required this.id,
    this.userId,
    this.deviceId,
    this.theme = 'system',
    this.compact = false,
    this.notifications = true,
    required this.updatedAt,
    this.deletedAt,
    this.deletedAtLocal,
  });

  factory fromJson(Map<String, dynamic> json) => _$PreferenceFromJson(json);

  /// The row of [user]'s settings on [device]: `prefs-alice-a` for alice
  /// on device A. The server keys every record by its id alone, so an id is
  /// made unique per user.
  static String idFor(String user, String device) =>
      'prefs-$user-${device.toLowerCase()}';

  /// The themes a device may pick.
  static const themes = ['system', 'light', 'dark'];

  final String id;
  final String? userId;

  /// The device that wrote this version — see `Todo.deviceId`.
  final String? deviceId;

  /// One of [themes].
  final String theme;

  /// Whether lists are dense on this device.
  final bool compact;

  /// Whether this device shows notifications.
  final bool notifications;
  final DateTime updatedAt;
  final DateTime? deletedAt;
  @JsonKey(includeToJson: false)
  final DateTime? deletedAtLocal;

  Map<String, dynamic> toJson() => _$PreferenceToJson(this);

  Preference copyWith({
    Value<String?> deviceId = const Value.absent(),
    String? theme,
    bool? compact,
    bool? notifications,
    DateTime? updatedAt,
  }) => Preference(
    id: id,
    userId: userId,
    deviceId: deviceId.present ? deviceId.value : this.deviceId,
    theme: theme ?? this.theme,
    compact: compact ?? this.compact,
    notifications: notifications ?? this.notifications,
    updatedAt: updatedAt ?? this.updatedAt,
    deletedAt: deletedAt,
    deletedAtLocal: deletedAtLocal,
  );

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is Preference &&
          other.id == id &&
          other.userId == userId &&
          other.deviceId == deviceId &&
          other.theme == theme &&
          other.compact == compact &&
          other.notifications == notifications &&
          other.updatedAt == updatedAt &&
          other.deletedAt == deletedAt &&
          other.deletedAtLocal == deletedAtLocal;

  @override
  int get hashCode => Object.hash(
    id,
    userId,
    deviceId,
    theme,
    compact,
    notifications,
    updatedAt,
    deletedAt,
    deletedAtLocal,
  );

  @override
  String toString() => 'Preference($id, $theme)';
}

/// Case "lastWriteWins": where the reader is in a book. The later write
/// wins, whole — and "later" is decided by the clocks: the edit's time on
/// the device that made it against the server's time of its version
/// (`progress`).
@immutable
@JsonSerializable(fieldRename: FieldRename.snake)
final class ReadingProgress {
  const new({
    required this.id,
    this.userId,
    this.deviceId,
    required this.title,
    this.page = 0,
    this.pages = 1,
    required this.updatedAt,
    this.deletedAt,
    this.deletedAtLocal,
  });

  factory fromJson(Map<String, dynamic> json) =>
      _$ReadingProgressFromJson(json);

  final String id;
  final String? userId;

  /// The device that wrote this version — see `Todo.deviceId`.
  final String? deviceId;

  /// The book.
  final String title;

  /// The page the reader is on, 0 to [pages].
  final int page;
  final int pages;
  final DateTime updatedAt;
  final DateTime? deletedAt;
  @JsonKey(includeToJson: false)
  final DateTime? deletedAtLocal;

  Map<String, dynamic> toJson() => _$ReadingProgressToJson(this);

  ReadingProgress copyWith({
    Value<String?> deviceId = const Value.absent(),
    int? page,
    DateTime? updatedAt,
  }) => ReadingProgress(
    id: id,
    userId: userId,
    deviceId: deviceId.present ? deviceId.value : this.deviceId,
    title: title,
    page: page ?? this.page,
    pages: pages,
    updatedAt: updatedAt ?? this.updatedAt,
    deletedAt: deletedAt,
    deletedAtLocal: deletedAtLocal,
  );

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is ReadingProgress &&
          other.id == id &&
          other.userId == userId &&
          other.deviceId == deviceId &&
          other.title == title &&
          other.page == page &&
          other.pages == pages &&
          other.updatedAt == updatedAt &&
          other.deletedAt == deletedAt &&
          other.deletedAtLocal == deletedAtLocal;

  @override
  int get hashCode => Object.hash(
    id,
    userId,
    deviceId,
    title,
    page,
    pages,
    updatedAt,
    deletedAt,
    deletedAtLocal,
  );

  @override
  String toString() => 'ReadingProgress($id, $page/$pages)';
}

/// Case "merge": a tally two devices add to. Each device counts in a slot
/// of its own ([counts], device → count), and the table's merge function
/// keeps every slot's highest count — so an increment made on one device is
/// never lost to one made on another (`counters`).
@immutable
@JsonSerializable(fieldRename: FieldRename.snake)
final class Counter {
  const new({
    required this.id,
    this.userId,
    this.deviceId,
    required this.name,
    this.counts = const {},
    required this.updatedAt,
    this.deletedAt,
    this.deletedAtLocal,
  });

  factory fromJson(Map<String, dynamic> json) => _$CounterFromJson(json);

  final String id;
  final String? userId;

  /// The device that wrote this version — see `Todo.deviceId`.
  final String? deviceId;

  /// What is counted.
  final String name;

  /// Each device's own count.
  final Map<String, int> counts;
  final DateTime updatedAt;
  final DateTime? deletedAt;
  @JsonKey(includeToJson: false)
  final DateTime? deletedAtLocal;

  /// Everybody's count together.
  int get total => counts.values.fold(0, (sum, count) => sum + count);

  Map<String, dynamic> toJson() => _$CounterToJson(this);

  Counter copyWith({
    Value<String?> deviceId = const Value.absent(),
    Map<String, int>? counts,
    DateTime? updatedAt,
  }) => Counter(
    id: id,
    userId: userId,
    deviceId: deviceId.present ? deviceId.value : this.deviceId,
    name: name,
    counts: counts ?? this.counts,
    updatedAt: updatedAt ?? this.updatedAt,
    deletedAt: deletedAt,
    deletedAtLocal: deletedAtLocal,
  );

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is Counter &&
          other.id == id &&
          other.userId == userId &&
          other.deviceId == deviceId &&
          other.name == name &&
          mapEquals(other.counts, counts) &&
          other.updatedAt == updatedAt &&
          other.deletedAt == deletedAt &&
          other.deletedAtLocal == deletedAtLocal;

  @override
  int get hashCode => Object.hash(
    id,
    userId,
    deviceId,
    name,
    Object.hashAllUnordered([
      for (final MapEntry(:key, :value) in counts.entries) '$key=$value',
    ]),
    updatedAt,
    deletedAt,
    deletedAtLocal,
  );

  @override
  String toString() => 'Counter($id, $counts)';
}
