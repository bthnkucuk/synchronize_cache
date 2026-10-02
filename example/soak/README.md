# soak

Hours instead of seconds, hundreds of thousands of rows instead of fifty: a
harness that runs headless devices of the demo's schema against the demo
backend (`example/backend`) for as long as it is told, and reports where
memory grows, where a cliff is, and whether everything converged.

```sh
cd example/soak
fvm dart run soak --devices 4 --kinds 3 --minutes 30 --rate 1/s --feed ws \
  --faults 15m:60s --check-every 30m --report build/soak/run1
```

Every parameter has a default a CI smoke runs in under two minutes:
`fvm dart run soak` is two devices for one minute.

## What a run is

- **The backend**: `--backend auto` (the default) starts the demo backend with
  `dart_frog dev` on a free port (one start at a time on the machine, the lock
  file of the e2e tests) and stops it at the end; `dart_frog dev` regenerates
  `example/backend/.dart_frog/server.dart`, which git tracks, and the run puts
  the committed one back byte for byte. `--backend kinds` serves the demo
  backend's own sync API (`SyncApi`, `CaseRecordRepository`) for any kind, in
  the CLI's process — for more kinds than the demo has. A URL uses a backend
  that is running already.
- **The devices**: each a process of its own, `flutter test --enable-vmservice
  device/host_test.dart` with its configuration in the `SOAK_DEVICE`
  environment variable — Flutter because the live feed is the real
  `SocketWakeListener` (on `/ws` or socket.io, `--feed`), which needs Flutter's
  binding. In the `soak` scenario a device also watches what a screen
  watches — `watchPendingPushCount()` and `watchOutboxEntries()` — for as long
  as it runs. A device has its own database file (the demo's synced kinds:
  `todos`, `notes`, `tags`, `labels`, `readings`, plus the search engine's
  tables), signs in as the run's user (`soak-<8 hex>`, one per run, so every
  device holds the same rows once everything is synced), and syncs with a
  `SyncEngine` and a `RestTransport`. They start one after the other: each
  `flutter test` runs the build hooks that put SQLite's library into `build/`.
- **The control line**: a device connects to the CLI over a WebSocket on
  127.0.0.1, sends a sample every `--sample` and its mission's result, and
  takes commands (pause, drain, settle, resume, stop, full resync).

Everything a device does is plain Dart in `lib/src/device/`; only the feed is
the host's. `test/devices_test.dart` runs two devices in the test's own
process for that reason.

A device costs more than its own memory: `flutter test` keeps its tool and
its compiler alive beside the tester the device runs in — about 1 GB of
processes per device, of which the device (the tester, the RSS the report
shows) is a quarter. Four devices are about 4 GB.

`--two-engines` (the `soak` scenario) sends the readings with an engine of
their own on the same database — a `RestTransport` with `enableBatch`, as the
demo's `ReadingsSync` — beside the engine of every other kind.

## Scenarios

`fvm dart run soak <scenario> [options]`; `--help` lists every option.

| Scenario | What |
|---|---|
| `soak` (default) | `--devices` devices write `--rate` rows round `--kinds` kinds, edit an older row every `--edit-every`, delete one every `--delete-every` (off unless given; anybody's row, so a delete meets an edit now and then), sync every `--auto-sync`, listen to `--feed`, for `--minutes`; `--rows` seeds the server with that many rows of each kind first; `--faults EVERY:LENGTH` arms `/simulate/delay` and `/simulate/fail_writes` windows; `--check-every` checks convergence along the way, and once at the end always |
| `pull` | `--rows` rows of `--pull-kinds` kinds seeded through the API; a fresh device pulls them (its first sync: a full resync), indexes them with `--search`, pulls them again with `fullResync()` and with `fullResync(clearData: true)`. More than five kinds needs `--backend kinds` |
| `push` | `--rows` operations queued while the device syncs nothing, then one sync: rows made and edited four times (`--coalesce` folds them), `--batch` or single, and `--hot-edits N` edits of one row ahead of `--rows` other rows |
| `big-rows` | `--big-rows` notes of `--bytes` each, pushed by one device, pulled (and indexed with `--search`) by another |
| `pages` | `--rows` small rows pulled in pages of `--page-size` and of `--small-page-size` |
| `wakes` | D1 writes at `--rate` with `pushOnEnqueue` (and `--push-max-wait`, `SyncConfig.enqueuePushMaxWait`: without it a stream of writes is pushed when it stops); D2 only listens: the wakes it hears, the runs they make, how far behind it is |
| `storm` | the backend restarted every `--restart-every` for `--minutes` while devices write; `--reseed` (the default) writes the server's rows back after each restart, `--no-reseed` shows what a device with a cursor does about the loss |
| `big-db` | a device whose database holds `--db-megabytes` of synced-looking rows, timing `--big-db-syncs` ordinary syncs against a small one |
| `day` | `--days` days on a fake clock, no backend: the timer every 5 min, a write every 10, an hour of outage, `429` with `Retry-After: 86400`, tokens of an hour, a full resync due weekly |

## What it writes

Into `--report` (default `build/soak/<scenario>-<time>`): `report.json` —
every sample of every device, the backend's resident memory over time, the
convergence checks, the timeline, the verdicts — `summary.md`, and each
device's process output (`D1.log`). Per device:

- resident memory over time (`ProcessInfo.currentRss`), its slope per hour
  and the medians of the first and last quarter after the warm-up;
- the database file (`bytes`, `-wal`, `-journal`), `PRAGMA page_count` and
  `freelist_count`; the outbox's rows; the rows held per kind;
- the timers alive (the device runs in a zone that counts them) and a heap
  census every `--heap-every` from the process's own VM service: instances of
  `_Timer`, of every stream subscription and controller class, of
  `SyncEngine`, `SocketWakeListener`, the sockets and HTTP connections;
- every run's latency (`SyncCompleted.took`) by trigger, every request's by
  method and kind, requests, answers by status, bytes each way;
- errors by kind, events by type, the feed's connections, drops, refusals
  and wakes, and the sign-ins renewed.

The backend's memory comes from `ps` on the process listening on its port. The
machine's load average is sampled too (`sysctl vm.loadavg`, `/proc/loadavg`):
on a shared machine, what else ran is part of every time measured, and the
summary says how loaded it was.

**Convergence** is checked by stopping every device's writes, syncing each
until its outbox is empty, pulling once more, and comparing what every
device holds with what the server holds, kind by kind: the live rows, each
in a canonical form (the server's JSON read the way a device reads it), by
a hash per row and per kind. A difference is listed — missing, extra,
different rows, with samples of both sides. A run that does not converge
fails, whatever its numbers say.

## Tests

`fvm dart test` (seconds): the convergence check, the report, the options,
the kinds' canonical forms, eight days on a fake clock, two devices in the
test's process, and three that meet a delete with an edit (what the deletes
run found, made to happen at once). The smoke is tagged `soak` and skipped by
default:

```sh
fvm dart test --run-skipped --tags soak
```

It needs `dart_frog` on the PATH (`dart pub global activate dart_frog_cli`)
and Flutter (`fvm` when it is there). Hours-long runs and the 2 GB database
are not for CI.
