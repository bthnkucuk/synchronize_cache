import 'dart:async';

import 'package:docs_example/config/router/coordinator.dart';
import 'package:docs_example/config/theme/theme_mode_cubit.dart';
import 'package:docs_example/core/device.dart';
import 'package:docs_example/database/device_database.dart';
import 'package:docs_example/features/demo/cubit/demo_drafts.dart';
import 'package:docs_example/features/demo/cubit/demo_window_cubit.dart';
import 'package:docs_example/features/docs/cubit/docs_index.dart';
import 'package:docs_example/features/docs/data/docs_library.dart';
import 'package:docs_example/features/docs/data/docs_source.dart';
import 'package:docs_example/features/session/cubit/session_cubit.dart';
import 'package:docs_example/features/session/data/device_settings.dart';
import 'package:docs_example/features/session/data/session.dart';
import 'package:get_it/get_it.dart';
import 'package:talker_flutter/talker_flutter.dart';

/// The app's service locator — ire's `DI`: what the app keeps for as long
/// as it runs, registered once before `runApp` ([setupDependencies]).
///
/// Screens read what they share from here — `DI.coordinator`,
/// `DI.session` — and provide what is theirs alone (a page's reader, a
/// field's controller) with a `BlocSignalProvider`, which owns and closes
/// it. Tests register their own ([registerDependencies]) and reset it.
// ignore: non_constant_identifier_names — ire's name for it.
final GetIt DI = GetIt.instance;

/// Opens the device's database, reads what the first frame needs — the
/// theme — and registers the app's services. The session and the docs index
/// start after the first frame ([startServices]): the landing page does not
/// wait for either.
///
/// The [Talker] is registered before this, by `bootstrap`: the coordinator's
/// route observer and every service write to it.
Future<void> setupDependencies({
  required Device device,
  required Uri backendUrl,
  required DocsSource docsSource,
}) async {
  final deviceDb = DeviceDatabase.open(name: device.settingsDatabaseName);
  final settings = DeviceSettings(deviceDb);
  // Sign-ins go through the device's network switch, like every other
  // request of the demo.
  final environment = SessionEnvironment(
    backendUrl: backendUrl,
    device: device,
  );
  final docs = DocsLibrary(docsSource);
  registerDependencies(
    device: device,
    deviceDb: deviceDb,
    settings: settings,
    themeMode: await ThemeModeCubit.load(settings),
    session: SessionCubit(
      device: device,
      settings: settings,
      openSession: (userId) => Session.open(environment, userId: userId),
    ),
    docs: docs,
    docsIndex: DocsIndex(db: deviceDb, library: docs),
  );
}

/// Registers the app's services — and, last, the coordinator, whose routes
/// and rules read them. Tests call this with in-memory databases and a
/// backend that lives in memory.
void registerDependencies({
  required Device device,
  required DeviceDatabase deviceDb,
  required DeviceSettings settings,
  required ThemeModeCubit themeMode,
  required SessionCubit session,
  required DocsLibrary docs,
  required DocsIndex docsIndex,
}) {
  DI
    ..registerSingleton<Device>(device)
    ..registerSingleton<DeviceDatabase>(deviceDb)
    ..registerSingleton<DeviceSettings>(settings)
    ..registerSingleton<ThemeModeCubit>(themeMode)
    ..registerSingleton<SessionCubit>(session)
    ..registerSingleton<DocsLibrary>(docs)
    ..registerSingleton<DocsIndex>(docsIndex)
    // The demo's window, and the unsaved edits of its tabs: they outlive
    // the window's screens and are read by the site's frame and the sheets
    // over the window.
    ..registerSingleton<DemoWindowCubit>(DemoWindowCubit())
    ..registerSingleton<DemoDrafts>(DemoDrafts())
    ..registerSingleton<AppCoordinator>(AppCoordinator());
}

/// Starts the background work: signing in whoever was signed in when the
/// app last ran, and bringing the docs index up to date with the pages.
void startServices() {
  unawaited(DI.session.restore());
  unawaited(DI.docsIndex.start());
}

/// Ends the session and closes the databases, the user's first — then
/// forgets the services. The coordinator is the widget tree's to dispose.
Future<void> closeDependencies() async {
  await DI.session.close();
  await DI.docsIndex.close();
  await DI.themeMode.close();
  await DI.demoWindow.close();
  await DI.drafts.close();
  await DI<DeviceDatabase>().close();
  await DI.unregister<AppCoordinator>();
  await DI.unregister<DemoDrafts>();
  await DI.unregister<DemoWindowCubit>();
  await DI.unregister<DocsIndex>();
  await DI.unregister<DocsLibrary>();
  await DI.unregister<SessionCubit>();
  await DI.unregister<ThemeModeCubit>();
  await DI.unregister<DeviceSettings>();
  await DI.unregister<DeviceDatabase>();
  await DI.unregister<Device>();
}

/// The app's services by name — ire's `GetItX`.
extension GetItX on GetIt {
  AppCoordinator get coordinator => get<AppCoordinator>();
  Talker get talker => get<Talker>();
  Device get device => get<Device>();
  ThemeModeCubit get themeMode => get<ThemeModeCubit>();
  SessionCubit get session => get<SessionCubit>();
  DocsLibrary get docs => get<DocsLibrary>();
  DocsIndex get docsIndex => get<DocsIndex>();
  DemoWindowCubit get demoWindow => get<DemoWindowCubit>();
  DemoDrafts get drafts => get<DemoDrafts>();
}
