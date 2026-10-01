# docs_example

The website of the `offline_first_sync_drift` family, written in Flutter on
the family's own packages: a landing page that introduces them, the
documentation with a full-text search that runs on `search_engine` in the
browser, and the demo app — Todo Advanced — whose server is the
repository's demo backend, [`example/backend`](../backend/README.md).

Every screen is a URL — every sheet, every dialog and the search palette
too. A link from outside, a refresh, the browser's back and forward all land
where they should: `/docs/sync-engine#users`, `/search?q=cursor&sort=recency`,
`/app/todos/42?device=B`, `/docs/quick-start/contents`, `/design/sort`,
`/logs?q=quokka&levels=error`.

## Run it

```sh
cd example/docs_example
fvm flutter run -d chrome
```

The landing page and the docs need no server. The demo (`/app/**`) signs in
against the demo backend, `example/backend`, at `http://localhost:8080`
(another one with `--dart-define=BACKEND_URL=https://…`). Start it first:

```sh
cd example/backend
fvm dart run build_runner build   # its models' generated code, once
dart_frog dev                     # http://localhost:8080
```

`dart_frog` is `dart pub global activate dart_frog_cli`. Its data is in
memory: a restart empties it and signs everybody out, and the app signs in
again. Any name signs in — there are no passwords — and every user has a
database of their own on every device (`docs_example_<device>_<user>`), claimed
for them when the session opens it (`claimSyncOwner`; the session's engine
names the same `owner`), so it is never synced for anybody else; the backend's
README has its routes, its users and every `/simulate/*` hook the lab arms.
`?device=B` in the URL makes the tab a second device, with databases of its
own.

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
fvm flutter build web --release --no-web-resources-cdn
fvm dart run tool/serve_web.dart                  # http://localhost:8092
fvm dart run tool/serve_web.dart --port 9000 --dir build/web
```

Nothing is fetched from a CDN to start: CanvasKit comes from the build's
own `canvaskit/` (`web/flutter_bootstrap.js` says so for any build;
`--no-web-resources-cdn` also keeps the gstatic address out of
`main.dart.js`), and the fonts are bundled — the web engine's fallback
family, "Roboto", included, which it would otherwise download from
fonts.gstatic.com at every start (`AppFonts.webFallback`). Only a
character that no bundled font has — an emoji, a CJK one — makes the
engine fetch a Noto font from fonts.gstatic.com, the first time one is
drawn.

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

The web build is `main.dart.js` and a few `main.dart.js_<n>.part.js`: the
parts of the app the browser downloads the first time they are needed —
the demo with its sync packages (`/app/**`), the log's page (`/logs`), the
design gallery (`/design`), the docs' Markdown renderer (the first page of
the docs) and the code blocks' highlighter. They are Dart `deferred as`
imports (`lib/config/router/module.dart`, `docs_page_view.dart`,
`code_block.dart`); the landing page downloads none but the highlighter.
Serve the part files next to `main.dart.js` — the static server above does.
A native build has everything in its binary and loads it all before its
first frame.

Every page has a title and a description of its own — `Quick Start ·
offline_first_sync_drift` — with Open Graph and Twitter tags, a canonical
link, and `noindex` for a URL nobody knows and for a search: a page route
says them (`RouteSeo`, `lib/config/router/route_seo.dart`) and
`RouteSeoSync` writes the page on screen's into `document.title` and the
document's head at each navigation. `web/index.html` says what the landing
page says, for what reads the file without running the app — a shared
link's preview among them. `web/robots.txt` keeps crawlers out of the demo,
the log and the search. A sitemap needs the URL the site is served at:

```sh
fvm dart run tool/sitemap.dart --origin https://example.org/   # after the build
```

writes `build/web/sitemap.xml` (the landing page, the docs' index and every
page of the docs) and its `Sitemap:` line into `build/web/robots.txt`.

## The docs

The pages are the repository's `docs/*.md`, copied into `assets/docs/` with a
`manifest.json` (slug, title, description, sidebar label and group, order,
hash — the description is the page's front matter's, or its first
paragraph, cut to 160 characters, for its meta tags):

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
and indexed again. The search is a palette over any page, opened from the
masthead, with ⌘K / Ctrl+K, or with `/`; its state is its URL:
`/search?q=…&sort=recency` (the old `/docs/search?q=…` opens it too).

The app's log is kept the same way: every line talker writes goes into the
`logs` table of the device's database — the last 5,000 — and the device's
search engine indexes it next to the docs. `/logs` lists it live, filters it
by level, type and time (the engine's scopes), searches it with highlights,
and copies or downloads what it shows; a line opens as a sheet
(`/logs/:id`). The theme — light or dark — is a hydrated cubit, kept in
SharedPreferences (localStorage on the web).

## Tests

```sh
fvm flutter test
fvm dart analyze
fvm dart format --set-exit-if-changed .
```

The widget tests run the app as `bootstrap` builds it — the same services in
`DI` — on in-memory databases and a backend that lives in memory
(`test/helpers/`), at phone and desktop sizes. The tests mirror `lib/`:
`test/config/router/` for the router and its rules, `test/features/<feature>/`
for each feature, `test/design/` for the design system.

The end-to-end tests (`test/e2e/`, tag `e2e`) run the lab against the real
backend: each starts `example/backend` itself — `dart_frog dev` on a free
port, stopped afterwards — so they need `dart_frog` on the PATH and the
backend's generated code. The default run skips them (`dart_test.yaml`); CI
runs both:

```sh
fvm flutter test --run-skipped --tags e2e test/e2e/lab_probes_e2e_test.dart     # the Sync lab's probes
fvm flutter test --run-skipped --tags e2e test/e2e/lab_scenarios_e2e_test.dart  # every other scenario of every list
```

## Navigation

The routes follow ire's apps: a route is `<Feature>Route extends AppRoute`
at the top of its `<feature>_view.dart`, next to the `<Feature>View` it
builds; a tab is a `<Feature>Tab`, a sheet a `<Feature>SheetRoute`, a dialog
a `<Feature>DialogRoute`, a layout a `<Feature>Layout`, a redirect rule a
`<Condition>Rule`. `lib/config/router/module.dart` is the URL table (one
manifest fragment per section, bound to the routes) and the paths,
`coordinator.dart` the `AppCoordinator` — only what zenrouter's own examples
override: the app-wide redirect chain in its order, the module, the
not-found page, the observer, the transitions — and `devtools.dart` the
opt-in devtools.

- In the app, a screen is opened with zenrouter's own `navigate`, and a
  sheet, a dialog or a page over a tab with its own `push`: over what is on
  screen, which stays the page below. A picker or a dialog pops a typed
  result to whoever pushed it.
- Opened from its URL — a link, a refresh, back and forward — a route that
  is only shown over another (`StackedRoute`) brings its parent beneath it
  first: `/app/todos/42` is the todos tab with the todo over it. A demo tab
  (`DemoTab`) closes what lies over the tabs. The site's own navigation —
  its sections, its links — opens a route the way its URL does
  (`SiteNavigation`, `lib/features/shell/site_navigation.dart`).
- A part of the app that does not arrive is its binding's to say: the route
  asked for is made as the page that says so, which tries again when it is
  opened again (`PartFailedRoute`).

## The stack, and where it lives

| What | Where |
|---|---|
| Start: `main` → `bootstrap` (services in `DI`, error handlers) → `App` | `lib/main.dart`, `lib/bootstrap.dart`, `lib/app.dart` |
| Services: get_it's `DI`, `registerDependencies`, typed getters | `lib/config/di.dart` |
| Routing: `AppRoute`, `BaseCoordinator`, the URL table, the rules | `lib/config/router/` |
| The site's frame (Home, Docs, App, Logs) — a layout route — and its navigation | `lib/features/shell/` |
| State: `bloc_signals` cubits | `lib/features/<feature>/cubit/`, the theme in `lib/config/theme/` |
| Messages and toasts: `Message`, `MessageSink`, `ToastChrome` | `lib/core/message/` |
| Logging: one `Talker`, its lines kept in the device's database and searched at `/logs` | `lib/core/logging/`, `lib/features/logs/` |
| The site's search: the `/search` palette, ⌘K / Ctrl+K / `/` | `lib/features/search/` |
| The design system ("Hard Copy") | `lib/design/`, `DESIGN.md` |
| The gallery at `/design`, its sheets and dialog as routes | `lib/features/design/` |
| Landing page, not found | `lib/features/home/` |
| Docs: source, parsing, links, index, screens | `lib/features/docs/` |
| The device's database (settings, the docs, the log, their search engine) and a user's | `lib/database/` |
| Users, sign-in, one database per device and user | `lib/features/session/` |
| Sync status: the core's events, the wake channel, the outbox | `lib/features/sync/` |
| The demo's layout, tabs and screens; its part's host (`DemoHost`) | `lib/features/demo/`, `todos/`, `notes/`, `search/`, `lab/`, `cases/`, `tables/`, `sync_log/` |
| Docs sync and the static server | `tool/` |
