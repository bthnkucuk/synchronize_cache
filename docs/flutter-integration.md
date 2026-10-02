---
sidebar_position: 8
---
# Flutter Integration

Integration patterns for `offline_first_sync_drift` with Flutter: Provider/Riverpod, reactive UI, lifecycle management, error handling.

---

## Dependencies

```yaml
dependencies:
  drift: ^2.35.0
  drift_flutter: ^0.3.1
  offline_first_sync_drift: ^0.3.0
  offline_first_sync_drift_rest: ^0.2.2
  provider: ^6.1.5
  connectivity_plus: ^7.3.1
  # optional: live updates, lifecycle and network handlers (section 6)
  # sync_socket_wake_listener: ^0.2.0
  # uuid: ^4.5.1 # optional: ids are made on the device, by this or any generator
```

---

## 1. SyncService — ChangeNotifier Wrapper over SyncEngine

```dart
enum SyncStatus { idle, syncing, error }

class SyncService extends ChangeNotifier {
  SyncService({required AppDatabase db, required String baseUrl}) {
    _transport = RestTransport(
      base: Uri.parse(baseUrl),
      token: () async => 'Bearer ${await getAuthToken()}',
    );
    _engine = SyncEngine(
      db: db,
      transport: _transport,
      tables: [
        SyncableTable<Todo>(
          kind: 'todos',
          table: db.todos,
          fromJson: Todo.fromJson,
          toJson: (t) => t.toJson(),
          toInsertable: (t) => t.toInsertable(),
        ),
      ],
      config: const SyncConfig(
        conflictStrategy: ConflictStrategy.autoPreserve,
      ),
    );
    _subscription = _engine.events.listen(_handleEvent);
  }

  late final RestTransport _transport;
  late final SyncEngine _engine;
  late final StreamSubscription<SyncEvent> _subscription;

  SyncStatus _status = SyncStatus.idle;
  SyncStatus get status => _status;
  String? _error;
  String? get error => _error;
  int _received = 0; // records pulled so far; a pull has no total
  int get received => _received;
  // A sync() of several kinds is one run per kind: follow the runs, not the
  // phases, or the first kind to finish says "idle" while the others go on.
  final _runs = <int>{};
  SyncStats? _lastStats;
  bool get isSyncing => _status == SyncStatus.syncing;
  Stream<SyncEvent> get events => _engine.events;

  Future<SyncStats> sync() async {
    _status = SyncStatus.syncing;
    _error = null;
    notifyListeners();
    try {
      final stats = await _engine.sync();
      _lastStats = stats;
      _status = SyncStatus.idle;
      notifyListeners();
      return stats;
    } catch (e) {
      _error = e.toString();
      _status = SyncStatus.error;
      notifyListeners();
      rethrow;
    }
  }

  void startAuto({Duration interval = const Duration(minutes: 5)}) =>
      _engine.startAuto(interval: interval);
  void stopAuto() => _engine.stopAuto();
  Future<SyncStats> fullResync({bool clearData = false}) =>
      _engine.fullResync(clearData: clearData);

  void _handleEvent(SyncEvent event) {
    switch (event) {
      case SyncRunStarted(:final runId):
        _runs.add(runId);
      case SyncProgress(:final done):
        _received = done;
      case SyncCompleted(:final runId, :final stats):
        _runs.remove(runId);
        _lastStats = stats;
      case SyncErrorEvent(:final runId, :final error):
        _runs.remove(runId); // a failed run ends with this instead
        _error = error.toString();
      default: return;
    }
    _status = _runs.isNotEmpty ? SyncStatus.syncing
        : _error != null ? SyncStatus.error : SyncStatus.idle;
    notifyListeners();
  }

  @override
  void dispose() { _subscription.cancel(); _engine.dispose(); super.dispose(); }
}
```

---

## 2. Provider Integration

```dart
void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final db = AppDatabase.open();
  final syncService = SyncService(db: db, baseUrl: 'https://api.example.com');

  runApp(
    MultiProvider(
      providers: [
        Provider<AppDatabase>.value(value: db),
        Provider<TodoRepository>.value(value: TodoRepository(db)),
        ChangeNotifierProvider<SyncService>.value(value: syncService),
      ],
      child: const MyApp(),
    ),
  );
}
```

### Riverpod Variant

```dart
final appDatabaseProvider = Provider<AppDatabase>((ref) {
  final db = AppDatabase.open();
  ref.onDispose(db.close);
  return db;
});

final syncServiceProvider = ChangeNotifierProvider<SyncService>((ref) {
  return SyncService(
    db: ref.watch(appDatabaseProvider),
    baseUrl: 'https://api.example.com',
  );
});
```

---

## 3. StreamBuilder for Reactive Data

Drift `watch()` returns a `Stream` that updates automatically — both on local writes and on pull from the server:

```dart
class TodoListBody extends StatelessWidget {
  const TodoListBody({super.key});

  @override
  Widget build(BuildContext context) {
    final repo = context.read<TodoRepository>();
    return StreamBuilder<List<Todo>>(
      stream: repo.watchAll(),
      builder: (context, snapshot) {
        if (snapshot.connectionState == ConnectionState.waiting) {
          return const Center(child: CircularProgressIndicator());
        }
        if (snapshot.hasError) {
          return Center(child: Text('Error: ${snapshot.error}'));
        }
        final todos = snapshot.data ?? [];
        if (todos.isEmpty) {
          return const Center(child: Text('No records'));
        }
        return ListView.builder(
          itemCount: todos.length,
          itemBuilder: (context, index) => TodoCard(todo: todos[index]),
        );
      },
    );
  }
}
```

The `watchAll()` method filters deleted records using `deletedAt.isNull() & deletedAtLocal.isNull()` and returns a stream via `.watch()`.

An item's sync badge — synced, waiting, stuck, waiting for a conflict
decision — follows `engine.watchOutboxEntry('todos', todo.id)`, and a
"3 changes waiting" line `engine.watchPendingPushCount(kinds: engine.kinds)`;
see [The Outbox as an App Shows It](./sync-engine.md#the-outbox-as-an-app-shows-it).

---

## 4. Sync on Application Lifecycle

A `WidgetsBindingObserver` triggers sync when the app returns from the background and stops auto-sync when it goes to the background:

```dart
class SyncLifecycleObserver extends StatefulWidget {
  const SyncLifecycleObserver({super.key, required this.child});
  final Widget child;

  @override
  State<SyncLifecycleObserver> createState() => _SyncLifecycleObserverState();
}

class _SyncLifecycleObserverState extends State<SyncLifecycleObserver>
    with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    final sync = context.read<SyncService>();
    sync.sync().ignore();
    sync.startAuto(interval: const Duration(minutes: 5));
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final sync = context.read<SyncService>();
    switch (state) {
      case AppLifecycleState.resumed:
        sync.sync().ignore();
        sync.startAuto(interval: const Duration(minutes: 5));
      case AppLifecycleState.paused:
        sync.stopAuto();
      default:
        break;
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
```

Usage:

```dart
MaterialApp(
  home: const SyncLifecycleObserver(child: TodoListScreen()),
)
```

`AppLifecycleSyncHandler` from `sync_socket_wake_listener` (section 6) packages
the resume half of this observer: back on screen it syncs and, given
`autoSyncInterval`, restarts the automatic sync, which it stops while the app is
hidden. It does nothing when it starts — the first sync and `startAuto()` stay
the app's. It treats `inactive` — a glance at Control Center, the app switcher —
as still on screen, and leaves an engine that was disposed alone.

---

## 5. Sync on Network Connectivity

`connectivity_plus` triggers sync when the network is restored:

```dart
class ConnectivitySyncObserver extends StatefulWidget {
  const ConnectivitySyncObserver({super.key, required this.child});
  final Widget child;

  @override
  State<ConnectivitySyncObserver> createState() =>
      _ConnectivitySyncObserverState();
}

class _ConnectivitySyncObserverState extends State<ConnectivitySyncObserver> {
  late final StreamSubscription<List<ConnectivityResult>> _sub;
  bool _wasOffline = false;

  @override
  void initState() {
    super.initState();
    _sub = Connectivity().onConnectivityChanged.listen((results) {
      final isOffline = results.contains(ConnectivityResult.none);
      if (_wasOffline && !isOffline) {
        context.read<SyncService>().sync().ignore();
      }
      _wasOffline = isOffline;
    });
  }

  @override
  void dispose() {
    _sub.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
```

Combining: `SyncLifecycleObserver > ConnectivitySyncObserver > SyncErrorListener > TodoListScreen`.

`NetworkSyncHandler` from `sync_socket_wake_listener` (section 6) is this
observer, packaged; it also asks `checkConnectivity()` on start, so an app
that starts offline syncs on its first connection.

---

## 6. Live Updates — Sync When the Server Says So

Sync is a pull: a change made on another device arrives at this one's next
sync. `sync_socket_wake_listener` keeps a connection to a server that says
*which kind* changed, and answers with the engine's normal pull — within about
a second, while the app is on screen. No data travels over the socket, so
paging, tombstones and conflicts stay on the pull's code path.

```dart
// A plain WebSocket feed. The server authenticates the upgrade and sends a
// user only the changes of their own rows (a room per user):
final live = SocketWakeListener<AppDatabase>.channel(
  channel: WebSocketWakeChannel(
    url: Uri.parse('wss://api.example.com/ws'),
    // Asked before every connection: a renewed token is the one the next
    // handshake carries. The query is the one place a browser can put it,
    // and a URL ends up in access logs: give it a short-lived ticket where
    // the server can hand one out (Security, "Live feed tokens").
    authProvider: () async =>
        WebSocketAuth(query: {'token': await getAuthToken()}),
    parse: (message) {
      final frame = jsonDecode(message! as String) as Map<String, Object?>;
      final kind = frame['kind'];
      return frame['type'] == 'changed' && kind is String
          // The record and the device that wrote it, when the server says:
          // `onWakeEvent` hands them over, to skip the wake of a write of
          // this device's own (`event.onlyFrom(thisDevice)`).
          ? WakeMessage(
              kind,
              id: frame['id'] as String?,
              device: frame['device'] as String?,
            )
          : null;
    },
  ),
  engine: engine,
  // Refused: the token expired or was revoked. Renew it here; the listener
  // connects again when this returns. Keep it quick: nothing connects while
  // it runs.
  onRefused: (_) => refreshAuthToken(),
);

// Or socket.io: `sync:wake` events carrying {"kind": "todos"}, emitted to a
// room per user after the write is committed.
final live = SocketWakeListener<AppDatabase>(
  urlProvider: () async => 'https://api.example.com',
  pathProvider: () async => '/realtime.io',
  authProvider: () async => {'Authorization': 'Bearer ${await getAuthToken()}'},
  authStateChanges: signedIn, // must emit the current state on listen
  engine: engine,
  onRefused: (_) => refreshAuthToken(),
);

await live.start();
```

`SocketWakeListener.channel` takes `authStateChanges` as well. Without it the
listener counts as signed in — right for an app that builds one listener per
signed-in user and disposes it at sign-out; a listener that outlives a sign-out
needs the stream. To skip the wake of a write of this device's own, give
`onWakeEvent` instead of the default (see the package README).

- Connected while signed in and on screen; closed when the app is hidden, and
  opened again — with a catch-up sync — when it is shown.
- A burst of wakes is one pull per kind; wakes that arrive while that kind is
  syncing cause one more pull after it.
- A refused sign-in — `unauthorized` in `live.status` — is an expired or
  revoked token, and asking again with the same one gets the same answer. Give
  `onRefused` and renew the token there: the listener connects again as soon as
  it returns, asking `authProvider` anew. Without it a refusal is retried with
  backoff, which helps only when something else renews the token.
- Server kicks and lost connections are retried with backoff. `live.status`
  says where the connection stands (its `state`: `connected`, `reconnecting`,
  `unauthorized`, …) and why.

The same package has the observers of sections 4 and 5:

```dart
engine.startAuto(interval: const Duration(minutes: 5)); // the handler only restarts it
final lifecycle = AppLifecycleSyncHandler<AppDatabase>(
  engine: engine,
  autoSyncInterval: const Duration(minutes: 5), // stopped while hidden
)..start();
final network = NetworkSyncHandler<AppDatabase>(engine: engine);
await network.start(); // asks checkConnectivity() once
```

The listener and both handlers take the engine's database type, with the
engine's bound (`DB extends SyncDatabaseMixin`): `AppDatabase` here, and
`SyncDatabaseMixin` for a listener made without an engine.

The package README describes the server side of both connections and what can
and cannot happen while the app is in the background.

---

## 7. Pull-to-Refresh

```dart
Scaffold(
  body: StreamBuilder<List<Todo>>(
    stream: repo.watchAll(),
    builder: (context, snapshot) {
      final todos = snapshot.data ?? [];
      return RefreshIndicator(
        onRefresh: () async {
          try {
            await context.read<SyncService>().sync();
          } on SyncException catch (_) {
            // Error handled in SyncService
          }
        },
        child: ListView.builder(
          itemCount: todos.length,
          itemBuilder: (context, i) => TodoCard(todo: todos[i]),
        ),
      );
    },
  ),
)
```

For an empty list, wrap the placeholder in a `ListView` — `RefreshIndicator` requires a scrollable child.

---

## 8. Sync Status Indicator in AppBar

```dart
class SyncStatusIndicator extends StatelessWidget {
  const SyncStatusIndicator({super.key});

  @override
  Widget build(BuildContext context) {
    return Consumer<SyncService>(
      builder: (context, sync, _) {
        return Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            _SyncBadge(status: sync.status),
            const SizedBox(width: 8),
            if (sync.isSyncing)
              const SizedBox(
                width: 24, height: 24,
                child: CircularProgressIndicator(strokeWidth: 2),
              )
            else
              IconButton(
                icon: const Icon(Icons.sync),
                tooltip: 'Synchronize',
                onPressed: () async {
                  try {
                    final stats = await sync.sync();
                    if (context.mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
                        content: Text('${stats.pushed} pushed, ${stats.pulled} pulled'),
                      ));
                    }
                  } catch (_) {
                    if (context.mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
                        content: Text('Error: ${sync.error}'),
                        backgroundColor: Theme.of(context).colorScheme.error,
                      ));
                    }
                  }
                },
              ),
          ],
        );
      },
    );
  }
}

// _SyncBadge -- colored badge with status (idle/syncing/error). A full
// implementation, with the count of open conflicts beside it:
// example/docs_example/lib/features/sync/widgets/sync_status_pill.dart
```

---

## 9. Error Handling and SnackBar Notifications

```dart
class SyncErrorListener extends StatefulWidget {
  const SyncErrorListener({super.key, required this.child});
  final Widget child;

  @override
  State<SyncErrorListener> createState() => _SyncErrorListenerState();
}

class _SyncErrorListenerState extends State<SyncErrorListener> {
  late final StreamSubscription<SyncEvent> _sub;

  @override
  void initState() {
    super.initState();
    _sub = context.read<SyncService>().events.listen(_onEvent);
  }

  void _onEvent(SyncEvent event) {
    if (!mounted) return;
    switch (event) {
      case SyncErrorEvent(:final error):
        _showError(_formatError(error));
      case OperationFailedEvent(:final kind, :final entityId):
        _showError('Failed to push $kind/$entityId');
      case SyncCompleted(:final stats):
        if (stats != null && stats.errors > 0) {
          _showWarning('Sync: ${stats.errors} errors');
        }
      default:
        break;
    }
  }

  String _formatError(Object error) => switch (error) {
    NetworkException() => 'No connection to server',
    TransportException(:final statusCode) when statusCode == 401 =>
      'Session expired',
    TransportException(:final statusCode)
        when statusCode != null && statusCode >= 500 =>
      'Server error ($statusCode)',
    MaxRetriesExceededException() => 'Server unavailable',
    ParseException() => 'Invalid data from server',
    _ => 'Sync error',
  };

  void _showError(String msg) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(msg),
      backgroundColor: Theme.of(context).colorScheme.error,
      action: SnackBarAction(
        label: 'Retry',
        textColor: Colors.white,
        onPressed: () => context.read<SyncService>().sync().ignore(),
      ),
    ));
  }

  void _showWarning(String msg) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(msg),
      backgroundColor: Colors.orange,
    ));
  }

  @override
  void dispose() {
    _sub.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
```

### Error Handling on User Actions

```dart
Future<void> _saveTodo(BuildContext context) async {
  await context.read<TodoRepository>().create(title: 'New task');
  if (!context.mounted) return;
  try {
    await context.read<SyncService>().sync();
  } on NetworkException {
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Saved. Will sync when connected.')),
    );
  } on SyncException {
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Saved locally.')),
    );
  }
}
```

---

## 10. Dispose — Cleanup Order

```
1. StreamSubscription.cancel()  -- stop listening to events
2. SyncEngine.dispose()         -- stop timer + close stream controller
3. Database.close()             -- close DB connection (last)
```

`SyncEngine.dispose()` **does not close** the database and **does not await** completion of the current `sync()`.

**Provider** — `ChangeNotifierProvider(create: …)` disposes what it created; `ChangeNotifierProvider.value`, as in section 2, does not: dispose the service yourself, which disposes the engine. The DB at the `main()` level does not need to be closed explicitly.

**Riverpod** — `ChangeNotifierProvider` disposes the notifier when the provider is destroyed:

```dart
final syncServiceProvider = ChangeNotifierProvider<SyncService>((ref) {
  return SyncService(db: ref.watch(appDatabaseProvider), baseUrl: url);
});
```

**Account switching:** `stopAuto()` -> wait for the sync under way -> `dispose()` -> `db.close()` -> open the next user's own database -> `db.claimSyncOwner(userId)` -> create a new SyncService, its engine made with `owner: userId` -> `sync()` -> `startAuto()`. The claim refuses a database another user claimed first with a `DatabaseOwnerException` (close it and open the right one); see [Users](./sync-engine.md#users).

A wake listener and the lifecycle and network handlers belong to one engine:
dispose them with it and build new ones for the next user's engine. A
listener that finds its engine disposed stops by itself, and a lifecycle
handler leaves it alone; a network handler does not check — dispose it, or its
next sync fails with a `StateError` (to its `onError`).

---

## 11. On the Web: Where the Database Lives

`drift_flutter` picks the most reliable storage the browser offers — OPFS in
a shared worker, OPFS with locks, IndexedDB in a shared worker — and falls
back to IndexedDB **without** a shared worker (`unsafeIndexedDb`), or to
memory (`inMemory`), when the browser has nothing better. It only `print`s
that choice. For an offline-first app the choice matters: the outbox is in
that database, and so is every change not sent yet. Ask for it with
`DriftWebOptions.onResult`:

```dart
final storage = ValueNotifier<WasmStorageImplementation?>(null);

final webOptions = DriftWebOptions(
  sqlite3Wasm: Uri.parse('sqlite3.wasm'),
  driftWorker: Uri.parse('drift_worker.js'),
  onResult: (result) {
    storage.value = result.chosenImplementation;
    if (result.missingFeatures.isNotEmpty) {
      debugPrint('drift: ${result.chosenImplementation}, missing '
          '${result.missingFeatures}');
    }
  },
);

final db = AppDatabase(driftDatabase(name: 'app', web: webOptions));
```

What to tell the user:

| `chosenImplementation` | What it means | What to say |
|---|---|---|
| `opfsShared`, `opfsLocks`, `sharedIndexedDb` | Stored, and safe with the app open in several tabs | Nothing |
| `unsafeIndexedDb` | Stored, but two tabs writing at once can overwrite each other's writes (no shared worker to serialize them) | "Keep the app open in one tab" — and let only one tab write and sync (see [Troubleshooting](./troubleshooting.md#11-two-engines-on-one-database-web-tabs-isolates)) |
| `inMemory` | **Nothing is stored.** A reload loses every change not sent yet, and the next start is a full resync | A visible warning: "This browser can't keep your data — changes are lost when you close the tab unless you are online". Send right away (`SyncConfig(pushOnEnqueue: true)`), and consider refusing edits while offline |

A browser that runs out of storage fails a write with a `QuotaExceededError`;
it reaches you as the exception of that write. On `engine.events`, a pulled row
the database refuses arrives as a `SyncErrorEvent` whose error is a
`DatabaseException` ("could not be stored") with the browser's error as its
`cause`, counted in `SyncStats.errors`, and a page that cannot be committed
ends its run with a `SyncErrorEvent`. Say that space ran out rather than showing a generic sync
error.

---

## Project Structure

```
lib/
  main.dart                          database/database.dart
  database/tables/todos.dart         models/todo.dart
  repositories/todo_repository.dart  services/sync_service.dart
  ui/screens/todo_list_screen.dart
  ui/widgets/  sync_status_indicator | sync_error_listener
               sync_lifecycle_observer | connectivity_sync_observer
```
