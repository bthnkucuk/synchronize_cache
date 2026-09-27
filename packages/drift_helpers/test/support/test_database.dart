import 'package:drift/drift.dart';
import 'package:drift_helpers/drift_helpers.dart';

import 'test_database.drift.dart';

/// Every converter on a NOT NULL column and on a nullable one, declared the
/// ways the apps that depend on this package declare them.
class Documents extends Table {
  TextColumn get id => text()();

  // NOT NULL. For the two JSON converters this became possible in 0.3.0: a
  // converter with a nullable SQL type cannot map a NOT NULL column (DH-6).
  TextColumn get meta =>
      text().map(const JsonConverter()).withDefault(const Constant('{}'))();
  TextColumn get blocks =>
      text().map(const JsonListConverter()).withDefault(const Constant('[]'))();
  TextColumn get counts =>
      text().map(const IntListConverter()).withDefault(const Constant('[]'))();
  TextColumn get tags => text()
      .map(const StringListConverter())
      .withDefault(const Constant('[]'))();

  // Nullable: drift_dev wraps each converter in JsonTypeConverter2.asNullable,
  // whichever side of `.map()` the `.nullable()` is on.
  TextColumn get metaOrNull => text().map(const JsonConverter()).nullable()();
  TextColumn get blocksOrNull =>
      text().nullable().map(const JsonListConverter())();
  TextColumn get countsOrNull =>
      text().nullable().map(const IntListConverter()).nullable()();
  TextColumn get tagsOrNull => text()
      .nullable()
      .map(const StringListConverter())
      .withDefault(const Constant('[]'))();

  @override
  Set<Column<Object>> get primaryKey => {id};
}

// The `TypeConverter.json2` recipes that docs/database-tables.md and the
// README give instead of this package, so that drift_dev keeps building them.

final jsonObject = TypeConverter.json2<Map<String, Object?>>(
  fromJson: (json) => json! as Map<String, Object?>,
);
final jsonObjects = TypeConverter.json2<List<Map<String, Object?>>>(
  fromJson: (json) => List<Map<String, Object?>>.from(json! as List),
);
final intList = TypeConverter.json2<List<int>>(
  fromJson: (json) => List<int>.from(json! as List),
);
final stringList = TypeConverter.json2<List<String>>(
  fromJson: (json) => List<String>.from(json! as List),
);

/// A typed model with a converter of its own, as the docs show it.
class Preferences {
  const Preferences({required this.theme});

  factory Preferences.fromJson(Map<String, Object?> json) =>
      Preferences(theme: json['theme']! as String);

  final String theme;

  Map<String, Object?> toJson() => {'theme': theme};

  static final converter = TypeConverter.json2<Preferences>(
    fromJson: (json) => Preferences.fromJson(json! as Map<String, Object?>),
    toJson: (preferences) => preferences.toJson(),
  );
}

class Recipes extends Table {
  TextColumn get id => text()();
  TextColumn get settings => text().map(jsonObject)();
  TextColumn get blocks => text().map(jsonObjects).nullable()();
  TextColumn get counts => text().map(intList)();
  TextColumn get tags => text().map(stringList).nullable()();
  TextColumn get preferences => text().map(Preferences.converter).nullable()();

  @override
  Set<Column<Object>> get primaryKey => {id};
}

@DriftDatabase(tables: [Documents, Recipes])
class TestDatabase extends $TestDatabase {
  TestDatabase(super.e);

  @override
  int get schemaVersion => 1;
}
