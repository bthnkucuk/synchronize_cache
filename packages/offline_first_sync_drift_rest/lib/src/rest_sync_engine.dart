import 'package:http/http.dart' as http;
import 'package:offline_first_sync_drift/offline_first_sync_drift.dart';
import 'package:offline_first_sync_drift_rest/src/rest_transport.dart';

/// One-liner helper that creates [RestTransport] and [SyncEngine] together.
///
/// The transport is not handed out, so nothing can [RestTransport.close] the
/// HTTP client it creates: pass a [client] of your own, and close it, when
/// the engine does not live as long as the app.
///
/// [refreshToken], [sendIfMatch] and [sendIfNoneMatch]: see
/// [RestTransport.refreshToken], [RestTransport.sendIfMatch] and
/// [RestTransport.sendIfNoneMatch]. [owner]: see [SyncEngine.owner] — the
/// user the database is synced for, which an engine of anybody else is
/// refused.
SyncEngine<DB> createRestSyncEngine<DB extends SyncDatabaseMixin>({
  required DB db,
  required Uri base,
  required AuthTokenProvider token,
  AuthTokenProvider? refreshToken,
  bool sendIfMatch = false,
  bool sendIfNoneMatch = true,
  required List<SyncableTable<dynamic>> tables,
  SyncConfig config = const SyncConfig(),
  Map<String, TableConflictConfig>? tableConflictConfigs,
  http.Client? client,
  Duration backoffMin = const Duration(seconds: 1),
  Duration backoffMax = const Duration(minutes: 2),
  int maxRetries = 5,
  int pushConcurrency = 1,
  bool enableBatch = false,
  int batchSize = 100,
  String batchPath = 'batch',
  Duration? requestTimeout = const Duration(seconds: 30),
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
    batchPath: batchPath,
    requestTimeout: requestTimeout,
  );

  return SyncEngine<DB>(
    db: db,
    transport: transport,
    tables: tables,
    config: config,
    tableConflictConfigs: tableConflictConfigs,
    owner: owner,
  );
}
