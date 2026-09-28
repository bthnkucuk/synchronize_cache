/// Returns "now": the time the engine stamps what it does with
/// (`SyncConfig.clock`), or the time a writer stamps an operation with
/// (`SyncWriter.clock`).
typedef SyncClock = DateTime Function();
