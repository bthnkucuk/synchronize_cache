## 0.3.0

Every converter now reads JSON of its shape or throws, and null is SQL NULL.

- **Breaking:** `JsonConverter` is a `TypeConverter<Map<String, Object?>,
  String>` and `JsonListConverter` a `TypeConverter<List<Map<String, Object?>>,
  String>`: non-nullable, like the two list converters. Run
  `build_runner`. Nothing changes in the column declarations:
  - On `.nullable()` columns drift_dev now wraps them in
    `JsonTypeConverter2.asNullable`.
  - A NOT NULL JSON column is now possible
    (`text().map(const JsonConverter())()`). It used to fail the build.
  - Data class fields become `Map<String, Object?>` /
    `List<Map<String, Object?>>` (was `dynamic`). Code that calls members on
    a map's values without a cast or a type check no longer compiles.
- **Breaking:** null is SQL NULL. `JsonConverter` wrote `'{}'` for null, so
  null never survived a write, and `{}` read back where null was meant. See
  the migration below.
- **Breaking:** reading throws a `FormatException` for data a converter does
  not map, from the column and from JSON alike. The message names the
  converter, the element and the type found, never the content. Before,
  the converters made something up:
  - Text that is not JSON (the empty string included) read as null or `[]`.
  - `JsonConverter`: a JSON value that is not an object read as null.
  - `JsonListConverter`: elements that are not objects were dropped.
  - `StringListConverter`: elements were `toString()`ed (`null` became
    `"null"`), and a single value was wrapped into a list.
  - `IntListConverter`: fractions were truncated, and one bad element emptied
    the whole list. It still accepts whole doubles (`2.0`), but no longer a
    fraction or a double beyond the `int` range.
  - `fromJson(null)` for a NOT NULL column read as `[]` (list converters).
- **Breaking:** every list a converter returns is unmodifiable. Maps are
  returned as decoded, not copied or frozen.
- **Breaking:** `StringListConverter.jsonConverter`, a static field anyone
  could reassign, is gone. `const StringListConverter()` is itself a
  `JsonTypeConverter2`. For drift's own converter use
  `TypeConverter.json2(fromJson: (j) => List<String>.from(j! as List))`.
- The converters no longer log through `dart:developer`: a failure is the
  exception, and a log line carried the column's content.
- Tests: a drift_dev-generated test database with every converter on NOT NULL
  and nullable columns. It is regenerated and run in CI.
- Docs: the null rule, the error policy, and how the package compares with
  `TypeConverter.json2`. No more "jsonb", `integer[]` or `text[]`: every
  column is TEXT holding JSON.

### Migrating a database that holds `'{}'` for null

Every null that went through `JsonConverter` was written as `'{}'`. For each
nullable `JsonConverter` column where null means something, bump
`schemaVersion` and turn those back into NULL in `onUpgrade`:

```dart
onUpgrade: (m, from, to) async {
  if (from < 7) {
    await customUpdate(
      "UPDATE notes SET extra = NULL WHERE extra = '{}'",
      updates: {notes}, // so that watch() streams re-query
    );
  }
},
```

- **It is lossy.** A `{}` written on purpose and a null written as `'{}'` are
  the same bytes. Every `{}` in the column becomes NULL, so decide column by
  column.
- **Exact match is enough.** Every value written through the converter came
  from `jsonEncode`, so an empty object is always the two characters `{}`.
- **It changes this device only.** A raw `UPDATE` does not go through the
  outbox, so nothing is pushed. Rows already pushed with `{}` stay `{}` on
  the server. If the field means null there too, run the same update on the
  backend, bumping each row's `updated_at` so that clients pull it.
- **Other tolerated text.** The old converters also read text they never
  wrote: `''` as null or `[]`, and the text `null`. If something else wrote
  such values into these columns, normalize them in the same migration, or
  those rows will fail to read.

## 0.2.0

- **Breaking:** the minimum Dart SDK is now 3.13 (was 3.7).
- Inherits the workspace's strict analysis options; raw `Map` types in
  `JsonListConverter` are now explicit (no behaviour change).
- Dependencies: `drift` ^2.35.0, `meta` ^1.19.0.

## 0.1.0

- Exposes `JsonConverter`, `JsonListConverter`, `IntListConverter`,
  and `StringListConverter`.
