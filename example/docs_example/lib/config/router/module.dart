import 'package:docs_example/config/router/app_route.dart';
import 'package:docs_example/config/router/coordinator.dart';
import 'package:docs_example/config/router/sticky_query.dart';
import 'package:docs_example/config/router/tabs_path.dart';
import 'package:docs_example/features/demo/views/close_tab_dialog_view.dart';
import 'package:docs_example/features/demo/views/demo_tabs_view.dart';
import 'package:docs_example/features/demo/views/demo_view.dart';
import 'package:docs_example/features/design/views/design_discard_dialog_view.dart';
import 'package:docs_example/features/design/views/design_sheet_view.dart';
import 'package:docs_example/features/design/views/design_sort_sheet_view.dart';
import 'package:docs_example/features/design/views/design_view.dart';
import 'package:docs_example/features/docs/views/docs_contents_sheet_view.dart';
import 'package:docs_example/features/docs/views/docs_index_view.dart';
import 'package:docs_example/features/docs/views/docs_page_view.dart';
import 'package:docs_example/features/docs/views/docs_view.dart';
import 'package:docs_example/features/home/views/landing_view.dart';
import 'package:docs_example/features/lab/views/lab_new_item_sheet_view.dart';
import 'package:docs_example/features/lab/views/lab_view.dart';
import 'package:docs_example/features/lab/views/search_lab_view.dart';
import 'package:docs_example/features/lab/views/sync_lab_view.dart';
import 'package:docs_example/features/lab/views/users_lab_view.dart';
import 'package:docs_example/features/logs/views/clear_logs_dialog_view.dart';
import 'package:docs_example/features/logs/views/log_entry_sheet_view.dart';
import 'package:docs_example/features/logs/views/logs_download_sheet_view.dart';
import 'package:docs_example/features/logs/views/logs_filters_sheet_view.dart';
import 'package:docs_example/features/logs/views/logs_view.dart';
import 'package:docs_example/features/notes/views/note_delete_dialog_view.dart';
import 'package:docs_example/features/notes/views/note_detail_view.dart';
import 'package:docs_example/features/notes/views/note_edit_sheet_view.dart';
import 'package:docs_example/features/notes/views/note_new_sheet_view.dart';
import 'package:docs_example/features/notes/views/notes_view.dart';
import 'package:docs_example/features/search/model/app_search_query.dart';
import 'package:docs_example/features/search/views/search_item_sheet_view.dart';
import 'package:docs_example/features/search/views/search_tab_view.dart';
import 'package:docs_example/features/search/views/search_view.dart';
import 'package:docs_example/features/session/views/another_user_sheet_view.dart';
import 'package:docs_example/features/session/views/forget_user_dialog_view.dart';
import 'package:docs_example/features/session/views/sign_in_view.dart';
import 'package:docs_example/features/session/views/user_sheet_view.dart';
import 'package:docs_example/features/shell/views/site_shell_view.dart';
import 'package:docs_example/features/sync/views/item_sync_sheet_view.dart';
import 'package:docs_example/features/sync/views/sync_discard_dialog_view.dart';
import 'package:docs_example/features/sync/views/sync_panel_sheet_view.dart';
import 'package:docs_example/features/sync_log/views/sync_log_view.dart';
import 'package:docs_example/features/todos/views/todo_conflict_dialog_view.dart';
import 'package:docs_example/features/todos/views/todo_delete_dialog_view.dart';
import 'package:docs_example/features/todos/views/todo_detail_view.dart';
import 'package:docs_example/features/todos/views/todo_edit_sheet_view.dart';
import 'package:docs_example/features/todos/views/todo_new_sheet_view.dart';
import 'package:docs_example/features/todos/views/todos_view.dart';
import 'package:zenrouter/zenrouter.dart';

/// The id of a route or a layout in the app's manifest.
///
/// Each section declares an enum of its own ids and a fragment of its own;
/// the enums all implement this, which is what lets the fragments compose
/// into one graph — and a section's layout name the shell as its parent —
/// while no section can name another's routes by accident.
abstract interface class RouteId {}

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
final class AppRouteModule extends RouteModule<AppRoute>
    with RouteModuleBinding<AppRoute, RouteId> {
  new(super.coordinator);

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
  @override
  late final routeBindings = manifest.bind<AppRoute>(
    bindings: [
      RouteBinding(id: HomeRouteId.landing, create: (_) => LandingRoute()),
      RouteBinding(id: DesignRouteId.gallery, create: (_) => DesignRoute()),
      RouteBinding(id: DesignRouteId.sheet, create: (_) => DesignSheetRoute()),
      RouteBinding(
        id: DesignRouteId.sort,
        create: (_) => DesignSortSheetRoute(),
      ),
      RouteBinding(
        id: DesignRouteId.discard,
        create: (_) => DesignDiscardDialogRoute(),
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
      RouteBinding(
        id: DemoRouteId.signIn,
        create: (match) =>
            SignInRoute(next: match.uri.queryParameters[SignInRoute.nextKey]),
      ),
      RouteBinding(id: DemoRouteId.user, create: (_) => UserSheetRoute()),
      RouteBinding(
        id: DemoRouteId.anotherUser,
        create: (_) => AnotherUserSheetRoute(),
      ),
      RouteBinding(
        id: DemoRouteId.forgetUser,
        create: (match) =>
            ForgetUserDialogRoute(userId: match.pathParameters['id']!),
      ),
      RouteBinding(id: DemoRouteId.todos, create: (_) => TodosTab()),
      RouteBinding(
        id: DemoRouteId.todo,
        create: (match) => TodoDetailRoute(id: match.pathParameters['id']!),
      ),
      RouteBinding(id: DemoRouteId.todoNew, create: (_) => TodoNewSheetRoute()),
      RouteBinding(
        id: DemoRouteId.todoEdit,
        create: (match) => TodoEditSheetRoute(id: match.pathParameters['id']!),
      ),
      RouteBinding(
        id: DemoRouteId.todoConflict,
        create: (match) =>
            TodoConflictDialogRoute(id: match.pathParameters['id']!),
      ),
      RouteBinding(
        id: DemoRouteId.todoSync,
        create: (match) =>
            ItemSyncSheetRoute(kind: 'todos', id: match.pathParameters['id']!),
      ),
      RouteBinding(
        id: DemoRouteId.todoDelete,
        create: (match) =>
            TodoDeleteDialogRoute(id: match.pathParameters['id']!),
      ),
      RouteBinding(
        id: DemoRouteId.syncPanel,
        create: (_) => SyncPanelSheetRoute(),
      ),
      RouteBinding(
        id: DemoRouteId.syncDiscard,
        create: (_) => SyncDiscardDialogRoute(),
      ),
      RouteBinding(
        id: DemoRouteId.todoClose,
        create: (match) => CloseTabDialogRoute(
          tab: TodoDetailRoute(id: match.pathParameters['id']!),
        ),
      ),
      RouteBinding(id: DemoRouteId.notes, create: (_) => NotesTab()),
      RouteBinding(
        id: DemoRouteId.note,
        create: (match) => NoteDetailRoute(id: match.pathParameters['id']!),
      ),
      RouteBinding(id: DemoRouteId.noteNew, create: (_) => NoteNewSheetRoute()),
      RouteBinding(
        id: DemoRouteId.noteEdit,
        create: (match) => NoteEditSheetRoute(id: match.pathParameters['id']!),
      ),
      RouteBinding(
        id: DemoRouteId.noteDelete,
        create: (match) =>
            NoteDeleteDialogRoute(id: match.pathParameters['id']!),
      ),
      RouteBinding(
        id: DemoRouteId.noteSync,
        create: (match) =>
            ItemSyncSheetRoute(kind: 'notes', id: match.pathParameters['id']!),
      ),
      RouteBinding(
        id: DemoRouteId.noteClose,
        create: (match) => CloseTabDialogRoute(
          tab: NoteDetailRoute(id: match.pathParameters['id']!),
        ),
      ),
      RouteBinding(
        id: DemoRouteId.search,
        create: (match) =>
            SearchTab(queries: StickyQuery.strip(match.uri.queryParameters)),
      ),
      RouteBinding(
        id: DemoRouteId.searchItem,
        create: (match) => SearchItemSheetRoute(
          kind: match.pathParameters['kind']!,
          id: match.pathParameters['id']!,
        ),
      ),
      RouteBinding(id: DemoRouteId.lab, create: (_) => LabTab()),
      RouteBinding(id: DemoRouteId.syncLab, create: (_) => SyncLabRoute()),
      RouteBinding(id: DemoRouteId.searchLab, create: (_) => SearchLabRoute()),
      RouteBinding(
        id: DemoRouteId.labNewItem,
        create: (_) => LabNewItemSheetRoute(),
      ),
      RouteBinding(id: DemoRouteId.usersLab, create: (_) => UsersLabRoute()),
      RouteBinding(id: DemoRouteId.syncLog, create: (_) => SyncLogTab()),
      RouteBinding(
        id: LogsRouteId.logs,
        create: (match) => LogsRoute(queries: match.uri.queryParameters),
      ),
      RouteBinding(
        id: LogsRouteId.entry,
        create: (match) => LogEntrySheetRoute(id: match.pathParameters['id']!),
      ),
      RouteBinding(
        id: LogsRouteId.clear,
        create: (_) => ClearLogsDialogRoute(),
      ),
      RouteBinding(
        id: LogsRouteId.filters,
        create: (match) =>
            LogsFiltersSheetRoute(queries: match.uri.queryParameters),
      ),
      RouteBinding(
        id: LogsRouteId.download,
        create: (match) =>
            LogsDownloadSheetRoute(queries: match.uri.queryParameters),
      ),
    ],
  );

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
  late final TabsPath<AppRoute> demoTabs = TabsPath<AppRoute>.createWith(
    coordinator: _app,
    label: 'demo-tabs',
    pinned: [TodosTab(), NotesTab(), SearchTab(), LabTab(), SyncLogTab()],
    fallback: (closed) => switch (closed) {
      final DemoTab tab => demoTabs.pinned.cast<DemoTab>().firstWhere(
        (pinned) => pinned.section == tab.section,
      ),
      _ => null,
    },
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

  /// The search tab showing [search].
  Uri searchFor(AppSearchQuery search) =>
      SearchTab.locationOf(search.applyToQueries(const {}));

  Uri searchItem(String kind, String id) => appLocation(
    DemoRouteId.searchItem,
    pathParameters: {'kind': kind, 'id': id},
  );

  Uri get lab => appLocation(DemoRouteId.lab);

  Uri get syncLab => appLocation(DemoRouteId.syncLab);

  Uri get searchLab => appLocation(DemoRouteId.searchLab);

  Uri get labNewItem => appLocation(DemoRouteId.labNewItem);

  Uri get usersLab => appLocation(DemoRouteId.usersLab);

  Uri get syncLog => appLocation(DemoRouteId.syncLog);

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
