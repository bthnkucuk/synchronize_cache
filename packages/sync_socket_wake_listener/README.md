# sync_socket_wake_listener

Wakes an [offline_first_sync_drift](https://pub.dev/packages/offline_first_sync_drift)
`SyncEngine` when a sync is worth running:

- **when the server says a kind changed** — over socket.io or a plain WebSocket;
- **when the app comes back on screen**;
- **when the network comes back.**

Sync in offline_first_sync_drift is a pull: a change made on device A reaches
device B at B's next sync. While the app is open, this package makes "next"
mean "within about a second" — without carrying data over the socket. A wake
says *which kind* changed; the engine's normal pull does the rest, so paging,
tombstones and conflicts stay on the one code path that knows about them.

## Installation

```yaml
dependencies:
  sync_socket_wake_listener: ^0.2.0
```

## Live updates: `SocketWakeListener`

The listener is the policy — when to connect, collecting wakes, retrying, the
app lifecycle, the catch-up sync, telling the app. A `WakeChannel` is the
wire. Two ship with the package.

### Over socket.io (the default constructor)

```dart
final live = SocketWakeListener<AppDatabase>(
  urlProvider: () async => 'https://api.example.com',
  pathProvider: () async => '/realtime.io',
  // Asked on every handshake, socket.io's own reconnects included.
  authProvider: () async => {'Authorization': 'Bearer ${await tokens.current()}'},
  // Must emit the current state to a new listener (FirebaseAuth's
  // authStateChanges does); otherwise the listener waits for the next change.
  authStateChanges: signedIn,
  engine: engine,
);
await live.start();
// …
await live.dispose();
```

What the server does:

- Checks the handshake's `auth` — whatever `authProvider` returned — in its
  connection middleware, and refuses with `next(new Error('…'))`. The listener
  reports `unauthorized`, renews through `onRefused` when it has one, and asks
  `authProvider` again.
- Puts the socket in a room per user (`uid:{user_id}`) and, **after** a write is
  committed, emits `sync:wake` with `{"kind": "<kind>"}` to that room. An
  acknowledgement may be requested; the listener sends it on arrival.
- Disconnects a socket (`socket.disconnect(true)`) to have it come back with
  fresh credentials; the listener reconnects with backoff.
- Does not replay what a disconnected client missed — nothing has to: the
  listener catches up after every connect.

```js
io.use(async (socket, next) => {
  const user = await verify(socket.handshake.auth.Authorization);
  if (!user) return next(new Error('not authorized'));
  socket.data.userId = user.id;
  next();
});
io.on('connection', (socket) => socket.join(`uid:${socket.data.userId}`));

// After a write of `userId`'s todos is committed:
io.to(`uid:${userId}`).emit('sync:wake', { kind: 'todos' });
```

### Over a plain WebSocket

```dart
final live = SocketWakeListener<AppDatabase>.channel(
  channel: WebSocketWakeChannel(
    url: Uri.parse('wss://api.example.com/ws'),
    authProvider: () async =>
        WebSocketAuth(query: {'token': await tokens.current()}),
    parse: (message) {
      final frame = jsonDecode(message! as String) as Map<String, Object?>;
      final kind = frame['kind'];
      return frame['type'] == 'changed' && kind is String
          ? WakeMessage(kind)
          : null;
    },
    pingInterval: const Duration(seconds: 30),
  ),
  engine: engine,
);
```

What the server does:

- **Authenticates the upgrade.** Read the credentials from the query
  (`WebSocketAuth.query`, the one way a browser can sign in a WebSocket) or,
  on dart:io, from the headers (`WebSocketAuth.headers`); `authProvider` is
  asked again before every connection, so a renewed token is the one the
  next handshake carries. Refuse by answering the upgrade with HTTP 401 or
  403, or by closing with 1008 (policy violation), 4401 or 4403:
  `unauthorized` — renewed through `onRefused`, or retried with backoff. Any other close is retried with
  backoff and followed by a catch-up.
- **Sends a user only their own changes** — a room per user, as with
  socket.io. A feed that sends every write to every client tells each user
  when, and in which kind, everybody else writes; filtering on the client
  does not take that back.
- Sends frames in any format: `parse` turns a frame into a `WakeMessage`, or
  into `null` for one that is not a wake. `channel.messages` carries every
  frame as it arrived, for an app that shows more of the feed.

```js
// Node, with the `ws` package: authenticate the upgrade, one room per user.
const wss = new WebSocketServer({ noServer: true });
const rooms = new Map(); // userId -> Set<WebSocket>

server.on('upgrade', async (req, socket, head) => {
  const token = new URL(req.url, 'http://localhost').searchParams.get('token');
  const user = await verify(token);
  if (!user) {
    socket.end('HTTP/1.1 401 Unauthorized\r\n\r\n');
    return;
  }
  wss.handleUpgrade(req, socket, head, (ws) => {
    const room = rooms.get(user.id) ?? new Set();
    rooms.set(user.id, room.add(ws));
    ws.on('close', () => room.delete(ws));
  });
});

// After a write of `userId`'s todos is committed:
for (const ws of rooms.get(userId) ?? []) {
  ws.send(JSON.stringify({ type: 'changed', kind: 'todos' }));
}
```

The example backend's `GET /ws` (`example/todo_advanced/backend/routes/ws.dart`)
speaks this frame format: `{"type": "hello", "clients": 2}` when an app
connects, then `{"type": "changed", "kind": "todos", "id": "…", "device": "B", …}`
for a write — `device` is the `X-Device-Id` of the request that stored it.

### Skipping the wake of your own write

The server sends a write's wake to the writer too; it cannot know which of the
user's apps made it unless the write says. When the frame names the record and
the device (`WakeMessage(kind, id:, device:)` — `SocketIoWakeChannel` reads
`id` and `device` from the payload by itself), `onWakeEvent` gets them: a
`WakeEvent` with the wakes of the burst, and `onlyFrom(device)` says whether
all of them were this device's own:

```dart
final live = SocketWakeListener<AppDatabase>.channel(
  channel: WebSocketWakeChannel(
    url: feedUrl,
    parse: (message) {
      final frame = jsonDecode(message! as String) as Map<String, Object?>;
      final kind = frame['kind'];
      return frame['type'] == 'changed' && kind is String
          ? WakeMessage(
              kind,
              id: frame['id'] as String?,
              device: frame['device'] as String?,
            )
          : null;
    },
  ),
  engine: engine,
  onWakeEvent: (event) async {
    if (event.onlyFrom(thisDevice)) return; // nothing changed elsewhere
    await engine.sync(
      pushKinds: {event.kind},
      pullKinds: {event.kind},
      trigger: SyncTrigger.wake,
    );
  },
);
```

`onWakeEvent` stands for `onWake`; give one of the two. A wake that arrived
before a catch-up started is part of the catch-up, not of a later event. The
example app follows it this way
(`example/docs_example/lib/features/sync/cubit/live_updates.dart`), reading the
`hello` count from `channel.messages` on the same connection. `pingInterval`
(dart:io only) lets the client notice a connection that died without a close;
a browser keeps its connection alive by itself.

### What the listener does

| | |
|---|---|
| **Connects** | while started, signed in and on screen. `inactive` is on screen — a Control Center glance, the app switcher or a system dialog cost nothing. `hidden`, `paused` and `detached` close the connection; showing the app opens it again. A sign-in event opens a fresh connection even while one is up, so the handshake carries the new user's credentials. |
| **Catches up** | after every connect and reconnect: `catchUp`, by default `engine.sync(trigger: SyncTrigger.wake)`. A connection that flaps catches up once. |
| **Wakes** | are collected for `debounce` (300 ms) after the first one, then `onWake` (or `onWakeEvent`, with what woke it) runs once per kind — by default `engine.sync(pushKinds: {kind}, pullKinds: {kind}, trigger: SyncTrigger.wake)`, and nothing for a kind the engine does not sync (`engine.kinds`). One handshake is one `connected` and one catch-up, however soon its first frame arrives. A kind never runs twice at once; wakes that arrive during its run cause exactly one more run after it. The engine joins a caller to a run of the same kind that is already going, and that run may have pulled before the change. |
| **Reconnects** | A dropped transport that socket.io retries is left to socket.io and its backoff. A kick, an auth provider that throws and a closed WebSocket are retried by the listener: `reconnectionDelay`, doubling up to `reconnectionDelayMax`, with jitter; back to the start once a connection has held for `reconnectionDelayMax`. Nothing is retried while the app is not on screen. `retryNow()` connects at once instead of waiting for the retry that is due. |
| **Refused credentials** | A refusal (`4401`, `4403`, `1008`, a refused handshake) is an expired or revoked sign-in: asked again with the same token, the server answers the same. With `onRefused` the listener calls it — renew the credentials there — and connects again as soon as it returns, asking `authProvider` anew; a refusal that follows a renewal without a connection that held (for `reconnectionDelayMax`) in between waits for the backoff before it renews again — also when the server finishes the handshake and then closes with 4401. Without `onRefused` a refusal is retried with backoff, which helps when something else renews the token `authProvider` reads. |
| **Tells the app** | `status` — a `ValueListenable<WakeLinkStatus>`: `off`, `connecting`, `connected`, `reconnecting` or `unauthorized`, with the reason and the time to the next retry. `logger` gets a line per event; `onError` gets what the listener survived, a refusal as a `WakeRefusedException`. |
| **Stops** | by itself when it finds its engine disposed. |

`live.wake('todos')` feeds a wake that arrived some other way — a push
message the app receives while in the foreground — into the same collection.

### Another transport

Implement `WakeChannel`: an `events` stream and `connect()` / `disconnect()`.
Report `WakeChannelConnected`, `WakeReceived`, `WakeChannelError`, and
`WakeChannelDisconnected(reason, retrying: …, refused: …)` — `retrying: true`
only when the transport is already trying again by itself. Everything else is
the listener's.

## Back on screen: `AppLifecycleSyncHandler`

```dart
final lifecycle = AppLifecycleSyncHandler<AppDatabase>(
  engine: engine,
  autoSyncInterval: const Duration(minutes: 5),
)..start();
```

When the app is shown again after being hidden, the handler runs
`engine.sync(trigger: SyncTrigger.auto)`. Given `autoSyncInterval`, it owns the engine's automatic sync:
stopped while the app is hidden, restarted at that interval after the catch-up.
Without it, the app's own `startAuto` is left alone. `onResume` / `onPause`
replace the defaults; they run once per hide and once per show, and
`inactive` is on screen here too. An engine that was disposed is left alone —
the handler detaches instead of syncing or arming a timer.

## Back online: `NetworkSyncHandler`

```dart
final network = NetworkSyncHandler<AppDatabase>(engine: engine)..start();
```

Runs `engine.sync(trigger: SyncTrigger.auto)` (or `onReconnect`) when a connection appears after a
period without one; whether the device starts offline is asked once, on
`start()`. A connection type is a hint, not a promise that the server can be
reached — a captive portal is Wi-Fi too — and the sync it starts finds out.

## In the background

A socket lives only while the app is on screen. iOS suspends an app a few
seconds after it leaves the screen and may take its sockets away; Android
stops telling background apps about connectivity and holds their network
access in Doze. So the listener closes the connection when the app is hidden,
and connects and catches up when it is shown.

To sync an app that is not on screen, use what the platform offers: a silent
push (an FCM data message, an APNs background notification — low priority,
throttled, not guaranteed; a few an hour on iOS) or periodic work
(WorkManager, BGTaskScheduler). Their handler calls `engine.sync()`. This
package does not wrap them.

## Also exported

`serverManagedFields` and `stripServerManagedFields`: the fields a sync server
owns (`id`, `user_id`, `created_at`, …) and a helper that leaves them out of a
push payload.

## License

MIT — see [LICENSE](LICENSE).
