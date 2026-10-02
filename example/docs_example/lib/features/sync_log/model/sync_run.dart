import 'package:flutter/foundation.dart' show immutable, listEquals, setEquals;
import 'package:offline_first_sync_drift/offline_first_sync_drift.dart';

/// One run of the sync as the sync log keeps it: what started it, what it
/// synced, what it sent and received — one [SyncRunOperation] per record it
/// touched — and how it ended.
///
/// A run is what the reader started or saw start — a "Sync", an automatic
/// sync, a live update — which the engine runs as one run per kind
/// (`SyncRunStarted`, one `runId` each) started together; a full resync is
/// one run of every kind. The log groups the engine's runs that start
/// together with the same trigger into one of these.
@immutable
final class SyncRun {
  const new({
    required this.id,
    required this.trigger,
    required this.kinds,
    required this.push,
    required this.pull,
    required this.startedAt,
    required this.device,
    this.what,
    this.fullResync,
    this.endedAt,
    this.counts = SyncRunCounts.zero,
    this.error,
    this.operations = const [],
    this.omitted = 0,
    this.pages = const [],
    this.notes = const [],
  });

  /// A UUID v7: `/app/sync-log/<id>`.
  final String id;

  /// What started it, as the engine says (`SyncTrigger`).
  final SyncTrigger trigger;

  /// What the sync called the run it asked for — `Pull at start`, `Get
  /// changes`, `Live updates connected` (`SyncService`'s run names) —
  /// when it asked for it; `null` for a run the engine started by itself,
  /// and for a run kept from before this was known. Two runs of one
  /// trigger can be different things: the pull at start and "Get changes"
  /// are both `manual`.
  final String? what;

  /// What it synced.
  final Set<String> kinds;

  /// Whether it sent what was queued, and whether it pulled.
  final bool push;
  final bool pull;

  /// Why it was a full resync; `null` for an incremental run.
  final FullResyncReason? fullResync;

  final DateTime startedAt;

  /// When it ended; `null` while it runs.
  final DateTime? endedAt;

  /// This device, when the run ran — the side "yours" is on.
  final String device;

  final SyncRunCounts counts;

  /// Why it failed, in words; `null` when it did not.
  final String? error;

  /// Every record it touched, in the order it touched them — at most
  /// `SyncRunLog.maxOperations`.
  final List<SyncRunOperation> operations;

  /// How many more records it touched than [operations] holds.
  final int omitted;

  /// The pages it pulled, in order.
  final List<SyncRunPage> pages;

  /// What the sync log's lines said while it ran, in words.
  final List<String> notes;

  bool get running => endedAt == null;

  bool get failed => error != null;

  /// How long it took; `null` while it runs.
  Duration? get took => endedAt?.difference(startedAt);

  SyncRun copyWith({
    FullResyncReason? fullResync,
    DateTime? endedAt,
    SyncRunCounts? counts,
    String? error,
    List<SyncRunOperation>? operations,
    int? omitted,
    List<SyncRunPage>? pages,
    List<String>? notes,
    Set<String>? kinds,
    bool? push,
    bool? pull,
  }) => SyncRun(
    id: id,
    trigger: trigger,
    what: what,
    kinds: kinds ?? this.kinds,
    push: push ?? this.push,
    pull: pull ?? this.pull,
    startedAt: startedAt,
    device: device,
    fullResync: fullResync ?? this.fullResync,
    endedAt: endedAt ?? this.endedAt,
    counts: counts ?? this.counts,
    error: error ?? this.error,
    operations: operations ?? this.operations,
    omitted: omitted ?? this.omitted,
    pages: pages ?? this.pages,
    notes: notes ?? this.notes,
  );

  /// The run as the `sync_log` table keeps it.
  Map<String, Object?> toJson() => {
    'v': 1,
    'id': id,
    'trigger': trigger.name,
    'what': ?what,
    'kinds': kinds.toList(),
    'push': push,
    'pull': pull,
    'fullResync': fullResync?.name,
    'startedAt': startedAt.toUtc().toIso8601String(),
    'endedAt': endedAt?.toUtc().toIso8601String(),
    'device': device,
    'counts': counts.toJson(),
    'error': error,
    'operations': [for (final op in operations) op.toJson()],
    'omitted': omitted,
    'pages': [for (final page in pages) page.toJson()],
    'notes': notes,
  };

  /// What [toJson] wrote.
  factory fromJson(Map<String, Object?> json) => SyncRun(
    id: json['id']! as String,
    trigger:
        SyncTrigger.values.asNameMap()[json['trigger']] ?? SyncTrigger.manual,
    what: json['what'] as String?,
    kinds: {...(json['kinds'] as List? ?? const []).cast<String>()},
    push: json['push'] as bool? ?? false,
    pull: json['pull'] as bool? ?? false,
    fullResync: FullResyncReason.values.asNameMap()[json['fullResync']],
    startedAt: DateTime.parse(json['startedAt']! as String),
    endedAt: _date(json['endedAt']),
    device: json['device'] as String? ?? '',
    counts: SyncRunCounts.fromJson(
      (json['counts'] as Map?)?.cast<String, Object?>() ?? const {},
    ),
    error: json['error'] as String?,
    operations: [
      for (final op in (json['operations'] as List? ?? const []))
        SyncRunOperation.fromJson((op as Map).cast<String, Object?>()),
    ],
    omitted: json['omitted'] as int? ?? 0,
    pages: [
      for (final page in (json['pages'] as List? ?? const []))
        SyncRunPage.fromJson((page as Map).cast<String, Object?>()),
    ],
    notes: (json['notes'] as List? ?? const []).cast<String>(),
  );

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is SyncRun &&
          other.id == id &&
          other.trigger == trigger &&
          other.what == what &&
          setEquals(other.kinds, kinds) &&
          other.push == push &&
          other.pull == pull &&
          other.fullResync == fullResync &&
          other.startedAt == startedAt &&
          other.endedAt == endedAt &&
          other.device == device &&
          other.counts == counts &&
          other.error == error &&
          listEquals(other.operations, operations) &&
          other.omitted == omitted &&
          listEquals(other.pages, pages) &&
          listEquals(other.notes, notes);

  @override
  int get hashCode => Object.hash(
    id,
    trigger,
    what,
    Object.hashAllUnordered(kinds),
    push,
    pull,
    fullResync,
    startedAt,
    endedAt,
    device,
    counts,
    error,
    Object.hashAll(operations),
    omitted,
    Object.hashAll(pages),
    Object.hashAll(notes),
  );

  @override
  String toString() => 'SyncRun($id, ${trigger.name}, $kinds, $counts)';
}

/// What a run moved: the engine's `SyncStats` of its runs added up, and the
/// rows it could not store.
@immutable
final class SyncRunCounts {
  const new({
    this.sent = 0,
    this.received = 0,
    this.deletions = 0,
    this.conflicts = 0,
    this.resolved = 0,
    this.errors = 0,
    this.skipped = 0,
    this.alreadyGone = 0,
    this.echoes = 0,
    this.readAgain = 0,
  });

  static const zero = SyncRunCounts();

  final int sent;

  /// Every row the run's pulls read — [news], [echoes] and [readAgain].
  final int received;

  /// How many of [received] were tombstones.
  final int deletions;
  final int conflicts;
  final int resolved;
  final int errors;

  /// Pulled rows the app could not read or this device could not store:
  /// skipped. Since core 0.3 each one is an error of the run too
  /// (`SyncStats.errors`), so [errors] counts them as well.
  final int skipped;

  /// Pulled tombstones of rows that were not on this device, or were
  /// deleted here already: no delete that arrived — a full resync reads
  /// them again, a new device's first pull reads every one (QA 2026-09-28
  /// F9). Not among [deletions].
  final int alreadyGone;

  /// Pulled rows that were this device's own changes coming back: the
  /// wake of this device's own write pulls nothing, so the kind's next
  /// pull reads them again (QA round 4, N29). Among [received], not news.
  final int echoes;

  /// Pulled rows of another device that were here already, as the server
  /// has them: read again, and nothing changed — a full resync's, a
  /// catch-up's after a conflict settled with the server's version (QA
  /// round 5, CT-2: "5 received" of five tags that were here). What the
  /// run's records tell "Already as the server has it". Among [received],
  /// not news.
  final int readAgain;

  /// What the run received from elsewhere and changed here: [received] but
  /// this device's own changes back and the rows read again.
  int get news {
    final news = received - echoes - readAgain;
    return news < 0 ? 0 : news;
  }

  SyncRunCounts copyWith({
    int? sent,
    int? received,
    int? deletions,
    int? conflicts,
    int? resolved,
    int? errors,
    int? skipped,
    int? alreadyGone,
    int? echoes,
    int? readAgain,
  }) => SyncRunCounts(
    sent: sent ?? this.sent,
    received: received ?? this.received,
    deletions: deletions ?? this.deletions,
    conflicts: conflicts ?? this.conflicts,
    resolved: resolved ?? this.resolved,
    errors: errors ?? this.errors,
    skipped: skipped ?? this.skipped,
    alreadyGone: alreadyGone ?? this.alreadyGone,
    echoes: echoes ?? this.echoes,
    readAgain: readAgain ?? this.readAgain,
  );

  /// These and [stats], added.
  SyncRunCounts plus(SyncStats stats) => copyWith(
    sent: sent + stats.pushed,
    received: received + stats.pulled,
    conflicts: conflicts + stats.conflicts,
    resolved: resolved + stats.conflictsResolved,
    errors: errors + stats.errors,
  );

  Map<String, Object?> toJson() => {
    'sent': sent,
    'received': received,
    'deletions': deletions,
    'conflicts': conflicts,
    'resolved': resolved,
    'errors': errors,
    'skipped': skipped,
    if (alreadyGone > 0) 'alreadyGone': alreadyGone,
    if (echoes > 0) 'echoes': echoes,
    if (readAgain > 0) 'readAgain': readAgain,
  };

  factory fromJson(Map<String, Object?> json) => SyncRunCounts(
    sent: json['sent'] as int? ?? 0,
    received: json['received'] as int? ?? 0,
    deletions: json['deletions'] as int? ?? 0,
    conflicts: json['conflicts'] as int? ?? 0,
    resolved: json['resolved'] as int? ?? 0,
    errors: json['errors'] as int? ?? 0,
    skipped: json['skipped'] as int? ?? 0,
    alreadyGone: json['alreadyGone'] as int? ?? 0,
    echoes: json['echoes'] as int? ?? 0,
    readAgain: json['readAgain'] as int? ?? 0,
  );

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is SyncRunCounts &&
          other.sent == sent &&
          other.received == received &&
          other.deletions == deletions &&
          other.conflicts == conflicts &&
          other.resolved == resolved &&
          other.errors == errors &&
          other.skipped == skipped &&
          other.alreadyGone == alreadyGone &&
          other.echoes == echoes &&
          other.readAgain == readAgain;

  @override
  int get hashCode => Object.hash(
    sent,
    received,
    deletions,
    conflicts,
    resolved,
    errors,
    skipped,
    alreadyGone,
    echoes,
    readAgain,
  );

  @override
  String toString() =>
      'SyncRunCounts($sent sent, $received received ($echoes own back, '
      '$readAgain read again), '
      '$conflicts conflicts, $errors errors)';
}

/// A page a run pulled: of which kind, how many rows.
@immutable
final class SyncRunPage {
  const new(this.kind, this.rows);

  final String kind;
  final int rows;

  Map<String, Object?> toJson() => {'kind': kind, 'rows': rows};

  factory fromJson(Map<String, Object?> json) =>
      SyncRunPage(json['kind']! as String, json['rows'] as int? ?? 0);

  @override
  bool operator ==(Object other) =>
      other is SyncRunPage && other.kind == kind && other.rows == rows;

  @override
  int get hashCode => Object.hash(kind, rows);
}

/// Which way a record went.
enum SyncOpDirection {
  /// This device sent a queued change.
  push,

  /// The server sent a row.
  pull,
}

/// How a record fared in a run.
enum SyncOpOutcome {
  /// Being sent; no answer yet.
  sending,

  /// Sent and accepted.
  sent,

  /// Answered with a conflict, which its strategy is settling — a dialog
  /// may be waiting for the user.
  conflict,

  /// Answered with a conflict, and settled by the kind's strategy.
  resolved,

  /// Answered with a conflict, and left queued: deferred, or the forced
  /// push of the resolution did not go through.
  unresolved,

  /// Refused, or not answered; it stays queued for the next sync.
  failed,

  /// Refused for the last time its retry budget allowed: stuck.
  stuck,

  /// Pulled and stored — or, for a row this device still had a change of
  /// queued ([SyncRunOperation.queuedHere]), pulled and not stored over it.
  received,

  /// Pulled, but the app could not read it or this device could not store
  /// it: skipped.
  skipped,
}

/// One record a run touched, and everything the sync said about it: what
/// this device sent (a push) or what the server sent (a pull), the server's
/// version, the conflict and how its strategy settled it — what the page of
/// the run's sheet tells in words (`storyOf`).
///
/// The fields hold the record as JSON, the wire's names (`due_date`), with
/// long texts cut ([cut]).
@immutable
final class SyncRunOperation {
  const new({
    required this.direction,
    required this.kind,
    required this.entityId,
    required this.outcome,
    this.opId,
    this.title,
    this.isDelete = false,
    this.changedFields,
    this.sent,
    this.base,
    this.attempt,
    this.maxAttempts,
    this.lastError,
    this.requests = 0,
    this.status,
    this.error,
    this.environmental = false,
    this.server,
    this.accepted,
    this.strategy,
    this.resolution,
    this.result,
    this.mergedLocal,
    this.mergedServer,
    this.forced = false,
    this.forceKey,
    this.resolveKey,
    this.alreadyOnServer = false,
    this.localTime,
    this.serverTime,
    this.unresolvedReason,
    this.before,
    this.pulled,
    this.tombstone = false,
    this.queuedHere = false,
  });

  final SyncOpDirection direction;
  final String kind;
  final String entityId;
  final SyncOpOutcome outcome;

  /// The queued operation's id (its `X-Idempotency-Key`); a push only.
  final String? opId;

  /// What the record is called — its title or its name — when it says.
  final String? title;

  /// Whether a push was a delete.
  final bool isDelete;

  /// The fields this device changed (`UpsertOp.changedFields`); `null` when
  /// the operation did not say — every field.
  final Set<String>? changedFields;

  /// The record as this device sent it; `null` for a delete.
  final Map<String, Object?>? sent;

  /// The server's version the change was based on (`_baseUpdatedAt`);
  /// `null` for a record the server never had.
  final DateTime? base;

  /// Which attempt this was, 1-based, and how many the budget allows
  /// (`maxOutboxTryCount`).
  final int? attempt;
  final int? maxAttempts;

  /// What the previous attempt failed with, when one did.
  final String? lastError;

  /// How many requests it took, retries included.
  final int requests;

  /// The HTTP status of the last answer; `null` for none.
  final int? status;

  /// Why it failed, in words.
  final String? error;

  /// Whether the failure was the conditions' — no connection, a sign-in,
  /// a server that was down — which costs no attempt.
  final bool environmental;

  /// The server's version: what a conflict reported (`409 current`).
  final Map<String, Object?>? server;

  /// What the server stored when it took the change — its version, and the
  /// device it names.
  final Map<String, Object?>? accepted;

  /// The strategy the engine applied to the conflict.
  final ConflictStrategy? strategy;

  /// How it was settled: `server`, `client`, `merged`, `deferred`,
  /// `discarded`.
  final String? resolution;

  /// The record after the resolution.
  final Map<String, Object?>? result;

  /// For a merge: the fields taken from this device, and from the server.
  final Set<String>? mergedLocal;
  final Set<String>? mergedServer;

  /// Whether the resolution was forced onto the server
  /// (`X-Force-Update`/`X-Force-Delete`), and the key it carried.
  final bool forced;
  final String? forceKey;

  /// The key of the resolution's write when it was not forced: a write
  /// based on the version the conflict reported, which the server takes only
  /// if nobody wrote the record meanwhile (`{opId}:resolve:{fingerprint}`).
  final String? resolveKey;

  /// Whether the conflict settled itself because the server had what the
  /// operation would send already — the same edit made on both sides, or a
  /// delete of a row deleted there too: nothing was sent, nobody was asked,
  /// and the row became the server's (`ConflictResolvedEvent
  /// .alreadyOnServer`; QA round 3's N22).
  final bool alreadyOnServer;

  /// When the change was made, by this device's clock
  /// (`Conflict.localTimestamp`), and the server's time of its version
  /// (`Conflict.serverTimestamp`) — what `lastWriteWins` compares.
  final DateTime? localTime;
  final DateTime? serverTime;

  /// Why a conflict was left queued.
  final String? unresolvedReason;

  /// A pull: the row as this device had it before; `null` for a row it did
  /// not have.
  final Map<String, Object?>? before;

  /// A pull: the row as the server sent it.
  final Map<String, Object?>? pulled;

  /// A pull: whether it was a tombstone.
  final bool tombstone;

  /// A pull: whether this device still had a change of it queued — the
  /// pull's row was then not stored over it, and the change meets it at
  /// its push.
  final bool queuedHere;

  /// The device the pulled row, or the server's version, came from.
  String? get fromDevice => switch (direction) {
    SyncOpDirection.pull => pulled?['device_id'] as String?,
    SyncOpDirection.push => server?['device_id'] as String?,
  };

  /// Whether the server's version in a conflict was a tombstone.
  bool get serverDeleted => server?['deleted_at'] != null;

  SyncRunOperation copyWith({
    SyncOpOutcome? outcome,
    String? opId,
    String? title,
    bool? isDelete,
    Set<String>? changedFields,
    Map<String, Object?>? sent,
    DateTime? base,
    int? attempt,
    int? maxAttempts,
    String? lastError,
    int? requests,
    int? status,
    String? error,
    bool? environmental,
    Map<String, Object?>? server,
    Map<String, Object?>? accepted,
    ConflictStrategy? strategy,
    String? resolution,
    Map<String, Object?>? result,
    Set<String>? mergedLocal,
    Set<String>? mergedServer,
    bool? forced,
    String? forceKey,
    String? resolveKey,
    bool? alreadyOnServer,
    DateTime? localTime,
    DateTime? serverTime,
    String? unresolvedReason,
    Map<String, Object?>? before,
    Map<String, Object?>? pulled,
    bool? tombstone,
    bool? queuedHere,
  }) => SyncRunOperation(
    direction: direction,
    kind: kind,
    entityId: entityId,
    outcome: outcome ?? this.outcome,
    opId: opId ?? this.opId,
    title: title ?? this.title,
    isDelete: isDelete ?? this.isDelete,
    changedFields: changedFields ?? this.changedFields,
    sent: sent ?? this.sent,
    base: base ?? this.base,
    attempt: attempt ?? this.attempt,
    maxAttempts: maxAttempts ?? this.maxAttempts,
    lastError: lastError ?? this.lastError,
    requests: requests ?? this.requests,
    status: status ?? this.status,
    error: error ?? this.error,
    environmental: environmental ?? this.environmental,
    server: server ?? this.server,
    accepted: accepted ?? this.accepted,
    strategy: strategy ?? this.strategy,
    resolution: resolution ?? this.resolution,
    result: result ?? this.result,
    mergedLocal: mergedLocal ?? this.mergedLocal,
    mergedServer: mergedServer ?? this.mergedServer,
    forced: forced ?? this.forced,
    forceKey: forceKey ?? this.forceKey,
    resolveKey: resolveKey ?? this.resolveKey,
    alreadyOnServer: alreadyOnServer ?? this.alreadyOnServer,
    localTime: localTime ?? this.localTime,
    serverTime: serverTime ?? this.serverTime,
    unresolvedReason: unresolvedReason ?? this.unresolvedReason,
    before: before ?? this.before,
    pulled: pulled ?? this.pulled,
    tombstone: tombstone ?? this.tombstone,
    queuedHere: queuedHere ?? this.queuedHere,
  );

  /// The longest text a field keeps in the log.
  static const maxText = 240;

  /// [record] with every text longer than [maxText] cut, for the log.
  static Map<String, Object?>? cut(Map<String, Object?>? record) =>
      record == null
      ? null
      : {
          for (final MapEntry(:key, :value) in record.entries)
            key: value is String && value.length > maxText
                ? '${value.substring(0, maxText)}…'
                : value,
        };

  Map<String, Object?> toJson() => {
    'direction': direction.name,
    'kind': kind,
    'entityId': entityId,
    'outcome': outcome.name,
    'opId': ?opId,
    'title': ?title,
    if (isDelete) 'isDelete': true,
    if (changedFields != null) 'changedFields': changedFields!.toList(),
    'sent': ?sent,
    if (base != null) 'base': base!.toUtc().toIso8601String(),
    'attempt': ?attempt,
    'maxAttempts': ?maxAttempts,
    'lastError': ?lastError,
    if (requests > 0) 'requests': requests,
    'status': ?status,
    'error': ?error,
    if (environmental) 'environmental': true,
    'server': ?server,
    'accepted': ?accepted,
    'strategy': ?strategy?.name,
    'resolution': ?resolution,
    'result': ?result,
    if (mergedLocal != null) 'mergedLocal': mergedLocal!.toList(),
    if (mergedServer != null) 'mergedServer': mergedServer!.toList(),
    if (forced) 'forced': true,
    'forceKey': ?forceKey,
    'resolveKey': ?resolveKey,
    if (alreadyOnServer) 'alreadyOnServer': true,
    if (localTime != null) 'localTime': localTime!.toUtc().toIso8601String(),
    if (serverTime != null) 'serverTime': serverTime!.toUtc().toIso8601String(),
    'unresolvedReason': ?unresolvedReason,
    'before': ?before,
    'pulled': ?pulled,
    if (tombstone) 'tombstone': true,
    if (queuedHere) 'queuedHere': true,
  };

  factory fromJson(Map<String, Object?> json) => SyncRunOperation(
    direction:
        SyncOpDirection.values.asNameMap()[json['direction']] ??
        SyncOpDirection.push,
    kind: json['kind']! as String,
    entityId: json['entityId']! as String,
    outcome:
        SyncOpOutcome.values.asNameMap()[json['outcome']] ?? SyncOpOutcome.sent,
    opId: json['opId'] as String?,
    title: json['title'] as String?,
    isDelete: json['isDelete'] as bool? ?? false,
    changedFields: _strings(json['changedFields']),
    sent: _map(json['sent']),
    base: _date(json['base']),
    attempt: json['attempt'] as int?,
    maxAttempts: json['maxAttempts'] as int?,
    lastError: json['lastError'] as String?,
    requests: json['requests'] as int? ?? 0,
    status: json['status'] as int?,
    error: json['error'] as String?,
    environmental: json['environmental'] as bool? ?? false,
    server: _map(json['server']),
    accepted: _map(json['accepted']),
    strategy: ConflictStrategy.values.asNameMap()[json['strategy']],
    resolution: json['resolution'] as String?,
    result: _map(json['result']),
    mergedLocal: _strings(json['mergedLocal']),
    mergedServer: _strings(json['mergedServer']),
    forced: json['forced'] as bool? ?? false,
    forceKey: json['forceKey'] as String?,
    resolveKey: json['resolveKey'] as String?,
    alreadyOnServer: json['alreadyOnServer'] as bool? ?? false,
    localTime: _date(json['localTime']),
    serverTime: _date(json['serverTime']),
    unresolvedReason: json['unresolvedReason'] as String?,
    before: _map(json['before']),
    pulled: _map(json['pulled']),
    tombstone: json['tombstone'] as bool? ?? false,
    queuedHere: json['queuedHere'] as bool? ?? false,
  );

  @override
  bool operator ==(Object other) =>
      identical(this, other) || other is SyncRunOperation && _sameAs(other);

  bool _sameAs(SyncRunOperation other) => '${other.toJson()}' == '${toJson()}';

  @override
  int get hashCode => '${toJson()}'.hashCode;

  @override
  String toString() =>
      'SyncRunOperation(${direction.name} $kind/$entityId, ${outcome.name})';
}

DateTime? _date(Object? value) =>
    value is String ? DateTime.tryParse(value) : null;

Map<String, Object?>? _map(Object? value) =>
    value is Map ? value.cast<String, Object?>() : null;

Set<String>? _strings(Object? value) =>
    value is List ? {...value.cast<String>()} : null;
