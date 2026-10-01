# drift_helpers

drift `TypeConverter`s for the JSON shapes apps keep in TEXT columns. Pure
Dart, no Flutter dependency.

It is not on pub.dev: depend on it through git, with
`path: packages/drift_helpers`. Coming from 0.2 with nullable `JsonConverter`
columns: see the CHANGELOG, "Migrating a database that holds `'{}'` for null".

| Converter | Dart type | Stored as |
|---|---|---|
| `JsonConverter` | `Map<String, Object?>` | a JSON object |
| `JsonListConverter` | `List<Map<String, Object?>>` | a JSON array of objects |
| `IntListConverter` | `List<int>` | a JSON array of integers |
| `StringListConverter` | `List<String>` | a JSON array of strings |

```dart
import 'package:drift_helpers/drift_helpers.dart';

class Notes extends Table {
  TextColumn get id => text()();

  // NOT NULL: always a value, `{}` / `[]` when empty.
  TextColumn get tags => text()
      .map(const StringListConverter())
      .withDefault(const Constant('[]'))();
  TextColumn get settings => text()
      .map(const JsonConverter())
      .withDefault(const Constant('{}'))();

  // Nullable: null is SQL NULL.
  TextColumn get extra => text().map(const JsonConverter()).nullable()();
}
```

## Null

The converters map values, never null: their Dart and SQL types are
non-nullable. Put `.nullable()` on the column, before or after `.map()`, and
drift_dev wraps the converter in `JsonTypeConverter2.asNullable`, which maps
null to SQL NULL and to JSON null in both directions. Without `.nullable()`
the column is NOT NULL.

So null means "no value" and nothing else. It is never written as `{}` or
`[]`, and `{}` or `[]` never read back as null. Two reasons that matter with
[offline_first_sync_drift](../offline_first_sync_drift):

- An edit written with `replaceAndEnqueueDiff` is pushed with the fields it
  changed (`changedFields`), found by comparing the row's JSON before and
  after. A null that came back from the
  database as `{}` differs from the app's null, so an edit of anything else
  also "changes" that field. Merges then apply that field too.
- Queries: `WHERE extra IS NULL` finds the rows that have no value.

## Errors

Reading data a converter does not map throws a `FormatException`. That
covers text that is not JSON (the empty string included), a value of the
wrong shape, and null for a NOT NULL column. For the lists it also covers an
element of the wrong type, reported with its index:

- `JsonListConverter`: an element that is not an object.
- `StringListConverter`: an element that is not a string. A single string is
  not wrapped into a list.
- `IntListConverter`: an element that is not an integer. A whole double
  (`2.0`, `1e3`) is an integer, since JSON does not tell them apart. A
  fraction, or a double beyond the `int` range, is not.

The message names the converter and the Dart type it found, for example
`IntListConverter: element 1: expected an integer, got Null`. It never
repeats the stored content, which can be anything, a token included.

Why throw instead of making something up: a pulled row goes through the data
class's `fromJson` (the one drift generates; a row class of your own,
`@UseRowClass`, goes through its own `fromJson`, which then decides), and the
sync engine reads each row inside a `try`. With
`SyncConfig.skipInvalidPulledRows` (the default) a row that throws is skipped
and reported as a `SyncErrorEvent`, and the rest of the page is stored. A
converter that turned the bad value into `[]` or `null` stored the row
altered instead, and the next push sent that back to the server. For a local
read the failure is visible where the row is read.

## Data class JSON

Each converter is a `JsonTypeConverter2`, so drift's generated `toJson` /
`fromJson` go through it: the JSON holds the object or the array itself, not
a string of JSON (drift's deprecated `TypeConverter.json` encodes twice), and
pulled rows are checked like stored ones.

## Immutability

Every list a converter returns is unmodifiable, empty or not. Maps are
returned as decoded (from the column) or as given (to `fromJson`), neither
copied nor frozen. A frozen map would have to be copied on every read, deeply
for the nested maps and lists of a JSON document. Rows mutated after a read
would also start failing at run time, where the analyzer cannot point at
them. Treat the maps as read-only like the rest of the row, and copy one to
edit it.

## Compared with `TypeConverter.json2`

drift can do this without the package:

```dart
final tagsConverter = TypeConverter.json2<List<String>>(
  fromJson: (json) => List<String>.from(json! as List),
);

class Notes extends Table {
  TextColumn get tags => text().map(tagsConverter)();
}
```

This package adds:

- The four shapes, ready to use.
- `const` instances.
- Checks with messages. drift's converter passes `jsonDecode`'s
  `FormatException` through, and that exception quotes the column's text. A
  wrong element becomes a `TypeError` from the cast, which says neither the
  column nor the element.

That is all. For a typed model (json_serializable, freezed) use `json2` with
the model's own `fromJson` / `toJson`: these converters hand out untyped maps.
