import 'package:offline_first_sync_drift/src/conflict_resolution.dart';
import 'package:offline_first_sync_drift/src/sync_clock.dart';

/// Synchronization configuration.
///
/// Configures all aspects of the sync engine behavior including:
/// - Pagination and retry logic
/// - Conflict resolution strategies
/// - Background sync intervals
class SyncConfig {
  const SyncConfig({
    this.pageSize = 500,
    this.backoffMin = const Duration(seconds: 1),
    this.backoffMax = const Duration(minutes: 2),
    this.backoffMultiplier = 2.0,
    this.maxPushRetries = 5,
    this.fullResyncInterval = const Duration(days: 7),
    this.pullOnStartup = false,
    this.pushImmediately = true,
    this.reconcileInterval,
    this.lazyReconcileOnMiss = false,
    this.conflictStrategy = ConflictStrategy.autoPreserve,
    this.conflictResolver,
    this.mergeFunction,
    this.maxConflictRetries = 3,
    this.conflictRetryDelay = const Duration(milliseconds: 500),
    this.skipConflictingOps = false,
    this.maxOutboxTryCount = 5,
    this.skipInvalidPulledRows = true,
    this.retryTransportErrorsInEngine = false,
    this.pushOnEnqueue = false,
    this.batchMultiKindSync = false,
    this.enqueuePushDebounce = const Duration(milliseconds: 250),
    this.enqueuePushMaxWait,
    this.pullBlockedByOutboxKinds = const {},
    this.pullParentsByKind = const {},
    this.clock,
    this.eventsCarryRows = false,
    this.stampFields = const {},
    this.pullEnabled = true,
  });

  /// Page size for pull operations, and the most operations one push batch
  /// takes from the outbox.
  final int pageSize;

  /// Minimum delay for retry backoff: the first retry the engine schedules
  /// after a push that failed for want of a connection or a server
  /// ([pushOnEnqueue]), and the first wait of [retryTransportErrorsInEngine].
  final Duration backoffMin;

  /// Maximum delay for retry backoff.
  final Duration backoffMax;

  /// Multiplier for exponential backoff: every retry that fails in a row
  /// waits this much longer than the one before, up to [backoffMax].
  final double backoffMultiplier;

  /// Maximum number of attempts at a push batch whose transport call throws,
  /// with [retryTransportErrorsInEngine] on; read nowhere else. The retry
  /// budget of an operation is [maxOutboxTryCount].
  final int maxPushRetries;

  /// Interval for full resynchronization.
  final Duration fullResyncInterval;

  /// Legacy app-flow flag.
  ///
  /// Deprecated: use `SyncCoordinator(pullOnStartup: ...)` instead.
  @Deprecated('Use SyncCoordinator.pullOnStartup instead.')
  final bool pullOnStartup;

  /// Legacy app-flow flag.
  ///
  /// Deprecated: use `SyncCoordinator(pushOnOutboxChanges: ...)` instead.
  @Deprecated('Use SyncCoordinator.pushOnOutboxChanges instead.')
  final bool pushImmediately;

  /// Legacy app-flow flag.
  ///
  /// Deprecated: use `SyncCoordinator(autoInterval: ...)` instead.
  @Deprecated('Use SyncCoordinator.autoInterval instead.')
  final Duration? reconcileInterval;

  /// Reserved for future use.
  ///
  /// Deprecated until dedicated lazy-reconcile API is introduced.
  @Deprecated('Reserved for future API. Do not rely on this flag.')
  final bool lazyReconcileOnMiss;

  /// Default conflict resolution strategy.
  /// Defaults to [ConflictStrategy.autoPreserve] — automatic merge without data loss.
  final ConflictStrategy conflictStrategy;

  /// Callback for manual conflict resolution.
  /// Used when [conflictStrategy] == [ConflictStrategy.manual].
  final ConflictResolver? conflictResolver;

  /// Data merge function.
  /// Used when [conflictStrategy] == [ConflictStrategy.merge].
  /// If not specified, [ConflictUtils.defaultMerge] is used.
  final MergeFunction? mergeFunction;

  /// Rounds a conflict is resolved in before it is left for the next sync: a
  /// resolution's write that meets a newer record is resolved again, against
  /// it, this many times (at least one); also the attempts of a forced push
  /// (`clientWins`).
  final int maxConflictRetries;

  /// Delay between the attempts of a forced push (`clientWins`); a conditional
  /// resolution's rounds follow each other at once.
  final Duration conflictRetryDelay;

  /// Give up an operation whose conflict nobody can decide: the `manual`
  /// strategy without a resolver (neither `TableConflictConfig.resolver` nor
  /// [conflictResolver]).
  /// If true, such an operation is removed from the outbox, and its row
  /// becomes what the server reported in the conflict (unless newer
  /// operations of the row are queued: those own it until they are through);
  /// its `ConflictUnresolvedEvent` says it is given up.
  /// If false, it remains in the outbox for the next sync, as a deferred
  /// conflict does.
  /// Every other unresolved conflict keeps its operation queued either way —
  /// a resolver's `DeferResolution`, a resolution whose write did not go
  /// through, a record that kept changing for [maxConflictRetries] rounds —
  /// and so does an operation that failed for another reason. To give edits
  /// up on a conflict, use `ConflictStrategy.serverWins` or a resolver that
  /// answers `DiscardOperation`.
  final bool skipConflictingOps;

  /// Max attempt count before an outbox operation is considered stuck.
  final int maxOutboxTryCount;

  /// What a pull does with a row it cannot store (`fromJson` throws, or the
  /// database rejects it).
  ///
  /// `true` (default): the row is skipped and reported as a
  /// [SyncErrorEvent] — with a [ParseException] for a row the app cannot
  /// read, a [DatabaseException] for one the database refuses — and counted
  /// in `SyncStats.errors` (`PullStats.errors`); the rest of the page is
  /// stored and the cursor moves on. `false`: the pull fails, as it always did —
  /// useful while developing, when such a row means the model is wrong. In
  /// production it means that one bad row on the server stops this kind from
  /// syncing at all: the cursor never gets past it.
  final bool skipInvalidPulledRows;

  /// Whether push transport errors should be retried at engine level.
  ///
  /// Keep this false when transport already has robust retry logic
  /// to avoid duplicate backoff layers.
  final bool retryTransportErrorsInEngine;

  /// When true, every successful outbox enqueue (insert/replace/delete) of
  /// one of the engine's kinds (`SyncEngine.kinds`) schedules a debounced
  /// auto-push for the affected kind. Different kinds
  /// debounce independently. Combines naturally with per-kind sync locks:
  /// rapid writes for the same kind coalesce into one push; writes across
  /// different kinds push in parallel.
  ///
  /// Default: `false` — preserves the original "push only on `sync()` /
  /// `startAuto()` timer" behavior. Apps that want low-latency push set this
  /// to `true`.
  ///
  /// While it is on, a push that fails for a reason that is not the
  /// operations' own — no connection, a timeout, expired credentials, a
  /// server that is down (`SyncErrorInfo.isEnvironmental`) — is tried again
  /// by the engine itself: after [backoffMin], then longer by
  /// [backoffMultiplier] each time it fails again, up to [backoffMax]
  /// (`SyncTrigger.retry`; `OutboxEntry.nextAttemptAt` says when). An
  /// operation the server turned down is not retried that way; it waits for
  /// the next write or sync, as before. `SyncEngine.setPushOnEnqueue`
  /// changes it while the engine runs.
  final bool pushOnEnqueue;

  /// When true, multi-kind syncs run as a single coordinated pass instead of
  /// independent per-kind parallel runs:
  /// - `sync()` / `syncRun()` push all [pushKinds] together in one batch before
  ///   pulling [pullKinds] in foreign-key parent-before-child order.
  /// - [pushOnEnqueue] coalesces rapid writes across different kinds within one
  ///   debounce / [enqueuePushMaxWait] window into one multi-kind push batch,
  ///   and simultaneously due push retries share one batch.
  ///
  /// Default: `false` (independent per-kind runs and debouncers).
  final bool batchMultiKindSync;

  /// Debounce window for [pushOnEnqueue]. Ignored when `pushOnEnqueue` is
  /// false. Reasonable values: 100ms (very eager) – 1s (heavy coalescing).
  /// Default: 250ms.
  ///
  /// Every write of a kind restarts it: writes that keep coming less than
  /// this apart hold the push back for as long as they come — see
  /// [enqueuePushMaxWait].
  final Duration enqueuePushDebounce;

  /// The longest a write waits for the push after it ([pushOnEnqueue]),
  /// however the writes keep coming; null (the default) for no such bound.
  ///
  /// The debounce ([enqueuePushDebounce]) restarts at every write of a
  /// kind, so a stream of writes less than a debounce apart — a sensor, an
  /// import, typing saved at every keystroke — pushed nothing until it
  /// stopped, and its first write waited the whole stream and a debounce
  /// more. With a max wait, the first write of a burst sets a deadline the
  /// writes after it do not move: the push goes out at the debounce or at the
  /// deadline, whichever comes first, and the next write starts the next
  /// burst. With 500 ms, a push goes out at least every half second while
  /// the writes keep coming. Shorter than the debounce, every push goes out
  /// this long after the first write of its burst.
  ///
  /// As at the end of the debounce, a push of the kind that is still under
  /// way is joined rather than started a second time.
  final Duration? enqueuePushMaxWait;

  /// Pull kinds whose pull must be skipped whenever any of the mapped outbox
  /// kinds still have pending operations in `sync_outbox`.
  ///
  /// Useful for snapshot tables derived from append-only delta kinds (for
  /// example, `{'wallets': {'wallet_deltas'}}`): if a delta push failed or
  /// remains queued, pulling the snapshot table would overwrite optimistic
  /// local state with stale server values.
  final Map<String, Set<String>> pullBlockedByOutboxKinds;

  /// Logical parent dependencies between pullable kinds (`child -> {parents}`),
  /// merged with SQLite `PRAGMA foreign_key_list` parents.
  ///
  /// Used for topological parent-before-child pull ordering, transitive
  /// blocker lineage ([pullBlockedByOutboxKinds]), and parent-failure
  /// deferral: when a parent kind fails to pull, dependent child kinds are
  /// skipped for that run without advancing their cursors.
  final Map<String, Set<String>> pullParentsByKind;

  /// Where the engine reads "now" from; null (the default) is the device's
  /// clock, `DateTime.now`.
  ///
  /// It decides when a full resync is due ([fullResyncInterval]), when a
  /// run starts and ends (`SyncCompleted.at`, `SyncRunResult.duration`),
  /// the time an operation was tried and failed (`OutboxEntry.lastTriedAt`)
  /// and when it is tried again (`OutboxEntry.nextAttemptAt`), and the local
  /// time of a merged push. Timers — the debounce of [pushOnEnqueue], the
  /// retries — still run on real time; a fake-async test drives those.
  ///
  /// Server versions never come from it: conflicts and the outbox order do
  /// not depend on the device's clock. Pass a clock of your own to show a
  /// device whose clock is off, or a week going by, without changing the
  /// device or waiting — `SyncWriter(clock:)` stamps the operations a writer
  /// queues the same way.
  final SyncClock? clock;

  /// Whether the push and pull events carry the rows they are about:
  /// `OperationPushedEvent` and `OperationFailedEvent` the payload, the
  /// changed fields and the base of the operation (and the server's answer),
  /// `PullPageProcessedEvent` the page's rows. For a log or a debugging view
  /// that shows what went over the wire without tapping the transport.
  /// Off by default: the events then hold on to no rows.
  final bool eventsCarryRows;

  /// Fields the app stamps on every write that describe the write rather
  /// than the record — which device wrote it, say (`device_id`).
  ///
  /// A conflict settles itself, without the strategy or the resolver, when
  /// the server has what the operation would send already: every field it
  /// changed holds the same value there (QA N22 — two devices made the same
  /// edit). The version (`updated_at`), `created_at`, the id and the fields
  /// named here never count as a difference. They matter for an operation
  /// that names no fields (`UpsertOp.changedFields` null), whose every field
  /// is compared: a whole row written on two devices differs in the device
  /// that wrote it at least. See `ConflictResolvedEvent.alreadyOnServer`.
  final Set<String> stampFields;

  /// Whether this engine pulls changes from the server.
  ///
  /// Defaults to `true`. Set to `false` for push-only engines (such as
  /// telemetry, audit logs, or write-only upload streams): `sync()`,
  /// `syncRun()`, and `startAuto()` only push queued operations and never
  /// pull or read/write the global full-resync cursors, passing non-empty
  /// `pullKinds` throws [ArgumentError], and `fullResync()` /
  /// `fullResyncRun()` throw [StateError].
  final bool pullEnabled;

  /// "Now" by [clock], or by the device when there is none.
  DateTime now() => (clock ?? DateTime.now)();

  /// Create a copy of configuration with modified parameters.
  SyncConfig copyWith({
    int? pageSize,
    Duration? backoffMin,
    Duration? backoffMax,
    double? backoffMultiplier,
    int? maxPushRetries,
    Duration? fullResyncInterval,
    bool? pullOnStartup,
    bool? pushImmediately,
    Duration? reconcileInterval,
    bool? lazyReconcileOnMiss,
    ConflictStrategy? conflictStrategy,
    ConflictResolver? conflictResolver,
    MergeFunction? mergeFunction,
    int? maxConflictRetries,
    Duration? conflictRetryDelay,
    bool? skipConflictingOps,
    int? maxOutboxTryCount,
    bool? skipInvalidPulledRows,
    bool? retryTransportErrorsInEngine,
    bool? pushOnEnqueue,
    bool? batchMultiKindSync,
    Duration? enqueuePushDebounce,
    Duration? enqueuePushMaxWait,
    Map<String, Set<String>>? pullBlockedByOutboxKinds,
    Map<String, Set<String>>? pullParentsByKind,
    SyncClock? clock,
    bool? eventsCarryRows,
    Set<String>? stampFields,
    bool? pullEnabled,
  }) => SyncConfig(
    pageSize: pageSize ?? this.pageSize,
    backoffMin: backoffMin ?? this.backoffMin,
    backoffMax: backoffMax ?? this.backoffMax,
    backoffMultiplier: backoffMultiplier ?? this.backoffMultiplier,
    maxPushRetries: maxPushRetries ?? this.maxPushRetries,
    fullResyncInterval: fullResyncInterval ?? this.fullResyncInterval,
    pullOnStartup: pullOnStartup ?? this.pullOnStartup,
    pushImmediately: pushImmediately ?? this.pushImmediately,
    reconcileInterval: reconcileInterval ?? this.reconcileInterval,
    lazyReconcileOnMiss: lazyReconcileOnMiss ?? this.lazyReconcileOnMiss,
    conflictStrategy: conflictStrategy ?? this.conflictStrategy,
    conflictResolver: conflictResolver ?? this.conflictResolver,
    mergeFunction: mergeFunction ?? this.mergeFunction,
    maxConflictRetries: maxConflictRetries ?? this.maxConflictRetries,
    conflictRetryDelay: conflictRetryDelay ?? this.conflictRetryDelay,
    skipConflictingOps: skipConflictingOps ?? this.skipConflictingOps,
    maxOutboxTryCount: maxOutboxTryCount ?? this.maxOutboxTryCount,
    skipInvalidPulledRows: skipInvalidPulledRows ?? this.skipInvalidPulledRows,
    retryTransportErrorsInEngine:
        retryTransportErrorsInEngine ?? this.retryTransportErrorsInEngine,
    pushOnEnqueue: pushOnEnqueue ?? this.pushOnEnqueue,
    batchMultiKindSync: batchMultiKindSync ?? this.batchMultiKindSync,
    enqueuePushDebounce: enqueuePushDebounce ?? this.enqueuePushDebounce,
    enqueuePushMaxWait: enqueuePushMaxWait ?? this.enqueuePushMaxWait,
    pullBlockedByOutboxKinds:
        pullBlockedByOutboxKinds ?? this.pullBlockedByOutboxKinds,
    pullParentsByKind: pullParentsByKind ?? this.pullParentsByKind,
    clock: clock ?? this.clock,
    eventsCarryRows: eventsCarryRows ?? this.eventsCarryRows,
    stampFields: stampFields ?? this.stampFields,
    pullEnabled: pullEnabled ?? this.pullEnabled,
  );
}

/// Conflict configuration for a specific table.
/// Allows overriding strategy for individual entity types.
class TableConflictConfig {
  const TableConflictConfig({
    this.strategy,
    this.resolver,
    this.mergeFunction,
    this.timestampField,
  });

  /// Strategy for this table. If null, uses global strategy.
  final ConflictStrategy? strategy;

  /// Resolver callback for this table. If null, uses global resolver.
  final ConflictResolver? resolver;

  /// Merge function for this table.
  final MergeFunction? mergeFunction;

  /// A field of the record that decides [ConflictStrategy.lastWriteWins]
  /// for this table — for a record that carries its own "edited at", which
  /// the server stores as it is sent: the side whose record holds the later
  /// value wins. `Conflict.localData[timestampField]` is compared with
  /// `Conflict.serverData[timestampField]`, each read like a server
  /// timestamp (`parseServerTimestamp`; a `DateTime` as it is).
  ///
  /// When either side has no readable value, or when this is null (the
  /// default), the times decide: `Conflict.localTimestamp`, when the
  /// operation was queued, against `Conflict.serverTimestamp`, the server's
  /// version. It used to default to `'updatedAt'` and was never read — a
  /// record's `updatedAt` is not an edit time on every app (many keep the
  /// version they edited there), so reading it by default would have
  /// changed the verdicts of apps that never asked for it.
  final String? timestampField;
}
