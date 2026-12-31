import 'package:http/http.dart' as http;
import 'package:offline_first_sync_drift/offline_first_sync_drift.dart';
import 'package:offline_first_sync_drift_rest/src/rest_transport.dart';

/// One-liner helper that creates [RestTransport] and [SyncEngine] together.
///
/// The transport is not handed out, so nothing can [RestTransport.close] the
/// HTTP client it creates: pass a [client] of your own, and close it, when
/// the engine does not live as long as the app.
///
/// [refreshToken], [sendIfMatch], [sendIfNoneMatch], [maxBatchBytes],
/// [maxResponseBytes], [compressRequests] and [compressionThresholdBytes]: see
/// the corresponding fields on [RestTransport]. [outboxOnlyKinds] and [owner]:
/// see [SyncEngine].
SyncEngine<DB> createRestSyncEngine<DB extends SyncDatabaseMixin>({
  required DB db,
  required Uri base,
  required AuthTokenProvider token,
  AuthTokenProvider? refreshToken,
  bool sendIfMatch = false,
  bool sendIfNoneMatch = true,
  List<SyncableTable<dynamic>> tables = const [],
  Set<String> outboxOnlyKinds = const {},
  SyncConfig config = const SyncConfig(),
  Map<String, TableConflictConfig>? tableConflictConfigs,
  http.Client? client,
  Duration backoffMin = const Duration(seconds: 1),
  Duration backoffMax = const Duration(minutes: 2),
  int maxRetries = 5,
  int pushConcurrency = 1,
  bool enableBatch = false,
  int batchSize = 100,
  int? maxBatchBytes,
  String batchPath = 'batch',
  Duration? requestTimeout = const Duration(seconds: 30),
  int? maxResponseBytes = 32 * 1024 * 1024,
  bool compressRequests = false,
  int compressionThresholdBytes = 1024,
  String? owner,
}) {
  final transport = RestTransport(
    base: base,
    token: token,
    refreshToken: refreshToken,
    sendIfMatch: sendIfMatch,
    sendIfNoneMatch: sendIfNoneMatch,
    client: client,
    backoffMin: backoffMin,
    backoffMax: backoffMax,
    maxRetries: maxRetries,
    pushConcurrency: pushConcurrency,
    enableBatch: enableBatch,
    batchSize: batchSize,
    maxBatchBytes: maxBatchBytes,
    batchPath: batchPath,
    requestTimeout: requestTimeout,
    maxResponseBytes: maxResponseBytes,
    compressRequests: compressRequests,
    compressionThresholdBytes: compressionThresholdBytes,
  );

  return SyncEngine<DB>(
    db: db,
    transport: transport,
    tables: tables,
    outboxOnlyKinds: outboxOnlyKinds,
    config: config,
    tableConflictConfigs: tableConflictConfigs,
    owner: owner,
  );
}
