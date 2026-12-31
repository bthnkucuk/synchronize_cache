import 'dart:async';
import 'dart:convert';

import 'package:bloc_signals/bloc_signals.dart';
import 'package:docs_example/core/message/message.dart';
import 'package:docs_example/database/database.dart';
import 'package:docs_example/features/cases/cubit/cases_cubit.dart';
import 'package:docs_example/features/cases/data/case_repository.dart';
import 'package:docs_example/features/cases/data/case_sync.dart';
import 'package:docs_example/features/lab/data/lab_actions.dart';
import 'package:docs_example/features/lab/failures/lab_message.dart';
import 'package:docs_example/features/session/data/session.dart';
import 'package:docs_example/features/sync/cubit/sync_service.dart';
import 'package:docs_example/features/sync/data/switchable_client.dart';
import 'package:docs_example/features/sync_log/cubit/sync_run_log.dart';
import 'package:docs_example/features/sync_log/model/run_story.dart';
import 'package:docs_example/features/sync_log/model/sync_run.dart';
import 'package:docs_example/features/tables/data/feature_repository.dart';
import 'package:docs_example/features/tables/data/feature_sync.dart';
import 'package:docs_example/features/tables/data/readings_sync.dart';
import 'package:docs_example/features/tables/model/row_words.dart';
import 'package:docs_example/features/tables/model/table_catalogue.dart';
import 'package:drift/drift.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:offline_first_sync_drift/offline_first_sync_drift.dart'
    show OutboxEntry, SyncDatabaseMixin;
import 'package:signals_core/signals_core.dart' show SignalOptions;

/// A row of a table: its kind and its id.
typedef RowKey = (String kind, String id);

/// Where a peek at the server stands.
enum PeekState {
  /// Being read.
  loading,

  /// The server has a live record.
  found,

  /// The server has none: never sent, or deleted there.
  missing,

  /// The server could not be asked.
  failed,
}

/// What the server holds for a row, as the last peek read it — read only,
/// on demand.
@immutable
final class Peek {
  const new(this.state, {this.record, this.error, this.at, this.here});

  final PeekState state;

  /// The record as the server sent it, when [state] is found.
  final Map<String, Object?>? record;

  /// Why it could not be read.
  final String? error;

  /// When it was read.
  final DateTime? at;

  /// The row as this device had it when the server was asked; `null` when
  /// the asker did not say.
  final Map<String, Object?>? here;

  /// Whether the peek is still about [row]: the row has not changed since
  /// the server was asked. Once it has — a sync settled a conflict, a
  /// change arrived — what the server held then is no longer what it holds,
  /// and the peek goes (QA round 3's N7: after the conflict the row read
  /// "team", and the peek above it still said the server had "home").
  bool isAbout(Map<String, Object?> row) {
    final here = this.here;
    return here == null || _encode(here) == _encode(row);
  }

  static String _encode(Map<String, Object?> json) =>
      jsonEncode(json, toEncodable: (value) => '$value');

  @override
  bool operator ==(Object other) =>
      other is Peek &&
      other.state == state &&
      mapEquals(other.record, record) &&
      other.error == error &&
      other.at == at &&
      (other.here == null) == (here == null) &&
      (here == null || _encode(other.here!) == _encode(here!));

  @override
  int get hashCode =>
      Object.hash(state, record == null ? null : jsonEncode(record), error, at);
}

/// The last run of the sync log that touched a row, and which of its
/// records the row is.
typedef LastRun = ({SyncRun run, int index});

/// What the Tables page shows: every table's rows on this device, the
/// peeks at the server, the last run of each row, how the readings' send
/// stands, and what a button is doing.
@immutable
final class TablesState {
  const new({
    this.tags = const [],
    this.preferences = const [],
    this.progress = const [],
    this.counters = const [],
    this.labels = const [],
    this.checklists = const [],
    this.readings = const [],
    this.readingEntries = const {},
    this.read = const {},
    this.peeks = const {},
    this.lastRuns = const {},
    this.givenUp = const {},
    this.wire = const ReadingsWire(),
    this.lastSend,
    this.skew = Duration.zero,
    this.busy = false,
    this.message,
  });

  final List<Tag> tags;
  final List<Preference> preferences;
  final List<ReadingProgress> progress;
  final List<Counter> counters;
  final List<Label> labels;
  final List<ChecklistWithItems> checklists;
  final List<Reading> readings;

  /// The queued operations of the readings, by reading id — the readings'
  /// chips (the session's chips do not know the kind).
  final Map<String, OutboxEntry> readingEntries;

  /// The kinds read at least once.
  final Set<String> read;

  final Map<RowKey, Peek> peeks;
  final Map<RowKey, LastRun> lastRuns;

  /// The labels whose edit was given up here, with the version each row was
  /// left at (`FeatureRepository.watchGivenUpLabels`).
  final Map<String, DateTime> givenUp;

  /// Where the readings' send under way stands.
  final ReadingsWire wire;

  /// What the last send of the readings did.
  final ReadingsSend? lastSend;

  /// How far this device's clock is off, for lastWriteWins.
  final Duration skew;

  /// Whether a button's work is under way.
  final bool busy;

  /// How the last button went — shown once, then cleared.
  final Message? message;

  TablesState copyWith({
    List<Tag>? tags,
    List<Preference>? preferences,
    List<ReadingProgress>? progress,
    List<Counter>? counters,
    List<Label>? labels,
    List<ChecklistWithItems>? checklists,
    List<Reading>? readings,
    Map<String, OutboxEntry>? readingEntries,
    Set<String>? read,
    Map<RowKey, Peek>? peeks,
    Map<RowKey, LastRun>? lastRuns,
    Map<String, DateTime>? givenUp,
    ReadingsWire? wire,
    ReadingsSend? lastSend,
    Duration? skew,
    bool? busy,
  }) => TablesState(
    tags: tags ?? this.tags,
    preferences: preferences ?? this.preferences,
    progress: progress ?? this.progress,
    counters: counters ?? this.counters,
    labels: labels ?? this.labels,
    checklists: checklists ?? this.checklists,
    readings: readings ?? this.readings,
    readingEntries: readingEntries ?? this.readingEntries,
    read: read ?? this.read,
    peeks: peeks ?? this.peeks,
    lastRuns: lastRuns ?? this.lastRuns,
    givenUp: givenUp ?? this.givenUp,
    wire: wire ?? this.wire,
    lastSend: lastSend ?? this.lastSend,
    skew: skew ?? this.skew,
    busy: busy ?? this.busy,
    message: message,
  );

  TablesState withMessage(Message? message) => TablesState(
    tags: tags,
    preferences: preferences,
    progress: progress,
    counters: counters,
    labels: labels,
    checklists: checklists,
    readings: readings,
    readingEntries: readingEntries,
    read: read,
    peeks: peeks,
    lastRuns: lastRuns,
    givenUp: givenUp,
    wire: wire,
    lastSend: lastSend,
    skew: skew,
    busy: busy,
    message: message,
  );

  /// Whether the edit of the label [id], last written at [version], was
  /// given up here and the row is still that version: this device holds
  /// what was typed, the server another version.
  bool gaveUp(String id, DateTime version) =>
      givenUp[id]?.isAtSameMomentAs(version) ?? false;

  /// The row [key]'s last run, when the log has one.
  LastRun? lastRunOf(RowKey key) => lastRuns[key];

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is TablesState &&
          listEquals(other.tags, tags) &&
          listEquals(other.preferences, preferences) &&
          listEquals(other.progress, progress) &&
          listEquals(other.counters, counters) &&
          listEquals(other.labels, labels) &&
          listEquals(other.checklists, checklists) &&
          listEquals(other.readings, readings) &&
          mapEquals(other.readingEntries, readingEntries) &&
          setEquals(other.read, read) &&
          mapEquals(other.peeks, peeks) &&
          mapEquals(other.lastRuns, lastRuns) &&
          mapEquals(other.givenUp, givenUp) &&
          other.wire == wire &&
          identical(other.lastSend, lastSend) &&
          other.skew == skew &&
          other.busy == busy &&
          other.message == message;

  @override
  int get hashCode => Object.hash(
    Object.hashAll(tags),
    Object.hashAll(preferences),
    Object.hashAll(progress),
    Object.hashAll(counters),
    Object.hashAll(labels),
    Object.hashAll(checklists),
    Object.hashAll(readings),
    readingEntries.length,
    Object.hashAllUnordered(read),
    Object.hashAllUnordered(
      peeks.entries.map((e) => Object.hash(e.key, e.value)),
    ),
    lastRuns.length,
    givenUp.length,
    wire,
    lastSend,
    skew,
    busy,
    message,
  );
}

/// The Tables page: every synced table of the demo, row by row — and what
/// its buttons do to them. A row changed here goes through its table's
/// repository, queued and sent like a todo ([CaseRepository],
/// [FeatureRepository]); a row changed elsewhere is the Lab's other device
/// ([LabActions], stamped `LAB`); a peek reads what the server holds,
/// through the session's client, and writes nothing.
///
/// The readings are sent by an engine of their own ([ReadingsSync]).
final class TablesCubit extends CubitSignal<TablesState> {
  new({
    required this.db,
    required this.cases,
    required this.features,
    required this.actions,
    required this.sync,
    required this.runs,
    required this.readingsSync,
    required this.backendUrl,
    required this._peekClient,
    this.device,
  }) : super(
         initialState: TablesState(skew: cases.clockSkew),
         options: const SignalOptions(name: 'TablesCubit'),
       ) {
    void follow<T>(String kind, Stream<T> rows, TablesState Function(T) put) {
      _subscriptions.add(
        rows.listen((value) {
          final next = put(value);
          _emit(next.copyWith(read: {...next.read, kind}));
        }),
      );
    }

    follow(CaseKinds.tags, _all(db.tags), (List<Tag> rows) {
      final own = {for (final name in CasesCubit.tagNames) cases.tagId(name)};
      return value.copyWith(tags: _ownFirst(rows, own, (t) => t.id));
    });
    follow(
      CaseKinds.preferences,
      _all(db.preferences),
      (List<Preference> rows) => value.copyWith(
        preferences: _ownFirst(rows, {cases.preferencesId}, (p) => p.id),
      ),
    );
    follow(
      CaseKinds.progress,
      _all(db.progress),
      (List<ReadingProgress> rows) => value.copyWith(
        progress: _ownFirst(rows, {cases.bookId}, (p) => p.id),
      ),
    );
    follow(
      CaseKinds.counters,
      _all(db.counters),
      (List<Counter> rows) => value.copyWith(
        counters: _ownFirst(rows, {cases.tallyId}, (c) => c.id),
      ),
    );
    follow(
      FeatureKinds.labels,
      features.watchLabels(),
      (List<Label> rows) => value.copyWith(labels: rows),
    );
    follow(
      FeatureKinds.checklists,
      features.watchChecklists(),
      (List<ChecklistWithItems> rows) => value.copyWith(checklists: rows),
    );
    follow(
      FeatureKinds.readings,
      features.watchReadings(),
      (List<Reading> rows) => value.copyWith(readings: rows),
    );
    _subscriptions.add(
      (db as SyncDatabaseMixin).outbox
          .watchEntries(kinds: const {FeatureKinds.readings})
          .listen(
            (entries) => _emit(
              value.copyWith(
                readingEntries: {
                  for (final entry in entries) entry.entityId: entry,
                },
              ),
            ),
          ),
    );
    _subscriptions.add(
      features.watchGivenUpLabels().listen(
        (givenUp) => _emit(value.copyWith(givenUp: givenUp)),
      ),
    );
    _stopFollowingRuns = runs.state.subscribe(_indexRuns);
    readingsSync.wire.addListener(_wireChanged);
  }

  /// What [session] shows and does it with: its database, its repositories,
  /// its sync and run log, the Lab's other device, and an engine of the
  /// readings' own over the session's client — through the device's
  /// network switch.
  factory of(Session session) {
    final environment = session.environment;
    final client = SwitchableClient(
      environment.network,
      inner: environment.client,
    );
    return TablesCubit(
      db: session.db,
      cases: session.cases,
      features: FeatureRepository(
        session.db,
        userId: session.userId,
        deviceId: environment.device.id,
      ),
      actions: session.labActions,
      sync: session.sync.service,
      runs: session.sync.runs,
      readingsSync: ReadingsSync(
        db: session.db,
        backendUrl: environment.backendUrl,
        token: session.credentials.authorization,
        refreshToken: session.credentials.renewedAuthorization,
        client: client,
        device: environment.device.id,
      ),
      backendUrl: environment.backendUrl,
      peekClient: session.downloads,
      device: environment.device.id,
    ).._ownedClient = client;
  }

  final AppDatabase db;
  final CaseRepository cases;
  final FeatureRepository features;
  final LabActions actions;
  final SyncService sync;
  final SyncRunLog runs;
  final ReadingsSync readingsSync;
  final Uri backendUrl;

  /// This device's id; `null` in tests that do not care.
  final String? device;
  final http.Client _peekClient;
  http.Client? _ownedClient;

  final List<StreamSubscription<Object?>> _subscriptions = [];
  late final void Function() _stopFollowingRuns;

  /// How many rows of a table the page shows at most: the case's own
  /// records first, then the newest.
  static const shownRows = 12;

  /// How many readings one press adds.
  static const readingsPerPress = 20;

  Stream<List<R>> _all<T extends Table, R>(TableInfo<T, R> table) =>
      db.select(table).watch();

  /// [rows] with the ones whose id is in [own] first, then the newest.
  static List<R> _ownFirst<R>(
    List<R> rows,
    Set<String> own,
    String Function(R row) idOf,
  ) {
    DateTime updated(R row) => switch (row) {
      final Tag tag => tag.updatedAt,
      final Preference preference => preference.updatedAt,
      final ReadingProgress progress => progress.updatedAt,
      final Counter counter => counter.updatedAt,
      _ => DateTime.fromMillisecondsSinceEpoch(0),
    };
    return [
      ...rows.where((row) => own.contains(idOf(row))),
      ...rows.where((row) => !own.contains(idOf(row))).toList()
        ..sort((a, b) => updated(b).compareTo(updated(a))),
    ];
  }

  /// The newest run that did something to each row — the run its note
  /// tells, when it is worth telling ([isTold]); a run that touched it and
  /// changed nothing is skipped ([changedTheRow]).
  void _indexRuns(SyncRunLogState state) {
    final shown = {for (final table in shownTables) table.kind}
      ..add(FeatureKinds.checklistItems);
    final last = <RowKey, LastRun>{};
    for (final run in state.runs) {
      for (final (index, op) in run.operations.indexed) {
        final key = (op.kind, op.entityId);
        if (!shown.contains(op.kind) || last.containsKey(key)) continue;
        if (!changedTheRow(op, run)) continue;
        last[key] = (run: run, index: index);
      }
    }
    _emit(value.copyWith(lastRuns: last));
  }

  void _wireChanged() => _emit(value.copyWith(wire: readingsSync.wire.value));

  // --- Reading the server

  /// Reads what the server holds for [key] — through the session's client,
  /// with the user's token and the device's network switch — and writes
  /// nothing. [here] is the row as this device has it now: the peek is
  /// shown while the row stays so ([Peek.isAbout]).
  Future<void> peek(RowKey key, {Map<String, Object?>? here}) async {
    if (isClosed) return;
    final (kind, id) = key;
    _emit(
      value.copyWith(
        peeks: {
          ...value.peeks,
          key: Peek(PeekState.loading, here: here),
        },
      ),
    );
    Peek peek;
    try {
      final response = await _peekClient.get(
        backendUrl.resolve('/$kind/${Uri.encodeComponent(id)}'),
      );
      peek = switch (response.statusCode) {
        200 => Peek(
          PeekState.found,
          record: (jsonDecode(response.body) as Map).cast<String, Object?>(),
          at: DateTime.now(),
          here: here,
        ),
        404 => Peek(PeekState.missing, at: DateTime.now(), here: here),
        final status => Peek(
          PeekState.failed,
          error: 'HTTP $status',
          here: here,
        ),
      };
    } on Object catch (error) {
      peek = Peek(PeekState.failed, error: '$error', here: here);
    }
    _emit(value.copyWith(peeks: {...value.peeks, key: peek}));
  }

  // --- Changing a row here, and elsewhere

  /// Whether [key] can be changed on this device: every row but another
  /// device's preferences, a book or a tally that is not the case's, and a
  /// reading (written once).
  bool editableHere(RowKey key) {
    final (kind, id) = key;
    return switch (kind) {
      CaseKinds.preferences => id == cases.preferencesId,
      CaseKinds.progress => id == cases.bookId,
      CaseKinds.counters => id == cases.tallyId,
      FeatureKinds.readings => false,
      _ => true,
    };
  }

  /// Changes the row [key] here, through its table's repository: queued,
  /// and sent like a todo.
  Future<void> editHere(RowKey key) => _act(
    'Changing it here',
    () async {
      final (kind, id) = key;
      switch (kind) {
        case CaseKinds.tags:
          final tag = _find(value.tags, id, (t) => t.id);
          await cases.renameTag(
            tag,
            _next(const ['office', 'desk', 'studio'], tag.name),
          );
        case CaseKinds.preferences:
          final preference = _find(value.preferences, id, (p) => p.id);
          await cases.setPreferences(compact: !preference.compact);
        case CaseKinds.progress:
          final progress = _find(value.progress, id, (p) => p.id);
          await cases.setPage(progress.page + 10);
        case CaseKinds.counters:
          await cases.increment();
        case FeatureKinds.labels:
          final label = _find(value.labels, id, (l) => l.id);
          await features.editLabel(
            label,
            colour: _next(Label.colours, label.colour),
          );
        case FeatureKinds.checklists:
          final list = _find(value.checklists, id, (c) => c.checklist.id);
          await features.renameChecklist(
            list.checklist,
            _next(const [
              'Packing',
              'Packing for the trip',
            ], list.checklist.title),
          );
        case FeatureKinds.checklistItems:
          await features.toggleItem(_item(id));
      }
    },
    done: 'Changed here',
    next: 'Send now: the table\'s strategy settles it if it changed elsewhere too.',
  );

  /// The Lab's other device changes the row [key] on the server
  /// (`/simulate/edit`, stamped `LAB`) — another field than [editHere]
  /// where the table has several, so a merge has something to merge.
  Future<void> editElsewhere(RowKey key) => _act(
    'Changing it elsewhere',
    () async {
      final (kind, id) = key;
      final Map<String, Object?> fields;
      switch (kind) {
        case CaseKinds.tags:
          final tag = _find(value.tags, id, (t) => t.id);
          fields = {
            'name': _next(const ['team', 'crew', 'squad'], tag.name),
          };
        case CaseKinds.preferences:
          final preference = _find(value.preferences, id, (p) => p.id);
          fields = {
            'theme': preference.theme == 'dark' ? 'light' : 'dark',
            'notifications': !preference.notifications,
          };
        case CaseKinds.progress:
          final progress = _find(value.progress, id, (p) => p.id);
          fields = {'page': (progress.page + 25).clamp(0, progress.pages)};
        case CaseKinds.counters:
          final server = await actions.fetch(kind, id);
          final counts = slotsOf(server?['counts']);
          fields = {
            'counts': {
              ...counts,
              LabActions.device: (counts[LabActions.device] ?? 0) + 2,
            },
          };
        case FeatureKinds.labels:
          fields = {
            'note':
                'Noted on the Lab\'s device at ${clockTime(DateTime.now())}',
          };
        case FeatureKinds.checklists:
          final list = _find(value.checklists, id, (c) => c.checklist.id);
          fields = {
            'title': _next(const [
              'Weekend away',
              'Holiday',
            ], list.checklist.title),
          };
        case FeatureKinds.checklistItems:
          fields = {'done': !_item(id).done};
        default:
          throw StateError('$kind is not changed elsewhere');
      }
      await actions.editElsewhere(kind, id, fields);
    },
    done: 'The Lab\'s other device changed it on the server',
    next: 'Change it here too and Send now — or Get changes to take theirs.',
  );

  ChecklistItem _item(String id) {
    for (final list in value.checklists) {
      for (final item in list.items) {
        if (item.id == id) return item;
      }
    }
    throw StateError('No checklist item $id on this device');
  }

  static R _find<R>(List<R> rows, String id, String Function(R row) idOf) =>
      rows.firstWhere(
        (row) => idOf(row) == id,
        orElse: () => throw StateError('No row $id on this device'),
      );

  /// The value after [current] in [cycle] — its first when [current] is
  /// none of them.
  static String _next(List<String> cycle, String current) {
    final at = cycle.indexOf(current);
    return cycle[(at + 1) % cycle.length];
  }

  // --- The strategy tables

  /// Makes the conflict cases' records — three tags, this device's
  /// preferences, a book, a tally — and sends them, like the Cases page.
  Future<void> setUpCases() => _act('Setting up the cases', () async {
    for (final name in CasesCubit.tagNames) {
      if (value.tags.every((tag) => tag.id != cases.tagId(name))) {
        await cases.addTag(name, id: cases.tagId(name));
      }
    }
    await cases.ensurePreferences();
    await cases.ensureProgress();
    await cases.ensureCounter();
    await sync.sendNow();
  }, done: 'The conflict tables have their rows, on the server too');

  /// How far this device's clock is off from now on (lastWriteWins).
  void setSkew(Duration skew) {
    cases.clockSkew = skew;
    _emit(value.copyWith(skew: skew));
  }

  // --- Checklists

  /// A checklist with three items, queued: the parent, then its children.
  Future<void> addChecklist() => _act(
    'Adding a checklist',
    () => features.addChecklist('Packing', const [
      'Passport',
      'Charger',
      'Toothbrush',
    ]),
    done: 'A checklist with three items, queued',
    next:
        'Send now, then let the other device rename it and Get changes: '
        'the items stay.',
  );

  /// Deletes the checklist [id] here: queued, soft until the server agrees.
  Future<void> deleteChecklistHere(String id) => _act(
    'Deleting it here',
    () async {
      final list = _find(value.checklists, id, (c) => c.checklist.id);
      await features.deleteChecklist(list.checklist);
    },
    done: 'Deleted here',
    next: 'Send now: the server deletes its items with it.',
  );

  /// The Lab's other device deletes the checklist [id] — and the server its
  /// items with it.
  Future<void> deleteChecklistElsewhere(String id) => _act(
    'Deleting it elsewhere',
    () => actions.deleteElsewhere(FeatureKinds.checklists, id),
    done: 'The Lab\'s other device deleted it, and the server its items',
    next: 'Get changes: the tombstones arrive.',
  );

  /// Brings the deleted checklist [id] back, with its items.
  Future<void> restoreChecklist(String id) => _act(
    'Restoring it',
    () async {
      final list = _find(value.checklists, id, (c) => c.checklist.id);
      await features.restoreChecklist(list.checklist);
    },
    done: 'Restored here, with its items',
    next: 'Send now: the server takes them over their tombstones.',
  );

  /// The server forgets its tombstones of the checklists and their items:
  /// a device that has not pulled them yet never will.
  Future<void> purgeServerTombstones() => _act(
    'Purging the tombstones',
    () async {
      await actions.purgeTombstones(kind: FeatureKinds.checklists);
      await actions.purgeTombstones(kind: FeatureKinds.checklistItems);
    },
    done: 'The server forgot the deleted checklists and items',
    next:
        'Get changes brings nothing of them now: a deleted row stays here '
        'until a full resync that clears the tables.',
  );

  /// A full resync that clears every synced table first — what removes a
  /// row whose delete this device can no longer learn of. What is queued is
  /// sent first.
  Future<void> fullResyncClearing() =>
      _quietly(() => sync.fullResync(clearData: true));

  // --- Readings

  /// [readingsPerPress] readings, queued — [withRefusals] makes two of them
  /// a value the server refuses.
  Future<void> addReadings({bool withRefusals = false}) => _act(
    'Adding readings',
    () => features.addReadings(
      readingsPerPress,
      // Among the newest, which the page shows.
      outOfRange: withRefusals ? const {12, 17} : const {},
    ),
    done: withRefusals
        ? '$readingsPerPress readings queued, two of them out of range'
        : '$readingsPerPress readings queued',
    next: 'Send them: one request carries them all.',
  );

  /// Sends the queued readings in batches, and says what it took.
  Future<void> sendReadings() async {
    if (isClosed || value.busy) return;
    _emit(value.copyWith(busy: true));
    Message message;
    ReadingsSend? send;
    try {
      send = await readingsSync.send();
      message = readingsMessage(send);
    } on Object catch (error) {
      message = LabFailedMessage('Sending the readings', error);
    }
    _emit(value.copyWith(busy: false, lastSend: send).withMessage(message));
  }

  /// What a send of the readings says: sent; sent in part, the rest
  /// refused — by the server, one reading at a time, which is no failure of
  /// the send (QA round 3's N11: "did not work — HTTP error 400" for 20 of
  /// 22 delivered); or failed, with why.
  static Message readingsMessage(ReadingsSend send) {
    final refused = send.rejected.length;
    if (refused > 0) {
      final total = send.sent + refused;
      return LabPartlyMessage(
        '${send.sent} of $total ${total == 1 ? 'reading' : 'readings'} sent '
        '— $refused refused',
        detail: send.summary,
      );
    }
    final error = send.error;
    return error == null
        ? LabDoneMessage('Readings sent', next: send.summary)
        : LabFailedMessage('Sending the readings', error);
  }

  /// The server answers the next write of the readings with `429` and
  /// `Retry-After: 2`.
  Future<void> throttleReadings() => _act(
    'Arming the throttle',
    () => actions.throttleWrites(kind: FeatureKinds.readings),
    done:
        'Armed: the next send of the readings is answered 429, Retry-After 2 s',
    next: 'Send them, and watch their chips wait.',
  );

  // --- Labels

  /// A label, queued.
  Future<void> addLabel() => _act('Adding a label', () async {
    final names = {for (final label in value.labels) label.name};
    final name = const ['Home', 'Work', 'Errands', 'Garden'].firstWhere(
      (name) => !names.contains(name),
      orElse: () => 'Label ${names.length + 1}',
    );
    await features.addLabel(
      name,
      colour: Label.colours[names.length % Label.colours.length],
    );
  }, done: 'A label, queued');

  /// Asks — a dialog route naming every edit that goes — and gives up on
  /// the label edits that waited unsent for a minute or more.
  Future<void> giveUpOldLabelEdits(Future<int?> Function() ask) async {
    if (isClosed || value.busy) return;
    final gone = await ask() ?? 0;
    if (gone == 0) return;
    _emit(
      value.withMessage(
        LabDoneMessage(
          gone == 1 ? 'One label edit given up' : '$gone label edits given up',
          next: 'The labels keep them here; the server never gets them.',
        ),
      ),
    );
  }

  // --- Sending

  /// Sends what is queued: a conflict happens here.
  Future<void> sendNow() => _quietly(sync.sendNow);

  /// Pulls what changed.
  Future<void> getChanges() => _quietly(sync.getChanges);

  /// The page showed the message.
  void clearMessage() {
    if (!isClosed && value.message != null) emit(value.withMessage(null));
  }

  Future<void> _quietly(Future<Object?> Function() run) async {
    if (isClosed || value.busy) return;
    _emit(value.copyWith(busy: true));
    try {
      await run();
    } on Object {
      // The run said how it failed, in the sync's message.
    }
    _emit(value.copyWith(busy: false));
  }

  Future<void> _act(
    String what,
    Future<void> Function() action, {
    required String done,
    String next = '',
  }) async {
    if (isClosed || value.busy) return;
    _emit(value.copyWith(busy: true));
    Message message;
    try {
      await action();
      message = LabDoneMessage(done, next: next);
    } on Object catch (error) {
      message = LabFailedMessage(what, error);
    }
    _emit(value.copyWith(busy: false).withMessage(message));
  }

  void _emit(TablesState state) {
    if (!isClosed) emit(state);
  }

  @override
  Future<void> close() async {
    if (isClosed) return;
    for (final subscription in _subscriptions) {
      unawaited(subscription.cancel());
    }
    _stopFollowingRuns();
    readingsSync.wire.removeListener(_wireChanged);
    await super.close();
    // A send under way finishes before its client goes.
    await readingsSync.idle.timeout(
      const Duration(seconds: 5),
      onTimeout: () {},
    );
    readingsSync.dispose();
    _ownedClient?.close();
  }
}
