import 'package:docs_example/database/database.dart';
import 'package:docs_example/features/cases/data/case_sync.dart';
import 'package:drift/drift.dart';
import 'package:offline_first_sync_drift/offline_first_sync_drift.dart';
import 'package:uuid/uuid.dart';

/// The signed-in user's records of the conflict-strategy cases — a few tags,
/// this device's preferences, a reading position, a tally — written here
/// first and queued for the server in the same transaction, like the todos
/// (`TodoRepository`). Each write names the fields it changed and the
/// version it was based on, which is what a conflict is detected and
/// settled by.
///
/// [clockSkew] is how far this device's clock is off, for the clock-skew
/// case: what `lastWriteWins` compares is the time an edit was made by the
/// clock of the device that made it.
final class CaseRepository {
  /// [userId] and [deviceId] are stamped on every record written here — see
  /// `TodoRepository`.
  new(this._db, {this.userId, this.deviceId});

  final AppDatabase _db;

  /// Whose records these are; `null` in tests that do not care.
  final String? userId;

  /// Which device writes them; `null` in tests that do not care.
  final String? deviceId;

  /// How far this device's clock is off: a write is stamped with the time
  /// plus this — the time a device whose clock is that far off would give
  /// it. Zero: on time.
  Duration clockSkew = Duration.zero;

  static const _uuid = Uuid();

  /// The ids of the case's records. The server keys a record by its id
  /// alone, across users, so each is made unique per user.
  String get bookId => 'book-${userId ?? ''}';
  String get tallyId => 'tally-${userId ?? ''}';
  String get preferencesId => Preference.idFor(userId ?? '', deviceId ?? '');

  /// The id of the tag [name] the cases start with.
  String tagId(String name) => 'tag-${userId ?? ''}-$name';

  late final _tags = SyncWriter<AppDatabase>(_db).forTable(tagSyncTable(_db));
  late final _preferences = SyncWriter<AppDatabase>(_db)
      .forTable(preferenceSyncTable(_db));
  late final _progress = SyncWriter<AppDatabase>(_db)
      .forTable(progressSyncTable(_db));
  late final _counters = SyncWriter<AppDatabase>(_db)
      .forTable(counterSyncTable(_db));

  /// The time a write here is stamped with: this device's clock, as far off
  /// as [clockSkew] says.
  ///
  /// Case C5 (docs/cases.md): `lastWriteWins` compares this time with the
  /// server's time of its version — the clock decides, not the real order.
  DateTime now() => DateTime.now().toUtc().add(clockSkew);

  // --- Tags: serverWins

  /// The tags that are not deleted, by name.
  Stream<List<Tag>> watchTags() =>
      (_db.select(_db.tags)
            ..where((t) => t.deletedAt.isNull() & t.deletedAtLocal.isNull())
            ..orderBy([(t) => OrderingTerm(expression: t.name)]))
          .watch();

  /// A new tag, queued — [id] when given, else a new one.
  Future<Tag> addTag(String name, {String color = 'yellow', String? id}) async {
    final at = now();
    final tag = Tag(
      id: id ?? _uuid.v4(),
      userId: userId,
      deviceId: deviceId,
      name: name.trim(),
      color: color,
      updatedAt: at,
    );
    await _tags.insertAndEnqueue(tag, localTimestamp: at);
    return tag;
  }

  /// [tag] renamed to [name], queued against the version it was.
  Future<void> renameTag(Tag tag, String name) async {
    final current = await _current(_db.tags, tag.id);
    if (current == null || current.name == name) return;
    final at = now();
    await _tags.replaceAndEnqueue(
      current.copyWith(name: name, deviceId: Value(deviceId), updatedAt: at),
      baseUpdatedAt: current.updatedAt,
      changedFields: const {'name'},
      localTimestamp: at,
    );
  }

  // --- Preferences: clientWins

  /// This device's preferences row, as it changes; `null` while there is
  /// none.
  Stream<Preference?> watchPreferences() =>
      (_db.select(_db.preferences)
            ..where((p) => p.id.equals(preferencesId))
            ..limit(1))
          .watchSingleOrNull();

  /// This device's preferences, made and queued when it has none yet.
  Future<Preference> ensurePreferences() async {
    final id = preferencesId;
    final existing = await _current(_db.preferences, id);
    if (existing != null) return existing;
    final at = now();
    final created = Preference(
      id: id,
      userId: userId,
      deviceId: deviceId,
      updatedAt: at,
    );
    await _preferences.insertAndEnqueue(created, localTimestamp: at);
    return created;
  }

  /// This device's preferences with the given ones changed, queued with
  /// the fields that changed.
  Future<void> setPreferences({
    String? theme,
    bool? compact,
    bool? notifications,
  }) async {
    final current = await ensurePreferences();
    final changed = {
      if (theme != null && theme != current.theme) 'theme',
      if (compact != null && compact != current.compact) 'compact',
      if (notifications != null && notifications != current.notifications)
        'notifications',
    };
    if (changed.isEmpty) return;
    final at = now();
    await _preferences.replaceAndEnqueue(
      current.copyWith(
        theme: theme,
        compact: compact,
        notifications: notifications,
        deviceId: Value(deviceId),
        updatedAt: at,
      ),
      baseUpdatedAt: current.updatedAt,
      changedFields: changed,
      localTimestamp: at,
    );
  }

  // --- Progress: lastWriteWins

  /// The reading position of the case's book, as it changes.
  Stream<ReadingProgress?> watchProgress() =>
      (_db.select(_db.progress)
            ..where((p) => p.id.equals(bookId))
            ..limit(1))
          .watchSingleOrNull();

  /// The case's book, made and queued when there is none yet.
  Future<ReadingProgress> ensureProgress() async {
    final existing = await _current(_db.progress, bookId);
    if (existing != null) return existing;
    final at = now();
    final created = ReadingProgress(
      id: bookId,
      userId: userId,
      deviceId: deviceId,
      title: 'Dune',
      pages: 412,
      updatedAt: at,
    );
    await _progress.insertAndEnqueue(created, localTimestamp: at);
    return created;
  }

  /// The reader is on [page] now — stamped, for `lastWriteWins`, with this
  /// device's clock ([now]).
  Future<void> setPage(int page) async {
    final current = await ensureProgress();
    final next = page.clamp(0, current.pages);
    if (next == current.page) return;
    final at = now();
    await _progress.replaceAndEnqueue(
      current.copyWith(page: next, deviceId: Value(deviceId), updatedAt: at),
      baseUpdatedAt: current.updatedAt,
      changedFields: const {'page'},
      localTimestamp: at,
    );
  }

  // --- Counters: merge

  /// The case's tally, as it changes.
  Stream<Counter?> watchCounter() =>
      (_db.select(_db.counters)
            ..where((c) => c.id.equals(tallyId))
            ..limit(1))
          .watchSingleOrNull();

  /// The case's tally, made and queued when there is none yet.
  Future<Counter> ensureCounter() async {
    final existing = await _current(_db.counters, tallyId);
    if (existing != null) return existing;
    final at = now();
    final created = Counter(
      id: tallyId,
      userId: userId,
      deviceId: deviceId,
      name: 'Glasses of water',
      counts: {deviceId ?? '?': 0},
      updatedAt: at,
    );
    await _counters.insertAndEnqueue(created, localTimestamp: at);
    return created;
  }

  /// This device's slot of the tally up by [by]: only its own slot, which
  /// is what lets the merge keep everybody's increments.
  Future<void> increment({int by = 1}) async {
    final current = await ensureCounter();
    final device = deviceId ?? '?';
    final at = now();
    await _counters.replaceAndEnqueue(
      current.copyWith(
        counts: {...current.counts, device: (current.counts[device] ?? 0) + by},
        deviceId: Value(deviceId),
        updatedAt: at,
      ),
      baseUpdatedAt: current.updatedAt,
      changedFields: const {'counts'},
      localTimestamp: at,
    );
  }

  Future<R?> _current<T extends Table, R>(
    TableInfo<T, R> table,
    String id,
  ) async {
    final column = table.columnsByName['id']! as GeneratedColumn<String>;
    return (_db.select(
      table,
    )..where((_) => column.equals(id))).getSingleOrNull();
  }
}
