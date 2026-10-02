import 'package:demo_backend/api/cases_api.dart' show validateCaseRecord;
import 'package:demo_backend/models/case_record.dart';
import 'package:demo_backend/models/note.dart';
import 'package:demo_backend/models/sync_record.dart';
import 'package:demo_backend/models/todo.dart';
import 'package:demo_backend/repositories/attachment_store.dart';
import 'package:demo_backend/repositories/case_record_repository.dart';
import 'package:demo_backend/repositories/note_repository.dart';
import 'package:demo_backend/repositories/sync_repository.dart';
import 'package:demo_backend/repositories/todo_repository.dart';
import 'package:demo_backend/services/delay_target.dart';
import 'package:demo_backend/utils/server_clock.dart';

// Whoever arms a simulation needs to name its scope, so the target comes
// along with this service instead of being a second import everywhere.
export 'package:demo_backend/services/delay_target.dart';

/// Service for simulating what a real server does to a client's data:
/// other devices editing the same records, outages, slow links and the
/// awkward responses a proxy can produce.
///
/// Each simulation is *armed* for a number of requests and then consumed, so
/// a demo can set one up and watch exactly one sync run hit it.
///
/// Every armed simulation belongs to the user who armed it: only that user's
/// requests consume it, [armedFor] lists it, and disarming it (a count of 0)
/// or [resetUser] touches nobody else's. Two people trying the lab on one
/// demo backend — or a person and the automated scenarios, each run of which
/// is a user of its own — never use up or clear each other's experiments.
///
/// The "another device" hooks act on a record they are pointed at by id; a
/// `user` narrows them to that user's records, so a record of anybody else
/// is not found — the same answer the sync API gives.
class SimulationService {
  /// [cases] are the conflict-strategy cases' records; without them, a set
  /// of its own (the tests of the other hooks do not need them).
  SimulationService(
    this._todos,
    this._notes,
    this._attachments, [
    CaseRecords? cases,
  ]) : _cases = cases ?? CaseRecords();

  /// The `device_id` a change of the server's own is stamped with — a job,
  /// or a hook that was not told which device it pretends to be.
  static const serverDevice = 'SERVER';

  final TodoRepository _todos;
  final NoteRepository _notes;
  final AttachmentStore _attachments;
  final CaseRecords _cases;

  /// The most records [seedCaseRecords] writes at once.
  static const maxSeed = 2000;

  /// What each user has armed, by user id.
  final Map<String, _Armed> _armed = {};

  _Armed _of(String user) => _armed.putIfAbsent(user, _Armed.new);

  /// What [user] has armed and not used up, by the name of the hook that
  /// arms each — `delay`, `fail_writes`, … — with what is left of it, in the
  /// shape of the body that arms it. What `GET /simulate/state` answers.
  Map<String, Map<String, Object?>> armedFor(String user) =>
      _armed[user]?.toJson() ?? const {};

  /// Disarms everything [user] armed. Part of `POST /reset`.
  void resetUser(String user) => _armed.remove(user);

  /// Makes [user]'s next [count] live feed handshakes be refused as a token
  /// the server does not know is refused — `/ws`'s closed at once with
  /// `4401`, a socket.io CONNECT on `/socket_io/` answered with its
  /// CONNECT_ERROR — while the token stays good for everything else: the REST
  /// API answers as always. One count for both feeds: each handshake uses up
  /// one, whichever feed it is.
  ///
  /// What a server does to a live feed whose sign-in it forgot, without
  /// any request of the sync in between to notice it first and sign in
  /// again (QA round 3's N12: the Lab's own state request, a REST call,
  /// renewed the token before the feed could be refused). The client has to
  /// read the close code, sign in again and reconnect at once. `count: 0`
  /// disarms it.
  void refuseNextFeeds({required String user, int count = 1}) =>
      _of(user).refusedFeeds = count;

  /// Whether [user]'s current live feed handshake — a `/ws` upgrade, a
  /// socket.io CONNECT — must be refused, using up one slot.
  bool takeFeedRefusal({required String user}) {
    final armed = _armed[user];
    if (armed == null || armed.refusedFeeds <= 0) return false;
    armed.refusedFeeds--;
    return true;
  }

  /// Makes [user]'s next [count] requests to [target] respond only after
  /// [delay].
  ///
  /// Simulates a stalled connection (captive portal, overloaded server) so
  /// clients can demonstrate their request timeout handling. [target] says
  /// whether that connection stalls the sync API or the attachment
  /// downloads — never both, so one scenario cannot use up the other's slots.
  /// `count: 0` disarms it.
  void delayNextRequests(
    Duration delay, {
    required String user,
    int count = 1,
    DelayTarget target = DelayTarget.api,
  }) {
    _of(user)
      ..delay = delay
      ..delayedRequests = count
      ..delayTarget = target;
  }

  /// Returns the delay to apply to [user]'s current request to [target] and
  /// consumes one slot. A delay armed for the other target is left alone.
  Duration takeDelay(DelayTarget target, {required String user}) {
    final armed = _armed[user];
    if (armed == null ||
        armed.delayedRequests <= 0 ||
        armed.delayTarget != target) {
      return Duration.zero;
    }
    armed.delayedRequests--;
    return armed.delay;
  }

  /// Makes [user]'s next [count] attachment downloads fail with [status].
  ///
  /// The note keeps syncing normally while the text behind it cannot be
  /// fetched: exactly the situation a client that indexes remote content has
  /// to retry its way out of. Only `GET /attachments/{id}` consumes these
  /// slots, and it consumes nobody else's. `count: 0` disarms it.
  void failNextAttachments({
    required String user,
    required int status,
    int count = 1,
  }) {
    _of(user)
      ..attachmentFailureStatus = status
      ..failingAttachments = count;
  }

  /// The status [user]'s current attachment download must fail with, or
  /// `null`.
  int? takeAttachmentFailure({required String user}) {
    final armed = _armed[user];
    if (armed == null || armed.failingAttachments <= 0) return null;
    armed.failingAttachments--;
    return armed.attachmentFailureStatus;
  }

  /// Makes [user]'s next [count] writes answer `409` with an error body
  /// instead of the current record.
  ///
  /// This is what a proxy, an API gateway or a framework's default error
  /// handler puts in front of a real backend: a conflict status that does
  /// not carry the row the client would need to resolve it.
  void answerNextWritesWithBareConflict({
    required String user,
    int count = 1,
  }) => _of(user).bareConflicts = count;

  /// Whether [user]'s current write must be answered with a bare `409`.
  bool takeBareConflict({required String user}) {
    final armed = _armed[user];
    if (armed == null || armed.bareConflicts <= 0) return false;
    armed.bareConflicts--;
    return true;
  }

  /// Makes [user]'s next [count] writes fail with [status] (a `401` for an
  /// expired token, a `503` for an outage) without applying them.
  ///
  /// With [entityId] only writes to that one record fail. That is how a
  /// single poisoned item is demonstrated: it burns through the client's
  /// retry budget and ends up stuck, while every other record keeps syncing.
  /// `count: 0` disarms it.
  void failNextWrites({
    required String user,
    required int status,
    int count = 1,
    String? entityId,
  }) {
    _of(user)
      ..writeFailureStatus = status
      ..failingWrites = count
      ..failingEntityId = entityId;
  }

  /// The status [user]'s current write to [entityId] must fail with, or
  /// `null`.
  ///
  /// A scoped failure is only consumed by the record it names, so the slots
  /// are not eaten by unrelated traffic.
  int? takeWriteFailure({required String user, String? entityId}) {
    final armed = _armed[user];
    if (armed == null || armed.failingWrites <= 0) return null;
    final only = armed.failingEntityId;
    if (only != null && only != entityId) return null;
    armed.failingWrites--;
    return armed.writeFailureStatus;
  }

  /// Makes [user]'s next [count] list requests return an empty page that
  /// still names a next page.
  ///
  /// Servers that filter rows after paginating (row-level permissions, a
  /// DynamoDB `FilterExpression`) legitimately produce such pages. With
  /// [kind] only `GET /todos` or only `GET /notes` is affected, so the
  /// experiment is not consumed by whichever pull happens to run first.
  void answerNextListsWithEmptyPage({
    required String user,
    int count = 1,
    String? kind,
  }) {
    _of(user)
      ..emptyPages = count
      ..emptyPageKind = kind;
  }

  /// Whether [user]'s current list request for [kind] must return an empty
  /// page.
  bool takeEmptyPage({required String user, String? kind}) {
    final armed = _armed[user];
    if (armed == null || armed.emptyPages <= 0) return false;
    final only = armed.emptyPageKind;
    if (only != null && only != kind) return false;
    armed.emptyPages--;
    return true;
  }

  /// Makes [user]'s next [count] non-empty list responses (of [kind], or of
  /// any kind) carry one record the client cannot read: its required fields
  /// are `null`.
  ///
  /// One such row — a bad migration, a field another client wrote with the
  /// wrong type — is all it takes to find out whether a client skips it or
  /// stops syncing that kind for good.
  void poisonNextLists({required String user, int count = 1, String? kind}) {
    _of(user)
      ..poisonedLists = count
      ..poisonedListKind = kind;
  }

  /// Whether [user]'s current list response of [kind] must carry a poisoned
  /// record.
  bool takePoisonedList(String kind, {required String user}) {
    final armed = _armed[user];
    if (armed == null || armed.poisonedLists <= 0) return false;
    final only = armed.poisonedListKind;
    if (only != null && only != kind) return false;
    armed.poisonedLists--;
    return true;
  }

  /// Makes the next [count] conflict answers (`409`) to [user] about
  /// [entityId] carry a `current` record the client cannot read: its fields
  /// are `null`.
  ///
  /// The push-side twin of [poisonNextLists]: does one conflict the client
  /// cannot resolve fail its whole sync, or only that one operation?
  void poisonNextConflicts({
    required String user,
    required String entityId,
    int count = 1,
  }) {
    _of(user)
      ..poisonedConflicts = count
      ..poisonedConflictId = entityId;
  }

  /// Whether the current `409` to [user] about [entityId] must carry a
  /// poisoned record.
  bool takePoisonedConflict(String entityId, {required String user}) {
    final armed = _armed[user];
    if (armed == null ||
        armed.poisonedConflicts <= 0 ||
        armed.poisonedConflictId != entityId) {
      return false;
    }
    armed.poisonedConflicts--;
    return true;
  }

  /// Lets [user]'s next [after] list requests through, then fails the next
  /// [count] with [status]: a connection that drops in the middle of a long
  /// download.
  ///
  /// With [kind] only the list requests of that kind count and fail — a
  /// sync pulls every kind at once, and the cut must land on the kind's own
  /// next page, not on whichever request happens to come second. A [count]
  /// at least the client's attempts per request (its transport retries a
  /// `503` by itself) fails the pull instead of being retried away.
  void failListsAfter({
    required String user,
    required int after,
    int count = 1,
    int status = 503,
    String? kind,
  }) {
    _of(user)
      ..listsBeforeFailing = after
      ..failingLists = count
      ..listFailureStatus = status
      ..failingListKind = kind;
  }

  /// The status [user]'s current list request of [kind] must fail with, or
  /// `null`. A request of another kind than the armed one is let through
  /// and not counted.
  int? takeListFailure({required String user, String? kind}) {
    final armed = _armed[user];
    if (armed == null || armed.failingLists <= 0) return null;
    final only = armed.failingListKind;
    if (only != null && only != kind) return null;
    if (armed.listsBeforeFailing > 0) {
      armed.listsBeforeFailing--;
      return null;
    }
    armed.failingLists--;
    return armed.listFailureStatus;
  }

  /// The live record [id] of [records], or `null` when there is none, it
  /// is a tombstone, or it is not [user]'s (when [user] is given).
  static T? _live<T extends SyncRecord>(
    SyncRepository<T> records,
    String id,
    String? user,
  ) {
    final current = user == null
        ? records.get(id)
        : records.find(id, userId: user);
    return current == null || current.deletedAt != null ? null : current;
  }

  /// Adds a reminder to a todo's description.
  ///
  /// Simulates a server-side process that adds a reminder notice.
  /// Returns the updated todo or null if not found (or not [user]'s).
  Todo? addReminder(
    String id,
    String reminderText, {
    String? user,
    String? device,
  }) {
    final current = _live(_todos, id, user);
    if (current == null) return null;

    final now = serverNow();
    final newDescription = current.description != null
        ? '${current.description}\n\n📋 Reminder: $reminderText'
        : '📋 Reminder: $reminderText';

    final updated = current.copyWith(
      description: newDescription,
      updatedAt: now,
      deviceId: device ?? serverDevice,
    );

    final result = _todos.update(id, updated, forceUpdate: true);
    if (result is OperationSuccess<Todo>) {
      return result.record;
    }
    return null;
  }

  /// Auto-completes [user]'s overdue todos.
  ///
  /// Simulates a server-side cron job that marks overdue incomplete todos.
  /// Returns list of todos that were auto-completed.
  List<Todo> autoCompleteOverdue({required String user, String? device}) {
    final now = serverNow();
    final completed = <Todo>[];

    final allTodos = _todos.list(userId: user, limit: 1000);
    for (final todo in allTodos) {
      if (!todo.completed &&
          todo.dueDate != null &&
          todo.dueDate!.isBefore(now)) {
        final updated = todo.copyWith(
          completed: true,
          description: todo.description != null
              ? '${todo.description}\n\n⏰ Auto-completed (overdue)'
              : '⏰ Auto-completed (overdue)',
          updatedAt: now,
          deviceId: device ?? serverDevice,
        );

        final result = _todos.update(todo.id, updated, forceUpdate: true);
        if (result is OperationSuccess<Todo> && result.record != null) {
          completed.add(result.record!);
        }
      }
    }

    return completed;
  }

  /// Changes a todo's priority.
  ///
  /// Simulates a server-side priority adjustment.
  /// Returns the updated todo or null if not found (or not [user]'s).
  Todo? changePriority(
    String id,
    int newPriority, {
    String? user,
    String? device,
  }) {
    final current = _live(_todos, id, user);
    if (current == null) return null;

    final now = serverNow();
    final updated = current.copyWith(
      priority: newPriority,
      updatedAt: now,
      deviceId: device ?? serverDevice,
    );

    final result = _todos.update(id, updated, forceUpdate: true);
    if (result is OperationSuccess<Todo>) {
      return result.record;
    }
    return null;
  }

  /// Edits a note as if another device had done it.
  ///
  /// The counterpart of [addReminder]/[changePriority] for the second kind.
  /// Leaves out fields the caller did not name, so `{"id": …, "body": …}`
  /// changes only the body — which is what makes the automatic field-level
  /// merge of the notes strategy visible.
  /// Returns the updated note or null if not found (or not [user]'s).
  Note? editNote(
    String id, {
    String? title,
    String? body,
    String? user,
    String? device,
  }) {
    final current = _live(_notes, id, user);
    if (current == null) return null;

    final updated = current.copyWith(
      title: title,
      body: body,
      updatedAt: serverNow(),
      deviceId: device ?? serverDevice,
    );

    final result = _notes.update(id, updated, forceUpdate: true);
    if (result is OperationSuccess<Note>) {
      return result.record;
    }
    return null;
  }

  /// Another device changes [fields] of the record [id] of a case [kind] —
  /// only those: the others keep what the record has. Stamped with the
  /// [device] it says it is, else as the server's own change. Throws an
  /// `InvalidRecord` when the result is not a record its clients can
  /// store. Returns the record, or `null` when there is none (or it is not
  /// [user]'s, or a tombstone).
  CaseRecord? editCaseRecord(
    String kind,
    String id,
    Map<String, dynamic> fields, {
    String? user,
    String? device,
  }) {
    final records = _cases[kind];
    if (records == null) return null;
    final current = _live(records, id, user);
    if (current == null) return null;
    final changed = {
      ...current.fields,
      for (final MapEntry(:key, :value) in fields.entries)
        if (!CaseRecord.serverFields.contains(key)) key: value,
    };
    validateCaseRecord(kind, changed);
    final result = records.update(
      id,
      current.copyWith(
        fields: changed,
        updatedAt: serverNow(),
        deviceId: device ?? serverDevice,
      ),
      forceUpdate: true,
    );
    return result is OperationSuccess<CaseRecord> ? result.record : null;
  }

  /// Another device writes [count] records of a case [kind] at once — ids
  /// `{prefix}-1` to `{prefix}-{count}`, each named after its number —
  /// over [fields]: a pull of many pages, and a burst of `/ws` frames.
  /// Returns what it wrote; `null` for a kind that is not a case's.
  List<CaseRecord>? seedCaseRecords(
    String kind,
    int count, {
    required String user,
    String prefix = 'seed',
    Map<String, dynamic> fields = const {},
    String? device,
  }) {
    final records = _cases[kind];
    if (records == null) return null;
    final named = switch (kind) {
      'progress' || 'checklists' || 'checklist_items' => 'title',
      'readings' => 'sensor',
      _ => 'name',
    };
    final written = <CaseRecord>[];
    // One version for all of them, as one commit: they are written at once,
    // and nothing pages between them.
    final at = records.nextVersion();
    for (var i = 1; i <= count; i++) {
      final record = CaseRecord(
        id: '$prefix-$i',
        userId: user,
        fields: {
          ...fields,
          named: '${fields[named] ?? prefix} $i',
          if (kind == 'counters') 'counts': fields['counts'] ?? const {},
          // A checklist's items are numbered in it; a reading is a number.
          if (kind == 'checklist_items') 'position': i,
          if (kind == 'readings') 'value': fields['value'] ?? i,
        },
        updatedAt: at,
        deviceId: device ?? serverDevice,
      );
      validateCaseRecord(kind, record.fields);
      if (records.create(record) case OperationSuccess<CaseRecord>(
        :final record?,
      )) {
        written.add(record);
      }
    }
    return written;
  }

  /// Attaches [text] to a note as if another device had uploaded it, and
  /// points the note's `attachment_url` at [url].
  ///
  /// Only the address ends up in the record; the text stays behind
  /// `GET /attachments/{id}`. A client therefore learns *that* there is a
  /// document at its next pull and has to fetch it separately — late, or
  /// after a few failures, or not at all.
  ///
  /// The note gets a fresh `updated_at` so the pull actually carries it.
  /// Returns the updated note, or null if not found (or not [user]'s).
  Note? attachToNote(
    String id, {
    required String text,
    required Uri url,
    String? user,
    String? device,
  }) {
    final current = _live(_notes, id, user);
    if (current == null) return null;

    _attachments.put(id, text);
    final updated = current.copyWith(
      attachmentUrl: url.toString(),
      updatedAt: serverNow(),
      deviceId: device ?? serverDevice,
    );

    final result = _notes.update(id, updated, forceUpdate: true);
    if (result is OperationSuccess<Note>) {
      return result.record;
    }
    return null;
  }

  /// Forgets [user]'s tombstones of [kind] — of every kind when `null` —
  /// the way a server that keeps deletes only for a while does; how many,
  /// by kind, for the kinds that had any. `null` for a kind this server
  /// does not have.
  Map<String, int>? purgeTombstones({required String user, String? kind}) {
    final repositories = <String, SyncRepository<SyncRecord>>{
      'todos': _todos,
      'notes': _notes,
      for (final name in caseKinds) name: _cases[name]!,
    };
    if (kind != null && !repositories.containsKey(kind)) return null;
    return {
      for (final MapEntry(key: name, value: records) in repositories.entries)
        if (kind == null || kind == name)
          if (records.purgeTombstones(userId: user) case final count
              when count > 0)
            name: count,
    };
  }

  /// Makes [user]'s next [count] write requests — to [kind] only, when it
  /// is given, a `POST /batch` that carries an operation of it included —
  /// answer `429 Too Many Requests` with `Retry-After: [retryAfter]`
  /// seconds, without applying them: a server that asks the client to slow
  /// down and says for how long. `count: 0` disarms it.
  void throttleNextWrites({
    required String user,
    required int retryAfter,
    int count = 1,
    String? kind,
  }) {
    _of(user)
      ..throttledWrites = count
      ..throttleSeconds = retryAfter
      ..throttledKind = kind;
  }

  /// The `Retry-After` in seconds that [user]'s current write of [kinds]
  /// must be refused with, or `null`. A throttle armed for another kind is
  /// left alone.
  int? takeThrottle({required String user, required Set<String> kinds}) {
    final armed = _armed[user];
    if (armed == null || armed.throttledWrites <= 0) return null;
    final only = armed.throttledKind;
    if (only != null && !kinds.contains(only)) return null;
    armed.throttledWrites--;
    return armed.throttleSeconds;
  }
}

/// What one user has armed. A slot whose count is 0 is not armed.
final class _Armed {
  Duration delay = Duration.zero;
  int delayedRequests = 0;
  DelayTarget delayTarget = DelayTarget.api;

  int failingAttachments = 0;
  int attachmentFailureStatus = 503;

  int bareConflicts = 0;

  int failingWrites = 0;
  int writeFailureStatus = 503;
  String? failingEntityId;

  int emptyPages = 0;
  String? emptyPageKind;

  int poisonedLists = 0;
  String? poisonedListKind;

  int poisonedConflicts = 0;
  String? poisonedConflictId;

  int failingLists = 0;
  int listsBeforeFailing = 0;
  int listFailureStatus = 503;
  String? failingListKind;

  int throttledWrites = 0;
  int throttleSeconds = 2;
  String? throttledKind;

  int refusedFeeds = 0;

  /// The armed slots, each under the name of its hook and in the shape of
  /// the body that arms it — so what was posted is what comes back, minus
  /// what was used up.
  Map<String, Map<String, Object?>> toJson() => {
    if (delayedRequests > 0)
      'delay': {
        'milliseconds': delay.inMilliseconds,
        'requests': delayedRequests,
        'target': delayTarget.name,
      },
    if (failingWrites > 0)
      'fail_writes': {
        'status': writeFailureStatus,
        'requests': failingWrites,
        'id': ?failingEntityId,
      },
    if (bareConflicts > 0) 'bare_conflict': {'requests': bareConflicts},
    if (emptyPages > 0)
      'empty_page': {'pages': emptyPages, 'kind': ?emptyPageKind},
    if (poisonedLists > 0)
      'poison_row': {'lists': poisonedLists, 'kind': ?poisonedListKind},
    if (poisonedConflicts > 0)
      'poison_conflict': {
        'id': poisonedConflictId,
        'requests': poisonedConflicts,
      },
    if (failingLists > 0)
      'fail_lists': {
        'after': listsBeforeFailing,
        'requests': failingLists,
        'status': listFailureStatus,
        'kind': ?failingListKind,
      },
    if (failingAttachments > 0)
      'fail_attachments': {
        'requests': failingAttachments,
        'status': attachmentFailureStatus,
      },
    if (throttledWrites > 0)
      'throttle': {
        'requests': throttledWrites,
        'retryAfter': throttleSeconds,
        'kind': ?throttledKind,
      },
    if (refusedFeeds > 0) 'refuse_feed': {'handshakes': refusedFeeds},
  };
}
