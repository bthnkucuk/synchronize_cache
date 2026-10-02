import 'dart:convert';

/// What one device does, handed from the CLI to the device's process (the
/// `SOAK_DEVICE` environment variable, as JSON).
///
/// A device runs one [mission]:
/// - `soak` — writes [writesPerSecond] rows round the [kinds], edits an older
///   row every [editEvery], syncs every [autoSync], listens to the [feed],
///   until the CLI stops it; it pauses, drains and reports what it holds when
///   asked (the convergence checks);
/// - `pull` — a first sync of [kinds] (a full resync), the search engine over
///   what arrived when [search], then a full resync again;
/// - `push` — [pushOps] operations queued with the network off, then one
///   sync: [hotEdits] edits of one row among them when set;
/// - `bigRows` — [bigRows] notes of [bigRowBytes] each, written and pushed;
/// - `bigDb` — [ballastMegabytes] of rows that never sync, then ordinary
///   syncs of a few edits each, timed.
final class const DeviceConfig({
  required final int index,
  required final String name,
  required final String mission,
  required final String dbPath,
  required final String backendUrl,
  required final String user,
  required final String controlUrl,
  final List<String> kinds = const ['todos'],
  final double writesPerSecond = 0,
  final int? editEveryMs,
  final int? deleteEveryMs,
  final int? autoSyncMs,
  final String feed = 'none',
  final int pageSize = 500,
  final bool coalesce = true,
  final bool batch = false,
  final int batchSize = 100,
  final int pushConcurrency = 1,
  final bool pushOnEnqueue = false,
  final int? pushMaxWaitMs,
  final int maxRetries = 5,
  final int requestTimeoutMs = 30000,
  final int sampleEveryMs = 5000,
  final int heapEveryMs = 60000,
  final bool search = false,
  final bool twoEngines = false,
  final int pushOps = 0,
  final int hotEdits = 0,
  final int bigRows = 0,
  final int bigRowBytes = 0,
  final int ballastMegabytes = 0,
  final int bigDbSyncs = 0,
  final int seed = 1,
}) {
  Duration? get editEvery =>
      editEveryMs == null ? null : Duration(milliseconds: editEveryMs!);
  Duration? get deleteEvery =>
      deleteEveryMs == null ? null : Duration(milliseconds: deleteEveryMs!);
  Duration? get autoSync =>
      autoSyncMs == null ? null : Duration(milliseconds: autoSyncMs!);
  Duration get requestTimeout => Duration(milliseconds: requestTimeoutMs);
  Duration get sampleEvery => Duration(milliseconds: sampleEveryMs);
  Duration get heapEvery => Duration(milliseconds: heapEveryMs);

  Map<String, Object?> toJson() => {
    'index': index,
    'name': name,
    'mission': mission,
    'dbPath': dbPath,
    'backendUrl': backendUrl,
    'user': user,
    'controlUrl': controlUrl,
    'kinds': kinds,
    'writesPerSecond': writesPerSecond,
    'editEveryMs': editEveryMs,
    'deleteEveryMs': deleteEveryMs,
    'autoSyncMs': autoSyncMs,
    'feed': feed,
    'pageSize': pageSize,
    'coalesce': coalesce,
    'batch': batch,
    'batchSize': batchSize,
    'pushConcurrency': pushConcurrency,
    'pushOnEnqueue': pushOnEnqueue,
    'pushMaxWaitMs': pushMaxWaitMs,
    'maxRetries': maxRetries,
    'requestTimeoutMs': requestTimeoutMs,
    'sampleEveryMs': sampleEveryMs,
    'heapEveryMs': heapEveryMs,
    'search': search,
    'twoEngines': twoEngines,
    'pushOps': pushOps,
    'hotEdits': hotEdits,
    'bigRows': bigRows,
    'bigRowBytes': bigRowBytes,
    'ballastMegabytes': ballastMegabytes,
    'bigDbSyncs': bigDbSyncs,
    'seed': seed,
  };

  factory fromJson(Map<String, Object?> json) => DeviceConfig(
    index: json['index']! as int,
    name: json['name']! as String,
    mission: json['mission']! as String,
    dbPath: json['dbPath']! as String,
    backendUrl: json['backendUrl']! as String,
    user: json['user']! as String,
    controlUrl: json['controlUrl']! as String,
    kinds: [
      for (final kind in json['kinds']! as List<Object?>) kind! as String,
    ],
    writesPerSecond: (json['writesPerSecond']! as num).toDouble(),
    editEveryMs: json['editEveryMs'] as int?,
    deleteEveryMs: json['deleteEveryMs'] as int?,
    autoSyncMs: json['autoSyncMs'] as int?,
    feed: json['feed']! as String,
    pageSize: json['pageSize']! as int,
    coalesce: json['coalesce']! as bool,
    batch: json['batch']! as bool,
    batchSize: json['batchSize']! as int,
    pushConcurrency: json['pushConcurrency']! as int,
    pushOnEnqueue: json['pushOnEnqueue']! as bool,
    pushMaxWaitMs: json['pushMaxWaitMs'] as int?,
    maxRetries: json['maxRetries']! as int,
    requestTimeoutMs: json['requestTimeoutMs']! as int,
    sampleEveryMs: json['sampleEveryMs']! as int,
    heapEveryMs: json['heapEveryMs']! as int,
    search: json['search']! as bool,
    twoEngines: json['twoEngines']! as bool,
    pushOps: json['pushOps']! as int,
    hotEdits: json['hotEdits']! as int,
    bigRows: json['bigRows']! as int,
    bigRowBytes: json['bigRowBytes']! as int,
    ballastMegabytes: json['ballastMegabytes']! as int,
    bigDbSyncs: json['bigDbSyncs']! as int,
    seed: json['seed']! as int,
  );

  /// The environment variable a device process reads its configuration
  /// from.
  static const environmentKey = 'SOAK_DEVICE';

  String encode() => jsonEncode(toJson());

  factory decode(String source) =>
      DeviceConfig.fromJson(jsonDecode(source) as Map<String, Object?>);
}
