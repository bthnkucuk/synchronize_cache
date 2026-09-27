# docs_example

The website of the `offline_first_sync_drift` family, written in Flutter on
the family's own packages: a landing page that introduces them, the
documentation with a full-text search that runs on `search_engine` in the
browser, and — being ported in phase 2 — the demo app that replaces
`example/todo_advanced/frontend`.

Every screen is a URL. A link from outside, a refresh, the browser's back and
forward all land where they should: `/docs/sync-engine#users`,
`/docs/search?q=cursor&sort=recency`, `/app/todos/42?device=B`.

## Run it

```sh
cd example/docs_example
fvm flutter run -d chrome
```

The landing page and the docs need no server. The demo (`/app/**`) signs in
against the todo_advanced backend (`http://localhost:8080`; another one with
`--dart-define=BACKEND_URL=https://…`). `?device=B` in the URL makes the tab
a second device, with databases of its own.

The docs are assets: after `tool/sync_docs.dart` wrote new ones — or after
`pubspec.yaml` gained an asset or a font — stop `flutter run` and start it
again. Hot reload and hot restart do not pick up new assets.

### zenrouter's devtools

In a debug build, `--dart-define=ZENROUTER_DEVTOOLS=true` — or Alt+Shift+Z
at any time — shows the devtools' launcher (a bug, bottom right): the route
graph with the current path marked, the live stacks, a URI field to try any
deep link, and a quick action per section. Alt+Shift+Z hides it again. It is
off by default because it sits over the phone's last destination; a release
build has none.

```sh
fvm flutter run -d chrome --dart-define=ZENROUTER_DEVTOOLS=true
```

## Build and serve it

```sh
fvm flutter build web --release
fvm dart run tool/serve_web.dart                  # http://localhost:8092
fvm dart run tool/serve_web.dart --port 9000 --dir build/web
```

URLs are paths, not `#/` fragments, so the server has to answer
`index.html` for every route of the app — a refresh of `/docs/quick-start`
asks it for exactly that path. `tool/serve_web.dart` serves the build's files
as they are, answers `index.html` for any other path without a file
extension, and leaves a missing file (`/missing.js`) a 404. On a real host do
the same with its rewrite rule (Firebase `rewrites`, Netlify `_redirects`,
nginx `try_files $uri /index.html`). Under a sub-path, build with
`--base-href /sub/path/`.

`--dart-define=DOCS_BASE_URL=https://…/assets/docs/` reads the pages from a
server instead of the app bundle — the web build's own `assets/assets/docs/`
or the repository on raw GitHub work as they are.

## The docs

The pages are the repository's `docs/*.md`, copied into `assets/docs/` with a
`manifest.json` (slug, title, sidebar label and group, order, hash):

```sh
fvm dart run tool/sync_docs.dart          # write the copies
fvm dart run tool/sync_docs.dart --check  # CI: exit 1 when they are stale
```

The sidebar's groups and short titles are the old VitePress site's
(`tool/docs_sync.dart` lists them); within a group the pages follow their
`sidebar_position`. A new page in `docs/` has to be given a place there, or
the sync refuses it.

On the first start the manifest is written into the `docs` table of the
device's database and `search_engine` indexes every page's whole text through
the registration's `content` callback; a page whose hash changed is written
and indexed again. The search's state is its URL:
`/docs/search?q=…&sort=recency`.

## Tests

```sh
fvm flutter test
fvm flutter analyze
fvm dart format --set-exit-if-changed lib test tool
```

The widget tests run the app as `main` builds it, on in-memory databases and
a backend that lives in memory (`test/helpers/`), at phone and desktop sizes.

## The stack, and where it lives

| What | Where |
|---|---|
| Routing: zenrouter's `RouteManifest`, one fragment per section, one `AppCoordinator` | `lib/app/router/` |
| The site's shell (Home, Docs, App, Logs) | `lib/app/shell_view.dart` |
| State: `bloc_signals` cubits | next to what they serve: `lib/session/`, `lib/sync/`, `lib/docs/cubits/`, `lib/docs/docs_index.dart` |
| Logging: one `Talker`, shown at `/logs` | `lib/app/logging.dart`, `lib/logs/` |
| The design system ("Hard Copy") and its gallery at `/design` | `lib/design/`, `DESIGN.md` |
| Landing page | `lib/home/` |
| Docs: source, parsing, links, index, screens | `lib/docs/` |
| The device's database (settings, docs index) and a user's | `lib/database/` |
| Users, sign-in, one database per device and user | `lib/session/`, `lib/auth/` |
| Sync status: the core's events, the wake channel, the outbox | `lib/sync/` |
| The demo's shell and screens | `lib/demo/` |
| Docs sync and the static server | `tool/` |
