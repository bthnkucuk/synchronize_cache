## 0.1.0

- First version: checks a backend against `docs/backend-transport.md` from a
  URL and a token — 35 checks of the HTTP contract (paging, versions and
  conflicts, unreadable versions, force pushes, tombstones, idempotency,
  `POST /batch`, the device, timestamps, CORS, `Retry-After`, If-Match), 6 of
  the real client (`RestTransport` + `SyncEngine` on an in-memory drift
  database) and 2 of the live feed (`/ws`, socket.io); a Markdown and a JSON
  report with what to fix first and the curl of every FAIL; the CLI
  `offline_first_sync_conformance`.
