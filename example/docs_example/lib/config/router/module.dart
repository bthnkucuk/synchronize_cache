import 'dart:async';

import 'package:docs_example/config/router/app_route.dart';
import 'package:docs_example/config/router/coordinator.dart';
import 'package:docs_example/config/router/sticky_query.dart';
import 'package:docs_example/config/router/tabs_path.dart';
import 'package:docs_example/core/deferred_part.dart';
import 'package:docs_example/design/design.dart';
import 'package:docs_example/features/demo/demo_part.dart'
    deferred as demo_part;
import 'package:docs_example/features/demo/views/demo_layout.dart';
import 'package:docs_example/features/design/design_part.dart'
    deferred as design_part;
import 'package:docs_example/features/docs/views/docs_contents_sheet_view.dart';
import 'package:docs_example/features/docs/views/docs_index_view.dart';
import 'package:docs_example/features/docs/views/docs_page_view.dart';
import 'package:docs_example/features/docs/views/docs_view.dart';
import 'package:docs_example/features/home/views/landing_view.dart';
import 'package:docs_example/features/logs/logs_part.dart'
    deferred as logs_part;
import 'package:docs_example/features/logs/views/logs_layout.dart';
import 'package:docs_example/features/search/views/search_view.dart';
import 'package:docs_example/features/shell/views/site_shell_view.dart';
import 'package:flutter/widgets.dart';
import 'package:zenrouter/zenrouter.dart';

/// The id of a route or a layout in the app's manifest.
///
/// Each section declares an enum of its own ids and a fragment of its own;
/// the enums all implement this, which is what lets the fragments compose
/// into one graph — and a section's layout name the shell as its parent —
/// while no section can name another's routes by accident.
abstract interface class const RouteId();

/// The codec of a fragment whose ids are [values]: an id travels as its
/// enum name, and the composed manifest scopes it by the fragment's name.
RouteIdCodec<RouteId> routeIdCodec<E extends Enum>(List<E> values) =>
    RouteIdCodec<RouteId>(
      encode: (id) => (id as Enum).name,
      decode: (wireId) => values.byName(wireId) as RouteId,
    );

/// The shell's own id: the layout every section hangs from.
enum ShellRouteId implements RouteId { shell }

/// `/`, and the home section's stack.
enum HomeRouteId implements RouteId { layout, landing }

/// `/design`, and the sheets and the dialog it opens over itself.
enum DesignRouteId implements RouteId { gallery, sheet, sort, discard }

/// `/docs`, `/docs/:slug` and `/docs/:slug/contents`.
enum DocsRouteId implements RouteId { layout, overview, page, contents }

/// `/search`, the site's search palette over any page, and `/docs/search`,
/// where the search used to be a page of the docs: a link to it opens the
/// palette.
enum SearchRouteId implements RouteId { search, docsSearch }

/// Everything under `/app`.
enum DemoRouteId implements RouteId {
  /// The demo section of the site: the sign-in, or the demo's window with
  /// the sheets and dialogs over it.
  layout,

  /// The window's tabs: the five sections, pinned, then every item opened
  /// in a tab of its own.
  tabs,

  /// `/app` itself, which goes on to the first tab.
  root,
  signIn,
  user,
  anotherUser,
  forgetUser,
  todos,
  todo,
  todoNew,
  todoEdit,
  todoConflict,
  todoSync,
  todoDelete,
  todoClose,
  syncPanel,
  syncDiscard,
  notes,
  note,
  noteNew,
  noteEdit,
  noteDelete,
  noteSync,
  noteClose,
  search,
  searchItem,
  lab,
  syncLab,
  searchLab,
  labNewItem,
  usersLab,
  syncLog,

  /// One run of the sync log, as a sheet over it.
  syncRun,

  /// The catalogue of cases, a tab opened from the lab, and the
  /// preferences of its clientWins case, a sheet over it.
  casesLab,
  casePreferences,
}

/// `/logs`, a line of it as a sheet (`/logs/:id`), the confirm that
/// empties it (`/logs/clear`), and its filters as a sheet
/// (`/logs/filters`).
enum LogsRouteId implements RouteId {
  layout,
  logs,
  entry,
  clear,
  filters,
  download,
}

/// The demo's sections, pinned in its window's tab strip in this order.
const demoTabIds = [
  DemoRouteId.todos,
  DemoRouteId.notes,
  DemoRouteId.search,
  DemoRouteId.lab,
  DemoRouteId.syncLog,
];

/// The app's route module — ire's `module.dart`: every URL the app answers
/// with the route it builds, and the stacks the site's sections and the
/// demo's tabs keep.
///
/// ire parses with a `parseRouteFromUri` switch; zenrouter 3 declares the
/// same table as a [RouteManifest] — one fragment per section — and
/// [RouteModuleBinding] parses through it, so matching and reverse routing
/// ([appLocation]) share every pattern. The routes themselves are at the top
/// of their views.
///
/// Three sections of the site are parts the web build downloads the first
/// time they open: the demo ([demoPart], everything under `/app`), the log
/// ([logsPart], `/logs`) and the design gallery ([designPart], `/design`).
/// This file is the one that imports their libraries — `deferred as` — and
/// their routes are bound with zenrouter's [RouteBinding.deferred]: the
/// part is loaded before the route is made, so a link to `/app/todos`
/// downloads the demo, and the landing page never does. The manifest, the
/// ids, the layouts and the paths stay in the main bundle.
final class AppRouteModule extends RouteModule<AppRoute>
    with RouteModuleBinding<AppRoute, RouteId> {
  new(super.coordinator);

  /// The demo app — every route under `/app` ([demo_part]).
  static final demoPart = DeferredPart('the demo', demo_part.loadLibrary);

  /// The log's page, its sheets and its dialog ([logs_part]).
  static final logsPart = DeferredPart("the log's page", logs_part.loadLibrary);

  /// The design gallery, its sheets and its dialog ([design_part]).
  static final designPart = DeferredPart(
    'the design gallery',
    design_part.loadLibrary,
  );

  /// The parts the site's routes live in, for the loading stamp.
  static List<DeferredPart> get parts => [demoPart, logsPart, designPart];

  /// The whole graph. Composing it checks it across the fragments —
  /// duplicate ids, ambiguous patterns, parents that are not layouts, tabs
  /// that are not direct children of their layout — before the first frame,
  /// instead of on the first unlucky URL.
  static final manifest = RouteManifest<RouteId>.fromFragments(
    name: 'docs_example',
    fragments: [_shell, _home, _design, _docs, _search, _demo, _logs],
  );

  /// The shell: one branch per section.
  static final _shell = RouteManifestFragment<RouteId>(
    name: 'shell',
    idCodec: routeIdCodec(ShellRouteId.values),
    layouts: [
      RouteManifestLayout<RouteId>.branched(
        id: ShellRouteId.shell,
        path: '/',
        childIds: [
          HomeRouteId.layout,
          DocsRouteId.layout,
          DemoRouteId.layout,
          LogsRouteId.layout,
        ],
      ),
    ],
  );

  static final _home = RouteManifestFragment<RouteId>(
    name: 'home',
    idCodec: routeIdCodec(HomeRouteId.values),
    layouts: [
      RouteManifestLayout<RouteId>.stack(
        id: HomeRouteId.layout,
        path: '/',
        parentId: ShellRouteId.shell,
      ),
    ],
    routes: [
      RouteManifestRoute<RouteId>(
        id: HomeRouteId.landing,
        path: '/',
        parentId: HomeRouteId.layout,
      ),
    ],
  );

  /// The design gallery lives in the home section's stack; its sheets and
  /// its dialog are pushed onto the same stack, over it.
  static final _design = RouteManifestFragment<RouteId>(
    name: 'design',
    idCodec: routeIdCodec(DesignRouteId.values),
    routes: [
      for (final (id, path) in const [
        (DesignRouteId.gallery, '/design'),
        (DesignRouteId.sheet, '/design/sheet'),
        (DesignRouteId.sort, '/design/sort'),
        (DesignRouteId.discard, '/design/discard'),
      ])
        RouteManifestRoute<RouteId>(
          id: id,
          path: path,
          parentId: HomeRouteId.layout,
        ),
    ],
  );

  static final _docs = RouteManifestFragment<RouteId>(
    name: 'docs',
    idCodec: routeIdCodec(DocsRouteId.values),
    layouts: [
      RouteManifestLayout<RouteId>.stack(
        id: DocsRouteId.layout,
        path: '/docs',
        parentId: ShellRouteId.shell,
      ),
    ],
    routes: [
      RouteManifestRoute<RouteId>(
        id: DocsRouteId.overview,
        path: '/docs',
        parentId: DocsRouteId.layout,
      ),
      RouteManifestRoute<RouteId>(
        id: DocsRouteId.page,
        path: '/docs/:slug',
        parentId: DocsRouteId.layout,
      ),
      RouteManifestRoute<RouteId>(
        id: DocsRouteId.contents,
        path: '/docs/:slug/contents',
        parentId: DocsRouteId.layout,
      ),
    ],
  );

  /// The search palette lies on the root stack, over the shell — no parent
  /// layout. `/docs/search` is the old address of the docs' search page,
  /// kept so that no link to it goes dead: it builds the palette, whose own
  /// URL is `/search`. It is more specific than `/docs/:slug` — two literal
  /// segments against one — so the manifest matches it first; no page is
  /// called `search`.
  static final _search = RouteManifestFragment<RouteId>(
    name: 'search',
    idCodec: routeIdCodec(SearchRouteId.values),
    routes: [
      RouteManifestRoute<RouteId>(id: SearchRouteId.search, path: '/search'),
      RouteManifestRoute<RouteId>(
        id: SearchRouteId.docsSearch,
        path: '/docs/search',
      ),
    ],
  );

  /// Two layouts share the `/app` prefix. `layout` is the site's demo
  /// section, a stack: the sign-in, or the demo's window with the sheets
  /// and dialogs of the demo over it. `tabs` is the window's tabs — a
  /// stack as well, because its children are unbounded: the five sections,
  /// pinned, and every todo, note or page of the lab opened in a tab of its
  /// own (`/app/todos/42` is a tab). At run time the window's layout is
  /// bound to a `TabsPath`, which opens, activates and closes tabs where a
  /// navigation path would push and pop them — the manifest is the URI
  /// graph, the path is the runtime's. A sheet or a dialog names the tab it
  /// belongs to (`StackedRoute`), which is how its URL, opened by a link,
  /// finds its tab beneath it.
  static final _demo = RouteManifestFragment<RouteId>(
    name: 'demo',
    idCodec: routeIdCodec(DemoRouteId.values),
    layouts: [
      RouteManifestLayout<RouteId>.stack(
        id: DemoRouteId.layout,
        path: '/app',
        parentId: ShellRouteId.shell,
      ),
      RouteManifestLayout<RouteId>.stack(
        id: DemoRouteId.tabs,
        path: '/app',
        parentId: DemoRouteId.layout,
      ),
    ],
    routes: [
      for (final (id, path, parent) in const [
        (DemoRouteId.root, '/app', DemoRouteId.layout),
        (DemoRouteId.signIn, '/app/sign-in', DemoRouteId.layout),
        (DemoRouteId.user, '/app/user', DemoRouteId.layout),
        (DemoRouteId.anotherUser, '/app/users/new', DemoRouteId.layout),
        (DemoRouteId.forgetUser, '/app/users/:id/forget', DemoRouteId.layout),
        (DemoRouteId.todos, '/app/todos', DemoRouteId.tabs),
        (DemoRouteId.notes, '/app/notes', DemoRouteId.tabs),
        (DemoRouteId.search, '/app/search', DemoRouteId.tabs),
        (DemoRouteId.lab, '/app/lab', DemoRouteId.tabs),
        (DemoRouteId.syncLog, '/app/sync-log', DemoRouteId.tabs),
        (DemoRouteId.todo, '/app/todos/:id', DemoRouteId.tabs),
        (DemoRouteId.note, '/app/notes/:id', DemoRouteId.tabs),
        (DemoRouteId.syncLab, '/app/lab/sync', DemoRouteId.tabs),
        (DemoRouteId.searchLab, '/app/lab/search', DemoRouteId.tabs),
        (DemoRouteId.usersLab, '/app/lab/users', DemoRouteId.tabs),
        (DemoRouteId.casesLab, '/app/lab/cases', DemoRouteId.tabs),
        (DemoRouteId.todoNew, '/app/todos/new', DemoRouteId.layout),
        (DemoRouteId.todoEdit, '/app/todos/:id/edit', DemoRouteId.layout),
        (
          DemoRouteId.todoConflict,
          '/app/todos/:id/conflict',
          DemoRouteId.layout,
        ),
        (DemoRouteId.todoSync, '/app/todos/:id/sync', DemoRouteId.layout),
        (DemoRouteId.todoDelete, '/app/todos/:id/delete', DemoRouteId.layout),
        (DemoRouteId.todoClose, '/app/todos/:id/close', DemoRouteId.layout),
        (DemoRouteId.syncPanel, '/app/sync', DemoRouteId.layout),
        (DemoRouteId.syncDiscard, '/app/sync/discard', DemoRouteId.layout),
        (DemoRouteId.noteNew, '/app/notes/new', DemoRouteId.layout),
        (DemoRouteId.noteEdit, '/app/notes/:id/edit', DemoRouteId.layout),
        (DemoRouteId.noteDelete, '/app/notes/:id/delete', DemoRouteId.layout),
        (DemoRouteId.noteSync, '/app/notes/:id/sync', DemoRouteId.layout),
        (DemoRouteId.noteClose, '/app/notes/:id/close', DemoRouteId.layout),
        (
          DemoRouteId.searchItem,
          '/app/search/items/:kind/:id',
          DemoRouteId.layout,
        ),
        (DemoRouteId.labNewItem, '/app/lab/search/new', DemoRouteId.layout),
        (DemoRouteId.syncRun, '/app/sync-log/:runId', DemoRouteId.layout),
        (
          DemoRouteId.casePreferences,
          '/app/lab/cases/preferences',
          DemoRouteId.layout,
        ),
      ])
        RouteManifestRoute<RouteId>(id: id, path: path, parentId: parent),
    ],
  );

  static final _logs = RouteManifestFragment<RouteId>(
    name: 'logs',
    idCodec: routeIdCodec(LogsRouteId.values),
    layouts: [
      RouteManifestLayout<RouteId>.stack(
        id: LogsRouteId.layout,
        path: '/logs',
        parentId: ShellRouteId.shell,
      ),
    ],
    // `/logs/clear` and `/logs/filters` are more specific than `/logs/:id`
    // — two literal segments against one — and no line's id is `clear` or
    // `filters`: they are UUIDs.
    routes: [
      for (final (id, path) in const [
        (LogsRouteId.logs, '/logs'),
        (LogsRouteId.entry, '/logs/:id'),
        (LogsRouteId.clear, '/logs/clear'),
        (LogsRouteId.filters, '/logs/filters'),
        (LogsRouteId.download, '/logs/download'),
      ])
        RouteManifestRoute<RouteId>(
          id: id,
          path: path,
          parentId: LogsRouteId.layout,
        ),
    ],
  );

  /// Every route of the manifest, and what it builds from its match. A URL
  /// no pattern matches goes on to the next module — there is none — and
  /// then to `AppCoordinator.notFoundRoute`.
  ///
  /// A route of a part is bound through [_inDemo], [_inLogs] and
  /// [_inDesign]: a [RouteBinding.deferred] that loads the part — and starts
  /// the demo — before the route is made.
  @override
  late final routeBindings = manifest.bind<AppRoute>(
    bindings: [
      RouteBinding(id: HomeRouteId.landing, create: (_) => LandingRoute()),
      _inDesign(DesignRouteId.gallery, (_) => design_part.DesignRoute()),
      _inDesign(DesignRouteId.sheet, (_) => design_part.DesignSheetRoute()),
      _inDesign(DesignRouteId.sort, (_) => design_part.DesignSortSheetRoute()),
      _inDesign(
        DesignRouteId.discard,
        (_) => design_part.DesignDiscardDialogRoute(),
      ),
      RouteBinding(id: DocsRouteId.overview, create: (_) => DocsIndexRoute()),
      RouteBinding(
        id: DocsRouteId.page,
        create: (match) => DocsPageRoute(
          slug: match.pathParameters['slug']!,
          anchor: match.uri.fragment,
        ),
      ),
      RouteBinding(
        id: DocsRouteId.contents,
        create: (match) =>
            DocsContentsSheetRoute(slug: match.pathParameters['slug']!),
      ),
      for (final id in SearchRouteId.values)
        RouteBinding(
          id: id,
          create: (match) => SearchRoute(queries: match.uri.queryParameters),
        ),
      RouteBinding(id: DemoRouteId.root, create: (_) => DemoIndexRoute()),
      _inDemo(
        DemoRouteId.signIn,
        (match) => demo_part.SignInRoute(
          next: match.uri.queryParameters[demo_part.SignInRoute.nextKey],
        ),
      ),
      _inDemo(DemoRouteId.user, (_) => demo_part.UserSheetRoute()),
      _inDemo(
        DemoRouteId.anotherUser,
        (_) => demo_part.AnotherUserSheetRoute(),
      ),
      _inDemo(
        DemoRouteId.forgetUser,
        (match) => demo_part.ForgetUserDialogRoute(
          userId: match.pathParameters['id']!,
        ),
      ),
      _inDemo(DemoRouteId.todos, (_) => demo_part.TodosTab()),
      _inDemo(
        DemoRouteId.todo,
        (match) => demo_part.TodoDetailRoute(id: match.pathParameters['id']!),
      ),
      _inDemo(DemoRouteId.todoNew, (_) => demo_part.TodoNewSheetRoute()),
      _inDemo(
        DemoRouteId.todoEdit,
        (match) =>
            demo_part.TodoEditSheetRoute(id: match.pathParameters['id']!),
      ),
      _inDemo(
        DemoRouteId.todoConflict,
        (match) =>
            demo_part.TodoConflictDialogRoute(id: match.pathParameters['id']!),
      ),
      _inDemo(
        DemoRouteId.todoSync,
        (match) => demo_part.ItemSyncSheetRoute(
          kind: 'todos',
          id: match.pathParameters['id']!,
        ),
      ),
      _inDemo(
        DemoRouteId.todoDelete,
        (match) =>
            demo_part.TodoDeleteDialogRoute(id: match.pathParameters['id']!),
      ),
      _inDemo(DemoRouteId.syncPanel, (_) => demo_part.SyncPanelSheetRoute()),
      _inDemo(
        DemoRouteId.syncDiscard,
        (_) => demo_part.SyncDiscardDialogRoute(),
      ),
      _inDemo(
        DemoRouteId.todoClose,
        (match) => demo_part.CloseTabDialogRoute(
          tab: demo_part.TodoDetailRoute(id: match.pathParameters['id']!),
        ),
      ),
      _inDemo(DemoRouteId.notes, (_) => demo_part.NotesTab()),
      _inDemo(
        DemoRouteId.note,
        (match) => demo_part.NoteDetailRoute(id: match.pathParameters['id']!),
      ),
      _inDemo(DemoRouteId.noteNew, (_) => demo_part.NoteNewSheetRoute()),
      _inDemo(
        DemoRouteId.noteEdit,
        (match) =>
            demo_part.NoteEditSheetRoute(id: match.pathParameters['id']!),
      ),
      _inDemo(
        DemoRouteId.noteDelete,
        (match) =>
            demo_part.NoteDeleteDialogRoute(id: match.pathParameters['id']!),
      ),
      _inDemo(
        DemoRouteId.noteSync,
        (match) => demo_part.ItemSyncSheetRoute(
          kind: 'notes',
          id: match.pathParameters['id']!,
        ),
      ),
      _inDemo(
        DemoRouteId.noteClose,
        (match) => demo_part.CloseTabDialogRoute(
          tab: demo_part.NoteDetailRoute(id: match.pathParameters['id']!),
        ),
      ),
      _inDemo(
        DemoRouteId.search,
        (match) => demo_part.SearchTab(
          queries: StickyQuery.strip(match.uri.queryParameters),
        ),
      ),
      _inDemo(
        DemoRouteId.searchItem,
        (match) => demo_part.SearchItemSheetRoute(
          kind: match.pathParameters['kind']!,
          id: match.pathParameters['id']!,
        ),
      ),
      _inDemo(DemoRouteId.lab, (_) => demo_part.LabTab()),
      _inDemo(
        DemoRouteId.syncLab,
        (match) => demo_part.SyncLabRoute(
          queries: StickyQuery.strip(match.uri.queryParameters),
        ),
      ),
      _inDemo(
        DemoRouteId.searchLab,
        (match) => demo_part.SearchLabRoute(
          queries: StickyQuery.strip(match.uri.queryParameters),
        ),
      ),
      _inDemo(DemoRouteId.labNewItem, (_) => demo_part.LabNewItemSheetRoute()),
      _inDemo(
        DemoRouteId.usersLab,
        (match) => demo_part.UsersLabRoute(
          queries: StickyQuery.strip(match.uri.queryParameters),
        ),
      ),
      _inDemo(DemoRouteId.casesLab, (_) => demo_part.CasesLabRoute()),
      _inDemo(
        DemoRouteId.casePreferences,
        (_) => demo_part.CasePreferencesSheetRoute(),
      ),
      _inDemo(DemoRouteId.syncLog, (_) => demo_part.SyncLogTab()),
      _inDemo(
        DemoRouteId.syncRun,
        (match) => demo_part.SyncRunSheetRoute(
          runId: match.pathParameters['runId']!,
          queries: StickyQuery.strip(match.uri.queryParameters),
        ),
      ),
      _inLogs(
        LogsRouteId.logs,
        (match) => logs_part.LogsRoute(queries: match.uri.queryParameters),
      ),
      _inLogs(
        LogsRouteId.entry,
        (match) => logs_part.LogEntrySheetRoute(
          id: match.pathParameters['id']!,
          queries: match.uri.queryParameters,
        ),
      ),
      _inLogs(LogsRouteId.clear, (_) => logs_part.ClearLogsDialogRoute()),
      _inLogs(
        LogsRouteId.filters,
        (match) =>
            logs_part.LogsFiltersSheetRoute(queries: match.uri.queryParameters),
      ),
      _inLogs(
        LogsRouteId.download,
        (match) => logs_part.LogsDownloadSheetRoute(
          queries: match.uri.queryParameters,
        ),
      ),
    ],
  );

  /// The factories of the routes of the parts, by id: what [routeNow] makes
  /// a route with, once its part is there.
  final _inParts = <RouteId, (DeferredPart, _RouteFactory)>{};

  /// The part each route of a part lives in, by id: the routes bound with
  /// [RouteBinding.deferred].
  Map<RouteId, DeferredPart> get routeParts => {
    for (final binding in routeBindings.bindings)
      if (_inParts[binding.id] case (final part, _)) binding.id: part,
  };

  /// A route of the demo: the demo starts ([startDemo]) before it is made.
  RouteBinding<RouteId, AppRoute> _inDemo(RouteId id, _RouteFactory create) =>
      _inPart(id, demoPart, startDemo, create);

  /// A route of the log's page: its part loads before it is made.
  RouteBinding<RouteId, AppRoute> _inLogs(RouteId id, _RouteFactory create) =>
      _inPart(id, logsPart, logsPart.load, create);

  /// A route of the design gallery: its part loads before it is made.
  RouteBinding<RouteId, AppRoute> _inDesign(RouteId id, _RouteFactory create) =>
      _inPart(id, designPart, designPart.load, create);

  RouteBinding<RouteId, AppRoute> _inPart(
    RouteId id,
    DeferredPart part,
    Future<void> Function() load,
    _RouteFactory create,
  ) {
    _inParts[id] = (part, create);
    return RouteBinding.deferred(id: id, loadLibrary: load, create: create);
  }

  /// The route [uri] names, made at once — what state restoration asks for,
  /// which cannot wait for a part to download: `null` for a URL no pattern
  /// matches, and for a route of a part that is not loaded yet. A native
  /// build loads every part before its first frame, and a browser restores
  /// nothing.
  AppRoute? routeNow(Uri uri) {
    final bindings = routeBindings;
    final match = manifest.match(uri);
    if (match == null) return null;
    final inPart = _inParts[match.id];
    if (inPart == null) return bindings.bind(match) as AppRoute;
    final (part, create) = inPart;
    return part.isLoaded ? create(match) : null;
  }

  /// Whether the demo has started in this app: its part is loaded and its
  /// window has its sections. The demo's layout listens, to put what keeps
  /// the demo's screens and the session in step beside its navigator.
  final demoStarted = ValueNotifier<bool>(false);

  Future<void>? _starting;

  /// Loads the demo's part and starts the demo in this app — once: what
  /// every URL of `/app` and every screen of the demo waits for. Throws a
  /// [PartLoadFailure] when the part does not arrive; the next call tries
  /// again.
  Future<void> startDemo() =>
      demoStarted.value ? Future<void>.value() : _starting ??= _startDemo();

  Future<void> _startDemo() async {
    try {
      await demoPart.load();
    } on Object {
      _starting = null;
      rethrow;
    }
    demo_part.start(this);
    demoStarted.value = true;
  }

  /// Beside the demo's navigator ([DemoLayout]): what keeps the demo's
  /// screens and the session in step, once the demo has started.
  Widget demoFollower() =>
      demoStarted.value ? demo_part.follower() : const SizedBox.shrink();

  /// The demo's window around [tabs] ([DemoTabsLayout]) — on screen only
  /// once a tab of the demo is, and so once the demo has started. A demo
  /// that starts within the design's delay is simply there; the loading
  /// stamp only says a download that lasts ([AppPending]).
  Widget demoWindow(Widget tabs) => ListenableBuilder(
    listenable: demoStarted,
    builder: (context, _) {
      final started = demoStarted.value;
      if (!started) {
        unawaited(startDemo().then((_) {}, onError: (Object _) {}));
      }
      return AppPending(
        pending: !started,
        label: 'Loading the demo',
        builder: (_) => demo_part.window(tabs),
      );
    },
  );

  /// The answer of the app-wide `SignInRequiredRule` for [route], a screen
  /// of the demo: the demo's session gives it, once the demo has started.
  Future<RedirectResult<AppRoute>> signInRequired(AppRoute route) async {
    await startDemo();
    return demo_part.signInRequired(route);
  }

  /// The answer of the app-wide `AlreadySignedInRule` for [route], the
  /// demo's sign-in.
  Future<RedirectResult<AppRoute>> alreadySignedIn(AppRoute route) async {
    await startDemo();
    return demo_part.alreadySignedIn(coordinator as AppCoordinator, route);
  }

  /// Ends the demo's session — the app is going away. Nothing to end when
  /// the demo was never loaded.
  static Future<void> closeDemo() async {
    if (demoPart.isLoaded) await demo_part.close();
  }

  /// The section of the site [uri] opens in; `null` for a URL no pattern
  /// matches.
  static AppSection? sectionOf(Uri uri) {
    RouteId? id = manifest.match(uri)?.id;
    while (id != null) {
      switch (id) {
        case HomeRouteId.layout:
          return AppSection.home;
        case DocsRouteId.layout:
          return AppSection.docs;
        case DemoRouteId.layout:
          return AppSection.demo;
        case LogsRouteId.layout:
          return AppSection.logs;
      }
      id = manifest[id]?.parentId;
    }
    return null;
  }

  /// The indexed and branched paths want the Flutter coordinator.
  AppCoordinator get _app => coordinator as AppCoordinator;

  /// The landing page, the design gallery with its sheets and its dialog,
  /// and a URL nobody knows.
  late final homePath = NavigationPath<AppRoute>.createWith(
    coordinator: coordinator,
    label: 'home',
  )..bindLayout(HomeLayout.new);

  /// The documentation: its index, its pages and their contents sheets.
  late final docsPath = NavigationPath<AppRoute>.createWith(
    coordinator: coordinator,
    label: 'docs',
  )..bindLayout(DocsLayout.new);

  /// The demo app: the sign-in, or its window with the sheets and dialogs
  /// over it.
  late final demoPath = NavigationPath<AppRoute>.createWith(
    coordinator: coordinator,
    label: 'demo',
  )..bindLayout(DemoLayout.new);

  /// The tabs of the demo's window: the sections pinned, then the items
  /// opened in tabs of their own. Each tab keeps its state — its scroll
  /// position, a half-typed search — while another is on screen; closing
  /// the only item tab goes back to its section.
  ///
  /// The sections are the demo's routes, pinned when the demo starts
  /// ([startDemo]): until then the window has no tabs.
  late final TabsPath<AppRoute> demoTabs = TabsPath<AppRoute>.createWith(
    coordinator: _app,
    label: 'demo-tabs',
  )..bindLayout(DemoTabsLayout.new);

  /// The log, a line of it as a sheet, the confirm that empties it, and
  /// the log's filters as a sheet.
  late final logsPath = NavigationPath<AppRoute>.createWith(
    coordinator: coordinator,
    label: 'logs',
  )..bindLayout(LogsLayout.new);

  /// The site's sections, in the order the navigation shows them. Each
  /// keeps its own stack: leaving the docs for the demo and coming back
  /// finds the page where it was.
  late final sections = BranchedStackPath<AppRoute>.createWith(
    [HomeLayout(), DocsLayout(), DemoLayout(), LogsLayout()],
    coordinator: _app,
    label: 'sections',
  )..bindLayout(SiteShellLayout.new);

  @override
  List<StackPath> get paths => [
    sections,
    homePath,
    docsPath,
    demoPath,
    demoTabs,
    logsPath,
  ];
}

/// The URL of the route [id]: the manifest's pattern, the route's own
/// [query], [anchor] as the fragment, and the sticky query.
///
/// The one way a route builds its URL, so matching and reverse routing can
/// never disagree.
Uri appLocation(
  RouteId id, {
  Map<String, String> pathParameters = const {},
  Map<String, String> query = const {},
  String? anchor,
}) => AppRouteModule.manifest.location(
  id,
  pathParameters: pathParameters,
  queryParameters: {...query, ...StickyQuery.values},
  fragment: anchor == null || anchor.isEmpty ? null : anchor,
);

/// Typed URLs of the app, without building a route: `AppCoordinator.location`.
final class AppLocations {
  const new();

  Uri get landing => appLocation(HomeRouteId.landing);

  Uri get design => appLocation(DesignRouteId.gallery);

  Uri get designSheet => appLocation(DesignRouteId.sheet);

  Uri get designSort => appLocation(DesignRouteId.sort);

  Uri get designDiscard => appLocation(DesignRouteId.discard);

  Uri get docs => appLocation(DocsRouteId.overview);

  Uri docsPage(String slug, {String? anchor}) => appLocation(
    DocsRouteId.page,
    pathParameters: {'slug': slug},
    anchor: anchor,
  );

  Uri docsContents(String slug) =>
      appLocation(DocsRouteId.contents, pathParameters: {'slug': slug});

  /// The site's search palette, searching for [text].
  Uri siteSearch({String text = ''}) => appLocation(
    SearchRouteId.search,
    query: {if (text.isNotEmpty) 'q': text},
  );

  Uri get demo => appLocation(DemoRouteId.root);

  Uri signIn({String? next}) =>
      appLocation(DemoRouteId.signIn, query: {'next': ?next});

  Uri get user => appLocation(DemoRouteId.user);

  Uri get anotherUser => appLocation(DemoRouteId.anotherUser);

  Uri forgetUser(String userId) =>
      appLocation(DemoRouteId.forgetUser, pathParameters: {'id': userId});

  Uri get todos => appLocation(DemoRouteId.todos);

  Uri todo(String id) =>
      appLocation(DemoRouteId.todo, pathParameters: {'id': id});

  Uri get todoNew => appLocation(DemoRouteId.todoNew);

  Uri todoEdit(String id) =>
      appLocation(DemoRouteId.todoEdit, pathParameters: {'id': id});

  Uri todoConflict(String id) =>
      appLocation(DemoRouteId.todoConflict, pathParameters: {'id': id});

  Uri todoSync(String id) =>
      appLocation(DemoRouteId.todoSync, pathParameters: {'id': id});

  Uri todoDelete(String id) =>
      appLocation(DemoRouteId.todoDelete, pathParameters: {'id': id});

  Uri todoClose(String id) =>
      appLocation(DemoRouteId.todoClose, pathParameters: {'id': id});

  Uri get syncPanel => appLocation(DemoRouteId.syncPanel);

  Uri get syncDiscard => appLocation(DemoRouteId.syncDiscard);

  Uri get notes => appLocation(DemoRouteId.notes);

  Uri note(String id) =>
      appLocation(DemoRouteId.note, pathParameters: {'id': id});

  Uri get noteNew => appLocation(DemoRouteId.noteNew);

  Uri noteEdit(String id) =>
      appLocation(DemoRouteId.noteEdit, pathParameters: {'id': id});

  Uri noteDelete(String id) =>
      appLocation(DemoRouteId.noteDelete, pathParameters: {'id': id});

  Uri noteSync(String id) =>
      appLocation(DemoRouteId.noteSync, pathParameters: {'id': id});

  Uri noteClose(String id) =>
      appLocation(DemoRouteId.noteClose, pathParameters: {'id': id});

  Uri get search => appLocation(DemoRouteId.search);

  Uri searchItem(String kind, String id) => appLocation(
    DemoRouteId.searchItem,
    pathParameters: {'kind': kind, 'id': id},
  );

  Uri get lab => appLocation(DemoRouteId.lab);

  Uri get syncLab => appLocation(DemoRouteId.syncLab);

  Uri get searchLab => appLocation(DemoRouteId.searchLab);

  Uri get labNewItem => appLocation(DemoRouteId.labNewItem);

  Uri get usersLab => appLocation(DemoRouteId.usersLab);

  Uri get casesLab => appLocation(DemoRouteId.casesLab);

  Uri get casePreferences => appLocation(DemoRouteId.casePreferences);

  Uri get syncLog => appLocation(DemoRouteId.syncLog);

  /// One run of the sync log, on record [op] (1-based) when given.
  Uri syncRun(String id, {int? op}) => appLocation(
    DemoRouteId.syncRun,
    pathParameters: {'runId': id},
    query: {if (op != null && op > 1) 'op': '$op'},
  );

  Uri get logs => appLocation(LogsRouteId.logs);

  Uri logEntry(String id) =>
      appLocation(LogsRouteId.entry, pathParameters: {'id': id});

  Uri get clearLogs => appLocation(LogsRouteId.clear);

  /// The log's filters, over a log of [queries].
  Uri logsFilters({Map<String, String> queries = const {}}) =>
      appLocation(LogsRouteId.filters, query: queries);

  /// The log's download format picker, over a log of [queries].
  Uri logsDownload({Map<String, String> queries = const {}}) =>
      appLocation(LogsRouteId.download, query: queries);
}

/// What a binding makes a route with.
typedef _RouteFactory = AppRoute Function(RouteManifestMatch<Object> match);
