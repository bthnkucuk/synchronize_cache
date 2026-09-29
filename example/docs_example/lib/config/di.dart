import 'dart:async';

import 'package:docs_example/config/router/coordinator.dart';
import 'package:docs_example/config/router/module.dart';
import 'package:docs_example/config/router/route_seo_sync.dart';
import 'package:docs_example/config/theme/theme_mode_cubit.dart';
import 'package:docs_example/core/device.dart';
import 'package:docs_example/core/leave_guard.dart';
import 'package:docs_example/core/logging/log_store_observer.dart';
import 'package:docs_example/core/logging/logging.dart';
import 'package:docs_example/core/seo/meta_sink.dart';
import 'package:docs_example/core/seo/platform_meta_sink.dart';
import 'package:docs_example/core/tooltips_follow_navigation.dart';
import 'package:docs_example/database/device_database.dart';
import 'package:docs_example/database/device_search.dart';
import 'package:docs_example/design/design.dart';
import 'package:docs_example/features/demo/cubit/demo_drafts.dart';
import 'package:docs_example/features/demo/cubit/demo_window_cubit.dart';
import 'package:docs_example/features/demo/demo_host.dart';
import 'package:docs_example/features/demo/demo_windows.dart';
import 'package:docs_example/features/docs/cubit/docs_index.dart';
import 'package:docs_example/features/docs/data/docs_library.dart';
import 'package:docs_example/features/docs/data/docs_source.dart';
import 'package:docs_example/features/docs/views/docs_page_view.dart';
import 'package:docs_example/features/logs/data/log_store.dart';
import 'package:docs_example/features/session/data/device_settings.dart';
import 'package:docs_example/features/shell/site_navigation.dart';
import 'package:flutter/widgets.dart';
import 'package:get_it/get_it.dart';

/// The app's service locator — ire's `DI`: what the app keeps for as long
/// as it runs, registered once before `runApp` ([setupDependencies]).
///
/// Screens read what they share from here — `DI.coordinator`, `DI.docs` —
/// and provide what is theirs alone (a page's reader, a field's controller)
/// with a `BlocSignalProvider`, which owns and closes it. Tests register
/// their own ([registerDependencies]) and reset it.
///
/// The demo's session (`DI.session`) is not one of these: it is the demo's,
/// in a part of the app the web build downloads the first time the demo
/// opens, and the demo registers it the first time it asks for it.
// ignore: non_constant_identifier_names — ire's name for it.
final GetIt DI = GetIt.instance;

/// Opens the device's database and registers the app's services — the
/// theme among them, read from its storage as it is made. The device's
/// search engine, with the docs index, starts after the first frame
/// ([startServices]): the landing page does not wait for it.
///
/// The [Talker] is registered before this, by `bootstrap`: the coordinator's
/// route observer and every service write to it, and from here on its
/// lines are kept in the device's database ([LogStore]).
Future<void> setupDependencies({
  required Device device,
  required DocsSource docsSource,
}) async {
  final deviceDb = DeviceDatabase.open(name: device.settingsDatabaseName);
  final settings = DeviceSettings(deviceDb);
  final docs = DocsLibrary(docsSource);
  final search = deviceSearch(deviceDb, docs);
  final logs = LogStore(db: deviceDb, search: search);
  // The log is kept from here on — the lines written since talker was set
  // up come first.
  if (DI.isRegistered<LogStoreObserver>()) DI<LogStoreObserver>().attach(logs);
  registerDependencies(
    device: device,
    deviceDb: deviceDb,
    settings: settings,
    themeMode: ThemeModeCubit(),
    docs: docs,
    search: search,
    logs: logs,
    docsIndex: DocsIndex(db: deviceDb, library: docs, search: search),
  );
}

/// The device database's search engine, with every kind the device
/// indexes: the docs' pages and the app's log.
DeviceSearch deviceSearch(DeviceDatabase db, DocsLibrary docs) => DeviceSearch(
  db: db,
  tables: [DocsIndex.searchTable(db, docs), LogStore.searchTable(db)],
  config: docsSearchConfig,
);

/// Registers the app's services — and, last, the coordinator, whose routes
/// and rules read them, with what follows it: the site's navigation
/// ([SiteNavigation]), the log of navigations, and what keeps the
/// document's title and head in step with the page on screen
/// ([RouteSeoSync]; its tags go to [meta], the document's head in a
/// browser by default). Tests call this with
/// in-memory databases and a backend that lives in memory.
void registerDependencies({
  required Device device,
  required DeviceDatabase deviceDb,
  required DeviceSettings settings,
  required ThemeModeCubit themeMode,
  required DocsLibrary docs,
  required DeviceSearch search,
  required LogStore logs,
  required DocsIndex docsIndex,
  MetaSink? meta,
}) {
  if (DI.isRegistered<LogStoreObserver>()) DI<LogStoreObserver>().attach(logs);
  DI
    ..registerSingleton<Device>(device)
    ..registerSingleton<DeviceDatabase>(deviceDb)
    ..registerSingleton<DeviceSettings>(settings)
    ..registerSingleton<ThemeModeCubit>(themeMode)
    ..registerSingleton<DocsLibrary>(docs)
    ..registerSingleton<DeviceSearch>(search)
    ..registerSingleton<LogStore>(logs)
    ..registerSingleton<DocsIndex>(docsIndex)
    ..registerSingleton<AppCoordinator>(AppCoordinator());
  // What follows the coordinator: the demo's windows on the page (each with
  // its chrome and the unsaved edits of its tabs, which outlive its screens
  // and are read by the site's frame and the sheets over the window), the
  // site's navigation (the section on screen, where the demo's window goes
  // back to), the log of navigations, and the document's title and head.
  DI
    ..registerSingleton<DemoWindows>(DI.coordinator.module.windows)
    ..registerSingleton<SiteNavigation>(SiteNavigation(DI.coordinator));
  logNavigations(DI.coordinator);
  dismissTooltipsOnNavigation(DI.coordinator);
  DI.registerSingleton<RouteSeoSync>(
    RouteSeoSync(coordinator: DI.coordinator, sink: meta ?? platformMetaSink())
      ..start(),
  );
  // A refresh or a closed browser tab asks first while a tab of any window
  // holds an edit that is not saved: the drafts live in memory only.
  DI.registerSingleton<LeaveGuard>(
    LeaveGuard.ofPlatform(
      unsaved: () =>
          DI.windows.all.any((window) => window.drafts.value.isNotEmpty),
    ),
  );
}

/// Loads every part of the app that the web build downloads on demand —
/// the demo, the log's page, the design gallery, the docs' renderer and
/// the code blocks' highlighter — and starts the demo: what a native build
/// does before its first frame. On the Dart VM the parts are in the binary
/// and this completes at once; so a native build never shows a part on its
/// way, and signs in whoever was signed in when it last ran at startup, as
/// it always did.
Future<void> loadEveryPart() => Future.wait([
  DI.coordinator.module.demo.start(),
  for (final part in [
    AppRouteModule.logsPart,
    AppRouteModule.designPart,
    DocsPageView.renderer,
  ])
    part.load(),
  AppCodeBlock.loadHighlighter(),
]);

/// Starts the background work: the device's search engine — the log is
/// indexed from here on — and bringing the docs index up to date with the
/// pages. (The demo signs in whoever was signed in when the app last ran
/// once the demo starts: at startup on a native build, the first time the
/// demo opens on the web.)
///
/// The docs index starts once the app's first frame is out: the first time
/// the app runs on a device it reads and parses every page, and the landing
/// page does not wait for that. The pages are then parsed one per task
/// ([DocsLibrary.page]), so frames go on between them.
void startServices() {
  unawaited(
    DI.search.start().then(
      (_) {},
      onError: (Object error, StackTrace stackTrace) => log(
        LogTopic.search,
        'The search engine could not start',
        level: LogLevel.error,
        error: error,
        stackTrace: stackTrace,
      ),
    ),
  );
  final docsIndex = DI.docsIndex;
  unawaited(WidgetsBinding.instance.endOfFrame.then((_) => docsIndex.start()));
}

/// Ends the session and closes the databases, the user's first — then
/// forgets the services. The coordinator is the widget tree's to dispose.
/// The log keeps what was written until here, and nothing after.
Future<void> closeDependencies() async {
  if (DI.isRegistered<LogStoreObserver>()) {
    DI<LogStoreObserver>().detach(DI.logs);
  }
  await DI.logs.close();
  await DemoHost.close();
  await DI.docsIndex.close();
  DI.search.dispose();
  await DI.themeMode.close();
  await DI.windows.closeAll();
  await DI<DeviceDatabase>().close();
  DI<RouteSeoSync>().dispose();
  await DI.unregister<RouteSeoSync>();
  DI<LeaveGuard>().dispose();
  await DI.unregister<LeaveGuard>();
  await DI.unregister<SiteNavigation>();
  await DI.unregister<AppCoordinator>();
  await DI.unregister<DemoWindows>();
  await DI.unregister<DocsIndex>();
  await DI.unregister<LogStore>();
  await DI.unregister<DeviceSearch>();
  await DI.unregister<DocsLibrary>();
  await DI.unregister<ThemeModeCubit>();
  await DI.unregister<DeviceSettings>();
  await DI.unregister<DeviceDatabase>();
  await DI.unregister<Device>();
}

/// The app's services by name — ire's `GetItX`.
extension GetItX on GetIt {
  AppCoordinator get coordinator => get<AppCoordinator>();
  SiteNavigation get site => get<SiteNavigation>();
  Talker get talker => get<Talker>();
  Device get device => get<Device>();
  DeviceSettings get settings => get<DeviceSettings>();
  ThemeModeCubit get themeMode => get<ThemeModeCubit>();
  DocsLibrary get docs => get<DocsLibrary>();
  DeviceSearch get search => get<DeviceSearch>();
  LogStore get logs => get<LogStore>();
  DocsIndex get docsIndex => get<DocsIndex>();

  /// The demo's windows on the page, one device each.
  DemoWindows get windows => get<DemoWindows>();

  /// The chrome of the window the reader is in: maximized, the sidebar.
  DemoWindowCubit get demoWindow => windows.focused.chrome;

  /// The unsaved edits of the tabs of the window the router drives.
  DemoDrafts get drafts => windows.target.drafts;
}
