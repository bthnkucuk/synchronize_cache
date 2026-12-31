import 'package:drift/drift.dart';
import 'package:meta/meta.dart';
import 'package:offline_first_sync_drift/src/constants.dart';
import 'package:offline_first_sync_drift/src/server_timestamp.dart';

/// Configuration for a syncable table.
/// Registered in SyncEngine for automatic synchronization.
class SyncableTable<T> {
  const SyncableTable({
    required this.kind,
    required this.table,
    required this.fromJson,
    required this.toJson,
    this.toInsertable,
    this.getId,
    this.getUpdatedAt,
  });

  /// Entity kind on the server (for example, `daily_feeling`).
  final String kind;

  /// Drift table.
  final TableInfo<Table, T> table;

  /// Factory that creates an entity from server JSON.
  final T Function(Map<String, dynamic> json) fromJson;

  /// Serializes an entity to JSON sent to the server.
  final Map<String, dynamic> Function(T entity) toJson;

  /// Converts an entity to Insertable for DB writes.
  /// If you use `@UseRowClass(T, generateInsertable: true)`,
  /// pass: `toInsertable: (e) => e.toInsertable()`.
  /// If `T` already implements `Insertable<T>`, this can be omitted.
  final Insertable<T> Function(T entity)? toInsertable;

  /// Gets an entity ID. By default searches common ID field names.
  final String Function(T entity)? getId;

  /// Gets an entity updatedAt. By default searches common timestamp fields.
  final DateTime Function(T entity)? getUpdatedAt;

  /// The column of [table] whose value is the entity id this library keys
  /// operations on — what [idOf] returns — or null when the table offers
  /// none.
  ///
  /// A single-column primary key is the app's own statement of what
  /// identifies a row, so it is taken as it stands, also when it is named
  /// something other than `id`. A table keyed on several columns
  /// (`primaryKey => {userId, id}`, how an app that holds more than one
  /// account at a time declares its tables) carries the entity id in its
  /// `id` column instead.
  ///
  /// Null means the engine cannot pick one row out by its entity id: it then
  /// leaves the row alone and says so rather than guess a column. Give such
  /// a table a column named `id` holding the entity id, or a single-column
  /// primary key.
  GeneratedColumn<Object>? get entityIdColumn {
    final pk = table.$primaryKey;
    if (pk.length == 1) return pk.first;
    return table.columnsByName[SyncFields.id];
  }

  /// Whether an explicit [getUpdatedAt] callback was provided.
  ///
  /// Exposed as a `bool` so callers holding `SyncableTable<dynamic>` can check
  /// without triggering Dart's contravariant function-field cast check.
  @internal
  bool get hasCustomUpdatedAt => getUpdatedAt != null;

  /// The `DateTime` column holding this table's `updated_at` timestamp, or
  /// null when the table does not expose one directly.
  @internal
  GeneratedColumn<DateTime>? get updatedAtColumn {
    final column =
        table.columnsByName[SyncFields.updatedAtSnake] ??
        table.columnsByName[SyncFields.updatedAt];
    return column is GeneratedColumn<DateTime> ? column : null;
  }

  /// Gets Insertable from an entity.
  Insertable<T> getInsertable(T entity) {
    if (toInsertable != null) {
      return toInsertable!(entity);
    }
    // Fallback: assume entity implements Insertable<T>
    return entity as Insertable<T>;
  }

  /// [entity] — a row the server sent, read by [fromJson] — as the sync
  /// writes it into [table]: every column [getInsertable] maps, nulls
  /// included, however drift asks for them.
  ///
  /// Every write of a server row is an upsert (`insertOnConflictUpdate`), and
  /// an upsert asks for the row's columns with `nullToAbsent`. Drift's own
  /// data classes (a table without `@UseRowClass`) then leave a null field
  /// out, and the column kept its old value: a field the server set to null
  /// stayed set here, and a row the server brought back stayed deleted
  /// (`deleted_at`, `deleted_at_local`) — silently, for good. The insertable
  /// `@UseRowClass(generateInsertable: true)` generates writes its nulls
  /// already; this makes every other one do the same.
  @internal
  Insertable<T> serverRow(T entity) => _WholeRow<T>(getInsertable(entity));

  /// Gets an entity ID.
  ///
  /// Prefer providing [getId] for best performance and correctness.
  /// Fallback: derives id from [toJson] using [SyncFields.idFields].
  ///
  /// A [StateError] for an empty id, from [getId] too. The engine keys a
  /// row's operations, base and version on its id, and an empty one is a
  /// server-assigned id that is not assigned yet — what the REST transport
  /// sends as a `POST` to the collection. Nothing puts the id the server
  /// chooses into the local row: the placeholder row would stay beside the
  /// server's record, and every later upsert of it would be another `POST`.
  /// Make the id on the device (a UUID).
  String idOf(T entity) => idOfWithJson(entity, null);

  /// Like [idOf], reusing an already-available [json] map when [getId] is
  /// omitted so callers that already hold the row JSON avoid a redundant
  /// [toJson] call.
  @internal
  String idOfWithJson(T entity, Map<String, Object?>? json) {
    if (getId case final getId?) {
      final id = getId(entity);
      if (id.isEmpty) {
        throw StateError(
          'The entity id of a "$kind" row is empty. The sync keys a row on '
          'its id: make it on the device (a UUID) — a server-assigned id '
          'cannot be synced.',
        );
      }
      return id;
    }
    final source = json ?? toJson(entity);
    for (final key in SyncFields.idFields) {
      final value = source[key];
      if (value != null && value.toString().isNotEmpty) {
        return value.toString();
      }
    }
    throw StateError(
      'Cannot determine entity id for kind "$kind". '
      'Provide getId: (e) => e.id (recommended).',
    );
  }

  /// Gets entity updatedAt.
  ///
  /// Prefer providing [getUpdatedAt] for best performance and correctness.
  /// Fallback: derives timestamp from [toJson] using [SyncFields.updatedAtFields].
  DateTime updatedAtOf(T entity) {
    if (getUpdatedAt != null) return getUpdatedAt!(entity);
    final json = toJson(entity);
    for (final key in SyncFields.updatedAtFields) {
      if (tryParseServerTimestamp(json[key]) case final parsed?) {
        return parsed;
      }
    }
    throw StateError(
      'Cannot determine entity updatedAt for kind "$kind". '
      'Provide getUpdatedAt: (e) => e.updatedAt (recommended).',
    );
  }
}

/// An [Insertable] that gives every column of [_row], nulls included,
/// however it is asked: see [SyncableTable.serverRow].
final class const _WholeRow<T>(final Insertable<T> _row)
    implements Insertable<T> {
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) => _row.toColumns(false);
}

/// Sugar for concise table registration.
extension SyncTableRegistrationExtension<T> on TableInfo<Table, T> {
  /// Create [SyncableTable] from a Drift table reference.
  ///
  /// Defaults [kind] to `actualTableName` when omitted.
  /// Requires explicit [getId] and [getUpdatedAt] to avoid runtime reflection
  /// fallbacks and fail fast during setup.
  SyncableTable<T> syncTable({
    String? kind,
    required T Function(Map<String, dynamic> json) fromJson,
    required Map<String, dynamic> Function(T entity) toJson,
    Insertable<T> Function(T entity)? toInsertable,
    required String Function(T entity) getId,
    required DateTime Function(T entity) getUpdatedAt,
  }) {
    final resolvedKind = (kind ?? actualTableName).trim();
    if (resolvedKind.isEmpty) {
      throw ArgumentError.value(kind, 'kind', 'kind must not be empty');
    }

    return SyncableTable<T>(
      kind: resolvedKind,
      table: this,
      fromJson: fromJson,
      toJson: toJson,
      toInsertable: toInsertable,
      getId: getId,
      getUpdatedAt: getUpdatedAt,
    );
  }
}
