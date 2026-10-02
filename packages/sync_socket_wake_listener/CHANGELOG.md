# Changelog

All notable changes to this project will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.0.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

### Breaking

- **Requires `offline_first_sync_drift` 0.3.0** (`^0.3.0`). With it,
  `SocketWakeListener`, `NetworkSyncHandler` and `AppLifecycleSyncHandler`
  take `DB extends SyncDatabaseMixin` — the engine's own bound — instead of
  `DB extends GeneratedDatabase`. A concrete database type
  (`SocketWakeListener<AppDatabase>`) needs no change; a listener made with
  the type argument `GeneratedDatabase` — an engine-less `.channel(…)`, a
  mocked `SyncEngine<GeneratedDatabase>` in a test — takes
  `SyncDatabaseMixin` instead. The package no longer depends on `drift`
  itself.

### Added

- **`onWakeEvent` and `WakeEvent`: what woke a kind, the device that wrote
  it included.** `WakeMessage(kind, {id, device})` carries the record and the
  device a wake names; `SocketIoWakeChannel` reads `id` and `device` from the
  payload, and a `WebSocketWakeChannel`'s parser passes them on (the example
  backend's `changed` frame names the device now). `SocketWakeListener(
  onWakeEvent: …)` — both constructors — is called instead of `onWake` with a
  `WakeEvent`: the kind and the wakes of the burst, with `id` and `device`
  when all name the same one and `onlyFrom(device)`, so that an app skips
  the wake of its own write by the device instead of comparing versions (the
  docs app's F11). A wake a catch-up took in is not handed to a later event.
  Give `onWake` or `onWakeEvent`; both is an `ArgumentError`.
  `WakeMessage` equality covers `id` and `device`.
- **`onRefused` and `retryNow()`: a refused sign-in is renewed, not retried
  as it is** (QA F4, WK-1). A refusal — a `4401`, a `4403`, a refused
  handshake — was retried with backoff with whatever `authProvider` handed
  out, which for an expired token was the same token: the docs app's live
  updates were refused every 15–30 s for 11 minutes, and nothing on screen
  said why. `SocketWakeListener(onRefused: …)` (both constructors) is called
  with the server's words on a refusal — renew the credentials there — and
  the listener connects again as soon as it returns (also when it throws,
  which is reported to `onError`), asking `authProvider` anew. A refusal that
  follows a renewal without a connection that held (for
  `reconnectionDelayMax`) in between waits for the backoff before it renews
  again, so a server that keeps refusing costs one renewal per backoff, not a
  loop — also one that finishes the handshake and then closes with 4401, as
  the example backend does. The status is `unauthorized` meanwhile.
  Without `onRefused` nothing changes: retried with backoff.
  `SocketWakeListener.retryNow()` connects at once instead of waiting for
  the retry that is due — after the app renewed the token by other means, or
  when the network is back; it does nothing while connected, connecting,
  renewing, or not wanted.

- **`WakeChannel`: the wire, apart from the policy.** `SocketWakeListener`
  keeps deciding when to connect, collecting wakes, retrying, following the
  app lifecycle, catching up and telling the app; a channel only connects,
  disconnects and reports what arrives. Two ship with the package:
  `SocketIoWakeChannel` — the socket.io contract as before (`sync:wake` with
  `{"kind"}`, a room per user, the auth payload of `authProvider`) — and
  `WebSocketWakeChannel` for a plain WebSocket feed: the app's parser reads
  the frames, credentials go in the query and, on dart:io, the headers, and
  `pingInterval` notices a connection that died without a close. It speaks
  the example backend's `GET /ws` as it is. `SocketWakeListener.channel(...)`
  takes any channel; the default constructor is socket.io, as before.
- `SocketWakeListener.status`: a `ValueListenable<WakeLinkStatus>` — `off`,
  `connecting`, `connected`, `reconnecting` or `unauthorized`, with the reason
  and the time to the next retry. Also `wake(kind)`, for a wake that arrives
  some other way, and the `debounce`, `catchUp` and `randomizationFactor`
  options.
- `AppLifecycleSyncHandler.autoSyncInterval`; `onError` on
  `AppLifecycleSyncHandler` and `NetworkSyncHandler`.
- README and LICENSE.

### Changed

- **The default `onWake` leaves a kind the engine does not sync alone.** An
  engine syncs its own kinds only (`SyncEngine.kinds`, the engine's next
  release), and naming another kind to it is an `ArgumentError`. A wake for
  such a kind — another engine's on the same database, a feature this app
  does not have — used to run an empty sync; now it is logged and nothing
  runs. An `onWake` of your own is called for every kind, as before.
- **Every sync says what started it** (`SyncTrigger`, from the engine's
  next release): the default `onWake` and the catch-up after a connect pass
  `trigger: SyncTrigger.wake`, and `AppLifecycleSyncHandler` and
  `NetworkSyncHandler` pass `SyncTrigger.auto`, so an app's log and status
  line can tell them from a sync the user asked for. Needs the
  `offline_first_sync_drift` release that has `SyncTrigger`; the dependency
  is raised to it when that is published.
- README: the plain-WebSocket example says what the server has to do — the
  upgrade authenticated from `WebSocketAuth` and a room per user, with a
  Node sketch — instead of pointing at a feed that sends every write to
  every client.
- **Wakes are collected.** Wakes are gathered for `debounce` (300 ms) after
  the first one, then `onWake` runs once per kind: five writes in a burst are
  one pull, not five. A kind never runs twice at once, and wakes that arrive
  during its run cause exactly one more run after it — the engine joins a
  caller to a run of that kind that is already going, and that run may have
  pulled before the change.
- `onWake` is optional; the default pushes and pulls the woken kind.
- **`inactive` counts as on screen.** A glance at Control Center, the app
  switcher or a system dialog used to drop the socket and cost a handshake, an
  auth call and a full sync, twice with `AppLifecycleSyncHandler`. Now
  `hidden`, `paused` and `detached` close the connection and showing the app
  opens it; `AppLifecycleSyncHandler` calls `onResume` and `onPause` once per
  show and hide.
- **`AppLifecycleSyncHandler` leaves the app's automatic sync alone.** It set
  the interval to 30 minutes on every resume. Without `autoSyncInterval` it
  now only catches up; with it, it stops the timer while the app is hidden and
  restarts it at that interval after the catch-up.
- **No timer re-creates the socket any more.** The 60-second timer is gone
  (`reconnectInterval` is deprecated and ignored); it also reset socket.io's
  backoff on every tick. A dropped transport is socket.io's to retry; a kick,
  a refusal, a failing auth provider and a closed WebSocket are retried by the
  listener, from `reconnectionDelay` doubling to `reconnectionDelayMax` with
  jitter, and back to the start once a connection has held.
- The listener stops by itself when it finds its engine disposed. This uses
  `SyncEngine.isDisposed`, so it needs the offline_first_sync_drift release
  that adds it.
- `SocketWakeListener` and `AppLifecycleSyncHandler` are `final class`;
  `AppLifecycleSyncHandler` keeps state now and is no longer `@immutable` or
  `const`. `NetworkSyncHandler.start()` returns a `Future` (it asks for the
  current connectivity). `SocketErrorHandler` is an alias of the new
  `WakeErrorHandler`.

### Fixed

- **A second listener for the same host connected with the first one's
  credentials.** `socket_io_client` keeps one Manager per host and gave a new
  socket for it the first socket's options — its path and its auth callback,
  which could still hold the previous user's token — so after a switch of
  user the socket could join the old user's room and miss the new user's
  wakes. Every connection has a Manager of its own now.
- Resuming while signed out opened a socket, asked for credentials and ran a
  full sync; nothing happens now until a sign-in.
- A `sync:wake` sent with an acknowledgement (or with several arguments) was
  dropped as malformed. It is delivered and acknowledged.
- A kick by the server and a refusal by its connection middleware were
  recovered only by the 60-second timer, and a refusal was never reported.
  Both are retried with backoff now; a refusal reads `unauthorized` in
  `status` and reaches `onError` as a `WakeRefusedException`.
- An auth provider that threw left a half-open socket: the transport up, the
  namespace never connected, nothing retried. It is reported and retried.
- Setting up the socket was not single-flight: sign-in events, resumes and
  timer ticks that overlapped could leave a live socket nobody tracked, and a
  `dispose()` during setup brought one back.
- Retries and reconnects went on while the app was in the background.
- `AppLifecycleSyncHandler` with a disposed engine armed a timer that fired
  into it for as long as the app lived, and threw an unhandled error. Such an
  engine is left alone now, and the handler detaches.
- `start()` twice registered two observers (`AppLifecycleSyncHandler`) or
  two subscriptions (`NetworkSyncHandler`), and `dispose()` removed one.
- `NetworkSyncHandler` missed the first connection of an app that started
  offline, when the stream did not report the initial state. It asks
  `checkConnectivity()` on start.
- A failing sync started by either handler was an unhandled asynchronous
  error; it goes to `onError`.

### Security

- **A failed handshake's reason leaves out the values the URL carried**
  (security pass, 2026-10-02). On dart:io a WebSocket handshake that is not
  upgraded fails with "Connection to 'http://host/ws?token=…' was not
  upgraded to websocket": a feed signed in with `WebSocketAuth.query` — the
  one way a browser can, and what apps pass on every platform — had its
  token in `WakeChannelDisconnected.reason`, the listener's `status`, its
  `logger` and `onError` whenever a proxy or the server answered the upgrade
  with an error. `WebSocketWakeChannel` cuts the query's values out, as given
  and as a URL encodes them. `WebSocketAuth.query`'s documentation says what
  a URL is exposed to, and what to send instead where the server can.
- **What is kept of a flood of wakes is bounded.** Every wake of a kind was
  kept for its next run: a feed that woke a kind a hundred thousand times
  while a run was going handed the next one a hundred thousand wakes, all
  held in memory meanwhile; and every kind named in a burst set off a run of
  its own — ten thousand at once for ten thousand kinds. Now at most 1000
  wakes of a kind are kept, and one wake that names neither a record nor a
  device stands for the rest (`WakeEvent.onlyFrom` is false then: what was
  not kept may be anybody's); more than 256 kinds waiting at once are one
  catch-up.

## [0.2.0] - 2026-09-19

### Breaking

- The minimum SDKs are now Dart **3.13** and Flutter **3.47** (were 3.7 / 3.22).
- Requires `offline_first_sync_drift: ^0.2.0`.

### Changed

- `AppLifecycleSyncHandler` is `@immutable` and has a `const` constructor.
- Constructors use private named parameters; call sites keep the public names.
- Dependencies: `connectivity_plus` ^7.3.1, `socket_io_client` ^3.1.6,
  `drift` ^2.35.0; adds `meta`.

## [0.1.0]

- Initial version: `SocketWakeListener`, `AppLifecycleSyncHandler` and
  `NetworkSyncHandler`.
