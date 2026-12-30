import 'dart:async';

import 'package:bloc_signals_hydrate/bloc_signals_hydrate.dart';
import 'package:connectivity_plus/connectivity_plus.dart' show Connectivity;
import 'package:docs_example/app.dart';
import 'package:docs_example/config/di.dart';
import 'package:docs_example/config/router/coordinator.dart';
import 'package:docs_example/config/router/sticky_query.dart';
import 'package:docs_example/config/theme/theme_mode_cubit.dart';
import 'package:docs_example/core/device.dart';
import 'package:docs_example/core/seo/meta_sink.dart';
import 'package:docs_example/database/database.dart';
import 'package:docs_example/database/device_database.dart';
import 'package:docs_example/database/device_search.dart';
import 'package:docs_example/features/demo/data/window_tab_memory.dart';
import 'package:docs_example/features/docs/cubit/docs_index.dart';
import 'package:docs_example/features/docs/data/docs_library.dart';
import 'package:docs_example/features/docs/data/docs_source.dart';
import 'package:docs_example/features/logs/data/log_store.dart';
import 'package:docs_example/features/search/views/search_view.dart';
import 'package:docs_example/features/session/cubit/session_cubit.dart';
import 'package:docs_example/features/session/data/auth_client.dart';
import 'package:docs_example/features/session/data/device_settings.dart';
import 'package:docs_example/features/session/data/session.dart';
import 'package:docs_example/features/shell/site_navigation.dart';
import 'package:docs_example/features/sync/data/sync_leadership.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:zentoast/zentoast.dart';

import 'docs_bundle.dart';
import 'fake_backend.dart';

/// Widths the tests look at the app in.
enum TestScreen {
  narrow(Size(320, 640)),
  phone(Size(390, 844)),
  tablet(Size(900, 1000)),
  desktop(Size(1440, 900));

  const new(this.size);

  final Size size;
}

/// The app as `bootstrap` builds it — the same services in `DI`, the same
/// `App` — with in-memory databases, the pages from [DocsTestBundle], a
/// backend that lives in memory, and no live feed.
///
/// A widget test runs in a fake-async zone, and a future of another zone
/// never completes in it. So nothing here touches a database until [pump]:
/// every database is opened, signed in and closed from the test's own zone,
/// the fake clock driving it ([drive]). The device's search engine is not
/// started: a test that searches starts it with
/// `drive(tester, docsIndex.start())`, or `search.start()` for the log
/// alone. The log is kept — in the app's own device database — from
/// [pump] on.
/// The devtools are off, as in a run without `ZENROUTER_DEVTOOLS`. The
/// document's tags go to [meta] — nowhere, as off the web, unless a test
/// wants to read them.
final class TestApp {
  new({
    required DocsTestBundle bundle,
    DocsSource? docsSource,
    this.device = const Device('A'),
    this.signedIn,
    this.signedInOn = const {},
    ThemeMode themeMode = ThemeMode.light,
    this.meta,
    SyncLeadership Function(String name)? leadership,
    this.followLifecycle = false,
    this.connectivity,
    FakeBackend? backend,
    Uri? backendUrl,
    this.socketIo = false,
  }) : backend = backend ?? FakeBackend() {
    deviceDb = DeviceDatabase(NativeDatabase.memory());
    settings = DeviceSettings(deviceDb);
    final url = backendUrl ?? Uri.parse('http://backend.test');
    final client = this.backend.client;
    final environment = SessionEnvironment(
      backendUrl: url,
      device: device,
      auth: AuthClient(backendUrl: url, client: client),
      openDatabase: (_) => AppDatabase(NativeDatabase.memory()),
      client: client,
      liveUpdates: false,
      // A test's other tabs of the device (`FakeLeadershipGroup`); this one
      // leads when none is given.
      leadership: leadership,
      followLifecycle: followLifecycle,
      connectivity: connectivity,
      socketIoUpdates: socketIo,
    );
    docs = DocsLibrary(docsSource ?? AssetDocsSource(bundle: bundle));
    theme = ThemeModeCubit(
      storage: MemoryHydratedStorage(),
      initial: themeMode,
    );
    session = SessionCubit(
      device: device,
      settings: settings,
      openSession: (userId) => Session.open(environment, userId: userId),
      deleteDatabase: (_) async {},
      releaseScreens: () async {},
    );
    _backendUrl = url;
    search = deviceSearch(deviceDb, docs);
    logs = LogStore(db: deviceDb, search: search);
    docsIndex = DocsIndex(db: deviceDb, library: docs, search: search);
  }

  final Device device;

  /// Who was signed in when the app last ran — signed in again at startup.
  final String? signedIn;

  /// Who was signed in last on each other device, by id — signed in again
  /// when a window opens for it.
  final Map<String, String> signedInOn;

  /// Where the document's tags go; nowhere when `null`.
  final MetaSink? meta;

  /// Whether every device's sessions follow the app's lifecycle, and the
  /// network ([connectivity]), as the app's do — off unless a test says.
  final bool followLifecycle;
  final Connectivity? connectivity;

  /// Whether the sessions' readings are woken over socket.io, as the app's
  /// are: with a [backend] given and the address of a `SocketIoTestServer`
  /// over it as the backend's (the requests go to the backend in memory
  /// whatever their host) — off unless a test says.
  final bool socketIo;

  final FakeBackend backend;
  late final Uri _backendUrl;
  late final DeviceDatabase deviceDb;
  late final DeviceSettings settings;
  late final DocsLibrary docs;
  late final ThemeModeCubit theme;
  late final SessionCubit session;

  /// The device's search engine: the docs and the log. Started by
  /// `docsIndex.start()`, or by a test that searches the log.
  late final DeviceSearch search;

  /// The log's store: every line the app writes while it is pumped.
  late final LogStore logs;
  late final DocsIndex docsIndex;
  late AppCoordinator coordinator;

  /// The session of every other device a window was opened for, by id —
  /// made the way the page's own is: its settings and its users' databases
  /// in memory, the same backend in memory, no live feed.
  final Map<String, SessionCubit> sessionsOf = {};

  /// Opens the session of [device], another device than the page's — or
  /// the page's own again, after its window was closed.
  OpenedDevice _openDevice(Device device, {required bool page}) {
    final deviceDb = page ? null : DeviceDatabase(NativeDatabase.memory());
    final environment = SessionEnvironment(
      backendUrl: _backendUrl,
      device: device,
      auth: AuthClient(backendUrl: _backendUrl, client: backend.client),
      openDatabase: (_) => AppDatabase(NativeDatabase.memory()),
      client: backend.client,
      liveUpdates: false,
      followLifecycle: followLifecycle,
      connectivity: connectivity,
      socketIoUpdates: socketIo,
    );
    final opened = SessionCubit(
      device: device,
      settings: deviceDb == null ? settings : DeviceSettings(deviceDb),
      openSession: (userId) => Session.open(environment, userId: userId),
      deleteDatabase: (_) async {},
      releaseScreens: () async {},
    );
    sessionsOf[device.id] = opened;
    final last = page ? null : signedInOn[device.id];
    unawaited(
      last == null
          ? opened.restore()
          : DeviceSettings(deviceDb!)
                .rememberSignIn(last)
                .then((_) => opened.restore()),
    );
    return (
      session: opened,
      close: () async {
        await opened.close();
        await deviceDb?.close();
      },
    );
  }

  /// The session of the window of device [id].
  SessionCubit sessionOf(String id) =>
      id == device.id ? session : sessionsOf[id]!;

  /// Pumps the app opened at [location] — the URL a browser would load, or
  /// reload — on [screen]. [seed] writes into the signed-in user's
  /// databases before the app is built — what a refresh finds there.
  /// [beforeFirstFrame] runs where `bootstrap` starts the background work:
  /// the services are registered, `runApp` has been called, and the app's
  /// first frame has not been drawn yet.
  Future<void> pump(
    WidgetTester tester, {
    String location = '/',
    TestScreen screen = TestScreen.desktop,
    Future<void> Function(Session session)? seed,
    VoidCallback? beforeFirstFrame,
  }) async {
    tester.view
      ..physicalSize = screen.size
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    tester.binding.platformDispatcher.defaultRouteNameTestValue = location;
    addTearDown(
      tester.binding.platformDispatcher.clearDefaultRouteNameTestValue,
    );
    // Every app opens its first search palette empty.
    SearchRoute.forgetLast();
    // What the page kept of each window's tab lasts through a refresh — a
    // second pump of the same test — and not into the next test.
    addTearDown(WindowTabMemory.clear);
    final query = Uri.parse(location).queryParameters;
    StickyQuery.configure({
      if (query.containsKey('device')) 'device': query['device']!,
    });
    addTearDown(() => StickyQuery.configure(const {}));

    final signedIn = this.signedIn;
    if (signedIn != null) {
      await drive(tester, settings.rememberSignIn(signedIn));
    }
    await drive(tester, session.restore());
    if (session.value.session case final opened? when seed != null) {
      await drive(tester, seed(opened));
    }

    registerDependencies(
      device: device,
      deviceDb: deviceDb,
      settings: settings,
      themeMode: theme,
      docs: docs,
      search: search,
      logs: logs,
      docsIndex: docsIndex,
      meta: meta,
    );
    // The demo's session, registered before the demo asks for it — and
    // makes one of its own, against the real backend — and how the session
    // of any other device a window opens for is made.
    DI
      ..registerSingleton<SessionCubit>(session)
      ..registerSingleton<DeviceSessionMaker>(DeviceSessionMaker(_openDevice));
    coordinator = DI.coordinator;
    if (beforeFirstFrame == null) {
      await tester.pumpWidget(ToastProvider.create(child: const App()));
    } else {
      // What `pumpWidget` does, with what `bootstrap` does between `runApp`
      // and the first frame.
      tester.binding
        ..attachRootWidget(
          tester.binding.wrapWithDefaultView(
            ToastProvider.create(child: const App()),
          ),
        )
        ..scheduleFrame();
      beforeFirstFrame();
      await tester.pump();
    }
    await settle(tester);
  }

  /// Lets the router, the rules and the pages finish what they started.
  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
  }

  /// Waits for [future] — work of the app's databases — while the fake
  /// clock moves on, so its timers and microtasks run.
  static Future<T> drive<T>(WidgetTester tester, Future<T> future) async {
    var done = false;
    T? value;
    Object? error;
    StackTrace? stackTrace;
    future.then(
      (result) {
        value = result;
        done = true;
      },
      onError: (Object e, StackTrace s) {
        error = e;
        stackTrace = s;
        done = true;
      },
    );
    for (var i = 0; i < 500 && !done; i++) {
      await tester.pump(const Duration(milliseconds: 10));
      // A future that completes in the root zone — `Future.value()` of a
      // cancelled broadcast subscription, which every sync run awaits — is
      // not flushed by the fake clock: the real event loop gets a turn.
      if (!done && i % 10 == 9) await realTurn(tester);
    }
    if (!done) throw TimeoutException('$future did not complete');
    if (error != null) Error.throwWithStackTrace(error!, stackTrace!);
    return value as T;
  }

  /// Gives the real event loop a turn, so what waits on a future of the root
  /// zone goes on.
  static Future<void> realTurn(WidgetTester tester) =>
      tester.runAsync(() => Future<void>.delayed(Duration.zero));

  /// Lets a sync run the app started — a button, a tap on the status —
  /// finish: its end waits on the root zone ([realTurn]).
  Future<void> settleSync(WidgetTester tester) async {
    final sync = session.value.session?.sync.service;
    for (var i = 0; i < 50; i++) {
      await realTurn(tester);
      await tester.pump(const Duration(milliseconds: 20));
      if (sync == null || !sync.value.isSyncing) break;
    }
    await settle(tester);
  }

  /// Lets every toast time out and every zentoast timer run: a test that
  /// made the app show a toast calls this before it closes the app.
  static Future<void> letToastsGo(WidgetTester tester) async {
    for (var i = 0; i < 12; i++) {
      await tester.pump(const Duration(seconds: 2));
    }
  }

  /// Where the app is, as the address bar shows it.
  Uri get location => coordinator.currentUri;

  /// How the site's own navigation opens things: its sections, its links.
  SiteNavigation get site => DI.site;

  /// Takes the app down: the widget tree, then the router, then the
  /// session and the databases — in the zone they were used in — and
  /// forgets the services. The demo ends its session when its part was
  /// loaded; when it never was, the session is closed here.
  Future<void> close(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    coordinator.dispose();
    await drive(tester, closeDependencies());
    if (DI.isRegistered<SessionCubit>()) {
      await drive(tester, session.close());
      await DI.unregister<SessionCubit>();
    }
    if (DI.isRegistered<DeviceSessionMaker>()) {
      await DI.unregister<DeviceSessionMaker>();
    }
    await tester.pump(const Duration(seconds: 1));
  }
}
