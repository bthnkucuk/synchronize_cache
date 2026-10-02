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
  // Refused: the token expired or was revoked. Renew it here; the listener
  // connects again when this returns, asking authProvider for the new one.
  onRefused: (reason) => tokens.refresh(),
);
await live.start();
// …
await live.dispose();
```

Keep `onRefused` quick and let it fail rather than hang: nothing connects while
it runs. When it throws, the error reaches `onError` and the listener connects
all the same.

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

`SocketWakeListener.channel` takes `authStateChanges` as well. Without it the
listener counts as signed in — right for an app that builds one listener per
signed-in user and disposes it at sign-out; a listener that outlives a sign-out
needs the stream.

What the server does:

- **Authenticates the upgrade.** Read the credentials from the query
  (`WebSocketAuth.query`, the one way a browser can sign in a WebSocket) or,
  on dart:io, from the headers (`WebSocketAuth.headers`); `authProvider` is
  asked again before every connection, so a renewed token is the one the
  next handshake carries. A URL is written into the access logs of the
  server and of every proxy on the way: for the query, hand out a ticket
  that is good for one connection and a minute rather than the token every
  request carries (`docs/security.md`, "Live feed tokens"). Refuse by accepting the upgrade and closing with
  4401, 4403 or 1008 (policy violation); every platform reads that as a
  refusal. Answering the upgrade with HTTP 401 or 403 counts as one on dart:io
  only: a browser does not tell the page why a handshake failed, so a web build
  sees a lost connection, retries it with backoff and never calls `onRefused`.
  A refusal is `unauthorized` — renewed through `onRefused`, or retried with
  backoff. Any other close is retried with backoff and followed by a catch-up.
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
  wss.handleUpgrade(req, socket, head, (ws) => {
    // A browser cannot read the status of a refused upgrade; it reads this.
    if (!user) return ws.close(4401, 'not signed in');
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

The example backend's `GET /ws` (`example/backend/routes/ws.dart`)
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
    if (!engine.kinds.contains(event.kind)) return; // not this engine's kind
    if (event.onlyFrom(thisDevice)) return; // nothing changed elsewhere
    await engine.sync(
      pushKinds: {event.kind},
      pullKinds: {event.kind},
      trigger: SyncTrigger.wake,
    );
  },
);
```

`onWakeEvent` stands for `onWake`; give at most one of them — both is an
`ArgumentError`. Yours is called for every kind the server names, also one this
engine does not sync, which `engine.sync` refuses with an `ArgumentError`: check
`engine.kinds`, as the default does. A wake fed in through `wake(kind)` names no
device, so `onlyFrom` is false for it. Naming the device is the server's job:
send it with every write — `RestTransport` takes a `client`, and an
`http.BaseClient` that sets a header such as `X-Device-Id` is enough — and put
it into the wake. A wake that arrived before a catch-up started is part of the
catch-up, not of a later event. The
example app follows it this way
(`example/docs_example/lib/features/sync/cubit/live_updates.dart`), reading the
`hello` count from `channel.messages` on the same connection. `pingInterval`
(dart:io only) lets the client notice a connection that died without a close;
a browser keeps its connection alive by itself.

### Options

Both constructors take `engine`, `onWake` or `onWakeEvent`, `onRefused`,
`debounce` (300 ms), `reconnectionDelay` (2 s) and `reconnectionDelayMax`
(20 s), `logger` and `onError`. The default constructor adds socket.io's
`transports` (`['websocket']`); its `reconnectInterval` is deprecated and
ignored. `SocketWakeListener.channel` adds `catchUp`, `randomizationFactor`
(0.5, the jitter of the listener's retries) and an optional
`authStateChanges`, and its `engine` is optional — without one, `onWake` (or
`onWakeEvent`) and `catchUp` are required. For socket.io with a catch-up of
your own, give `.channel` a `SocketIoWakeChannel(urlProvider: …,
pathProvider: …, authProvider: …)`: the channel's `reconnectionDelay` and
`reconnectionDelayMax` bound socket.io's backoff, the listener's its own.

### What the listener does

| | |
|---|---|
| **Connects** | while started, signed in and on screen. `inactive` is on screen — a Control Center glance, the app switcher or a system dialog cost nothing. `hidden`, `paused` and `detached` close the connection; showing the app opens it again. A sign-in event opens a fresh connection even while one is up, so the handshake carries the new user's credentials. |
| **Catches up** | after every connect and reconnect: `catchUp` (`SocketWakeListener.channel`), by default `engine.sync(trigger: SyncTrigger.wake)`. A connection that flaps catches up once. |
| **Wakes** | are collected for `debounce` (300 ms) after the first one, then `onWake` (or `onWakeEvent`, with what woke it) runs once per kind — by default `engine.sync(pushKinds: {kind}, pullKinds: {kind}, trigger: SyncTrigger.wake)`, and nothing for a kind the engine does not sync (`engine.kinds`). One handshake is one `connected` and one catch-up, however soon its first frame arrives. A kind never runs twice at once; wakes that arrive during its run cause exactly one more run after it. The engine joins a caller to a run of the same kind that is already going, and that run may have pulled before the change. |
| **Reconnects** | A dropped transport that socket.io retries is left to socket.io and its backoff. A kick, an auth provider that throws and a closed WebSocket are retried by the listener: `reconnectionDelay`, doubling up to `reconnectionDelayMax`, with jitter; back to the start once a connection has held for `reconnectionDelayMax`. Nothing is retried while the app is not on screen. `retryNow()` connects at once instead of waiting for a retry of the listener's own (`status.value.retryIn` says when that is due) — after the app renewed the token by other means, or when the network is back. It does nothing while connected or connecting — socket.io retrying a dropped transport included — while `onRefused` runs, or while the connection is not wanted. |
| **Refused credentials** | A refusal (`4401`, `4403`, `1008`, a refused handshake — socket.io, and a WebSocket upgrade on dart:io) is an expired or revoked sign-in: asked again with the same token, the server answers the same. With `onRefused` the listener calls it — renew the credentials there — and connects again as soon as it returns, asking `authProvider` anew; a refusal that follows a renewal without a connection that held (for `reconnectionDelayMax`) in between waits for the backoff before it renews again — also when the server finishes the handshake and then closes with 4401. Without `onRefused` a refusal is retried with backoff, which helps when something else renews the token `authProvider` reads. |
| **Tells the app** | `status` — a `ValueListenable<WakeLinkStatus>` whose `state` is a `WakeLinkState` (`off`, `connecting`, `connected`, `reconnecting` or `unauthorized`), with `reason` and `retryIn`, the wait before the listener's next attempt of its own. `logger` gets a line per event; `onError` gets what the listener survived, a refusal as a `WakeRefusedException`. |
| **Stops** | by itself when it finds its engine disposed. |

`live.wake('todos')` feeds a wake that arrived some other way — a push
message the app receives while in the foreground — into the same collection.

### Another transport

Implement `WakeChannel`: `events`, a broadcast stream — the listener subscribes
on every `start()`; `connect()`, which does nothing while the connection is open
or opening and reports a failure as a `WakeChannelDisconnected` instead of
throwing; and `disconnect()`, which reports nothing.
Report `WakeChannelConnected`, `WakeReceived`, `WakeChannelError`, and
`WakeChannelDisconnected(reason, retrying: …, refused: …)` — `retrying: true`
only when the transport is already trying again by itself. Everything else is
the listener's.

## Back on screen: `AppLifecycleSyncHandler`

```dart
engine.startAuto(interval: const Duration(minutes: 5));
final lifecycle = AppLifecycleSyncHandler<AppDatabase>(
  engine: engine,
  autoSyncInterval: const Duration(minutes: 5),
)..start();
```

When the app is shown again after being hidden, the handler runs
`engine.sync(trigger: SyncTrigger.auto)`. `start()` only begins to listen: it
neither syncs nor starts a timer. Given `autoSyncInterval`, the handler stops
the engine's automatic sync while the app is hidden and starts it again at that
interval after the catch-up; start it yourself when the app launches
(`engine.startAuto(interval: …)`). Without it, the app's own `startAuto` is left
alone. `onResume` / `onPause` replace the defaults, the catch-up and the timer
with them; they run once per show and once per hide, and `inactive` is on screen
here too. `onError` hears about a catch-up that failed. An engine that was
disposed is left alone — the default `onResume` detaches the handler instead of
syncing or arming a timer.

## Back online: `NetworkSyncHandler`

```dart
final network = NetworkSyncHandler<AppDatabase>(engine: engine);
await network.start();
```

Runs `engine.sync(trigger: SyncTrigger.auto)` (or `onReconnect`) when a connection appears after a
period without one; whether the device starts offline is asked once, on
`start()`. A connection type is a hint, not a promise that the server can be
reached — a captive portal is Wi-Fi too — and the sync it starts finds out.

`onReconnect` replaces the default sync, and `onError` — on this handler and on
`AppLifecycleSyncHandler` — hears about a sync that failed; without it the
failure shows only on `engine.events`. `start()` returns a `Future` that
completes once the first `checkConnectivity()` has answered. Unlike the listener
and the lifecycle handler, this handler does not notice a disposed engine:
dispose it with the engine. To have the live feed back with the network too,
call `live.retryNow()` from `onReconnect`:

```dart
final network = NetworkSyncHandler<AppDatabase>(
  engine: engine,
  onReconnect: () async {
    live.retryNow();
    await engine.sync(trigger: SyncTrigger.auto);
  },
);
```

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
