import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:zenrouter/zenrouter.dart';

import 'package:docs_example/demo/app_tabs_view.dart';
import 'package:docs_example/demo/coming_next_page.dart';
import 'package:docs_example/demo/demo_gate.dart';
import 'package:docs_example/demo/sign_in_page.dart';
import 'package:docs_example/app/router/app_route.dart';
import 'package:docs_example/app/router/coordinator.dart';
import 'package:docs_example/app/router/not_found.dart';
import 'package:docs_example/app/router/route_id.dart';
import 'package:docs_example/app/router/sheet_route.dart';
import 'package:docs_example/app/router/shell.dart';
import 'package:docs_example/app/router/sign_in_rule.dart';

/// The ids of the demo app.
enum DemoRouteId implements RouteId {
  /// The demo section of the site: the sign-in, or the tab shell with what
  /// is pushed over it.
  layout,

  /// The tab shell: todos, notes, search, lab and the sync log.
  shell,

  /// `/app` itself, which goes on to the first tab.
  root,
  signIn,
  todos,
  todo,
  notes,
  note,
  search,
  lab,
  syncLab,
  searchLab,
  usersLab,
  syncLog,
}

/// The tabs, in the order the tab bar shows them.
const demoTabIds = [
  DemoRouteId.todos,
  DemoRouteId.notes,
  DemoRouteId.search,
  DemoRouteId.lab,
  DemoRouteId.syncLog,
];

/// Everything under `/app`.
///
/// Two layouts share the prefix. `layout` is the site's demo section, a
/// stack: the sign-in, or the tab shell with a todo, a note or a lab
/// experiment pushed over it. `shell` is the tab shell, an indexed layout
/// whose fixed children are the five tabs. A page that is not a tab — a
/// todo, a lab experiment, a sheet — is pushed on the section's stack above
/// the tab shell, and names the tab it belongs to (a [StackedRoute]), which
/// is how `/app/todos/42` opened by a link finds the todo tab beneath it.
final demoManifestFragment = RouteManifestFragment<RouteId>(
  name: 'demo',
  idCodec: routeIdCodec(DemoRouteId.values),
  layouts: [
    RouteManifestLayout<RouteId>.stack(
      id: DemoRouteId.layout,
      path: '/app',
      parentId: ShellRouteId.shell,
    ),
    RouteManifestLayout<RouteId>.indexed(
      id: DemoRouteId.shell,
      path: '/app',
      parentId: DemoRouteId.layout,
      childIds: demoTabIds,
    ),
  ],
  routes: [
    for (final (id, path, parent) in const [
      (DemoRouteId.root, '/app', DemoRouteId.layout),
      (DemoRouteId.signIn, '/app/sign-in', DemoRouteId.layout),
      (DemoRouteId.todos, '/app/todos', DemoRouteId.shell),
      (DemoRouteId.notes, '/app/notes', DemoRouteId.shell),
      (DemoRouteId.search, '/app/search', DemoRouteId.shell),
      (DemoRouteId.lab, '/app/lab', DemoRouteId.shell),
      (DemoRouteId.syncLog, '/app/sync-log', DemoRouteId.shell),
      (DemoRouteId.todo, '/app/todos/:id', DemoRouteId.layout),
      (DemoRouteId.note, '/app/notes/:id', DemoRouteId.layout),
      (DemoRouteId.syncLab, '/app/lab/sync', DemoRouteId.layout),
      (DemoRouteId.searchLab, '/app/lab/search', DemoRouteId.layout),
      (DemoRouteId.usersLab, '/app/lab/users', DemoRouteId.layout),
    ])
      RouteManifestRoute<RouteId>(id: id, path: path, parentId: parent),
  ],
);

final demoRouteBindings = <RouteBinding<RouteId, AppRoute>>[
  RouteBinding(id: DemoRouteId.root, create: (_) => DemoIndexRoute()),
  RouteBinding(
    id: DemoRouteId.signIn,
    create: (match) => SignInRoute(next: match.uri.queryParameters['next']),
  ),
  RouteBinding(id: DemoRouteId.todos, create: (_) => TodosRoute()),
  RouteBinding(
    id: DemoRouteId.todo,
    create: (match) => TodoRoute(id: match.pathParameters['id']!),
  ),
  RouteBinding(id: DemoRouteId.notes, create: (_) => NotesRoute()),
  RouteBinding(
    id: DemoRouteId.note,
    create: (match) => NoteRoute(id: match.pathParameters['id']!),
  ),
  RouteBinding(id: DemoRouteId.search, create: (_) => DemoSearchRoute()),
  RouteBinding(id: DemoRouteId.lab, create: (_) => LabRoute()),
  RouteBinding(id: DemoRouteId.syncLab, create: (_) => SyncLabRoute()),
  RouteBinding(id: DemoRouteId.searchLab, create: (_) => SearchLabRoute()),
  RouteBinding(id: DemoRouteId.usersLab, create: (_) => UsersLabRoute()),
  RouteBinding(id: DemoRouteId.syncLog, create: (_) => SyncLogRoute()),
];

/// The demo section of the site: its stack, and the gate that sends a
/// visitor to the sign-in when the session goes away under them.
class DemoLayout extends AppRoute with RouteLayout<AppRoute> {
  @override
  Type? get layout => SiteShellLayout;

  @override
  StackPath<RouteUnique> resolvePath(covariant AppCoordinator coordinator) =>
      coordinator.demoPath;

  @override
  Widget build(covariant AppCoordinator coordinator, BuildContext context) =>
      DemoGate(coordinator: coordinator, child: buildPath(coordinator));
}

/// The demo's tabs: a strip of them over an `IndexedStackPathBuilder`, so
/// every tab keeps its state while another is on screen — inside the site's
/// shell, which stays the one `AppShell` on screen.
class AppShellLayout extends AppRoute with RouteLayout<AppRoute> {
  @override
  Type? get layout => DemoLayout;

  @override
  StackPath<RouteUnique> resolvePath(covariant AppCoordinator coordinator) =>
      coordinator.demoTabs;

  @override
  Widget build(covariant AppCoordinator coordinator, BuildContext context) =>
      AppTabsView(coordinator: coordinator);
}

/// `/app`: the demo starts at its first tab.
class DemoIndexRoute extends AppRoute with RouteRedirect<AppRoute> {
  @override
  Type? get layout => DemoLayout;

  @override
  Uri toUri() => appLocation(DemoRouteId.root);

  @override
  AppRoute redirect() => TodosRoute();

  @override
  Widget build(covariant AppCoordinator coordinator, BuildContext context) =>
      const SizedBox.shrink();
}

/// `/app/sign-in?next=`: who is using this device?
///
/// Someone who is signed in already is sent on to [next] at once. `next` is
/// a query parameter, not part of the route's identity: the sign-in is one
/// screen however many guarded URLs sent a visitor to it.
class SignInRoute extends AppRoute
    with RouteQueryParameters, RouteRedirect<AppRoute> {
  SignInRoute({String? next})
    : queryNotifier = ValueNotifier({
        if (next != null && next.isNotEmpty) 'next': next,
      });

  @override
  final ValueNotifier<Map<String, String>> queryNotifier;

  /// Where to go once somebody is signed in.
  String? get next => query('next');

  @override
  Type? get layout => DemoLayout;

  @override
  Uri toUri() => appLocation(DemoRouteId.signIn, query: queries);

  @override
  Future<AppRoute> redirectWith(covariant AppCoordinator coordinator) async {
    final session = coordinator.services.session;
    if (!session.isReady) await session.ready;
    if (!session.value.signedIn) return this;
    return destination(coordinator);
  }

  /// The route [next] names — or the first tab, for a `next` that is
  /// missing, unknown, or the sign-in itself.
  Future<AppRoute> destination(AppCoordinator coordinator) async {
    final next = this.next;
    final uri = next == null ? null : Uri.tryParse(next);
    if (uri == null || !uri.path.startsWith('/')) return TodosRoute();
    final route = await coordinator.parseRouteFromUri(uri);
    return switch (route) {
      null || SignInRoute() || NotFoundRoute() => TodosRoute(),
      final route => route,
    };
  }

  @override
  Widget build(covariant AppCoordinator coordinator, BuildContext context) =>
      SignInPage(coordinator: coordinator, route: this);
}

/// A screen of the demo that needs somebody signed in.
abstract class SignedInRoute extends AppRoute with RouteRedirectRule<AppRoute> {
  @override
  List<RedirectRule> get redirectRules => const [SignInRequiredRule()];

  /// What this screen will be, for the placeholder that stands in for it.
  DemoFeature get feature;

  @override
  Widget build(covariant AppCoordinator coordinator, BuildContext context) =>
      ComingNextPage(feature: feature);
}

/// A tab of the demo's tab shell.
abstract class DemoTabRoute extends SignedInRoute {
  @override
  Type? get layout => AppShellLayout;
}

/// A page of the demo pushed over the tab shell, beneath which its [parent]
/// tab stays.
abstract class DemoPageRoute extends SignedInRoute implements StackedRoute {
  @override
  Type? get layout => DemoLayout;
}

/// `/app/todos`.
class TodosRoute extends DemoTabRoute {
  @override
  DemoFeature get feature => DemoFeature.todos;

  @override
  Uri toUri() => appLocation(DemoRouteId.todos);
}

/// `/app/todos/:id`, over the todo tab.
class TodoRoute extends DemoPageRoute {
  TodoRoute({required this.id});

  final String id;

  @override
  List<Object?> get props => [id];

  @override
  AppRoute get parent => TodosRoute();

  @override
  DemoFeature get feature => DemoFeature.todo;

  @override
  Uri toUri() => appLocation(DemoRouteId.todo, pathParameters: {'id': id});
}

/// `/app/notes`.
class NotesRoute extends DemoTabRoute {
  @override
  DemoFeature get feature => DemoFeature.notes;

  @override
  Uri toUri() => appLocation(DemoRouteId.notes);
}

/// `/app/notes/:id`, over the notes tab.
class NoteRoute extends DemoPageRoute {
  NoteRoute({required this.id});

  final String id;

  @override
  List<Object?> get props => [id];

  @override
  AppRoute get parent => NotesRoute();

  @override
  DemoFeature get feature => DemoFeature.note;

  @override
  Uri toUri() => appLocation(DemoRouteId.note, pathParameters: {'id': id});
}

/// `/app/search`.
class DemoSearchRoute extends DemoTabRoute {
  @override
  DemoFeature get feature => DemoFeature.search;

  @override
  Uri toUri() => appLocation(DemoRouteId.search);
}

/// `/app/lab`.
class LabRoute extends DemoTabRoute {
  @override
  DemoFeature get feature => DemoFeature.lab;

  @override
  Uri toUri() => appLocation(DemoRouteId.lab);
}

/// `/app/lab/sync`, over the lab tab.
class SyncLabRoute extends DemoPageRoute {
  @override
  AppRoute get parent => LabRoute();

  @override
  DemoFeature get feature => DemoFeature.syncLab;

  @override
  Uri toUri() => appLocation(DemoRouteId.syncLab);
}

/// `/app/lab/search`, over the lab tab.
class SearchLabRoute extends DemoPageRoute {
  @override
  AppRoute get parent => LabRoute();

  @override
  DemoFeature get feature => DemoFeature.searchLab;

  @override
  Uri toUri() => appLocation(DemoRouteId.searchLab);
}

/// `/app/lab/users`, over the lab tab.
class UsersLabRoute extends DemoPageRoute {
  @override
  AppRoute get parent => LabRoute();

  @override
  DemoFeature get feature => DemoFeature.usersLab;

  @override
  Uri toUri() => appLocation(DemoRouteId.usersLab);
}

/// `/app/sync-log`.
class SyncLogRoute extends DemoTabRoute {
  @override
  DemoFeature get feature => DemoFeature.syncLog;

  @override
  Uri toUri() => appLocation(DemoRouteId.syncLog);
}
