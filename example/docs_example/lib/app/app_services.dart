import 'dart:async';

import 'package:flutter/widgets.dart';

import 'package:docs_example/features/session/data/auth_client.dart';
import 'package:docs_example/database/device_database.dart';
import 'package:docs_example/features/docs/cubit/docs_index.dart';
import 'package:docs_example/features/docs/data/docs_library.dart';
import 'package:docs_example/features/docs/data/docs_source.dart';
import 'package:docs_example/features/session/data/device_settings.dart';
import 'package:docs_example/features/session/data/session.dart';
import 'package:docs_example/features/session/cubit/session_cubit.dart';
import 'package:docs_example/core/device.dart';
import 'package:docs_example/config/theme/theme_mode_cubit.dart';

/// Everything the app keeps for as long as it runs: the device's database,
/// the theme, who is signed in, and the documentation with its index.
///
/// Built once in `main` (tests build their own), handed to the router —
/// whose guards need the session — and to the widgets through [AppScope].
final class AppServices {
  AppServices({
    required this.device,
    required this.deviceDb,
    required this.themeMode,
    required this.session,
    required this.docs,
    required this.docsIndex,
  });

  /// Opens the device's database and reads what the first frame needs — the
  /// theme — and nothing else. The session and the docs index start after
  /// the first frame ([start]): the landing page does not wait for either.
  static Future<AppServices> open({
    required Device device,
    required Uri backendUrl,
    required DocsSource docsSource,
  }) async {
    final deviceDb = DeviceDatabase.open(name: device.settingsDatabaseName);
    final settings = DeviceSettings(deviceDb);
    final environment = SessionEnvironment(
      backendUrl: backendUrl,
      device: device,
      auth: AuthClient(backendUrl: backendUrl),
    );
    final docs = DocsLibrary(docsSource);
    return AppServices(
      device: device,
      deviceDb: deviceDb,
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

  /// Which device this tab is.
  final Device device;

  /// The database that belongs to no user: settings and the docs index.
  final DeviceDatabase deviceDb;

  final ThemeModeCubit themeMode;
  final SessionCubit session;

  /// The pages, read and parsed once.
  final DocsLibrary docs;

  /// The pages' search index.
  final DocsIndex docsIndex;

  /// Starts the background work: signing in whoever was signed in when the
  /// app last ran, and bringing the docs index up to date with the pages.
  void start() {
    unawaited(session.restore());
    unawaited(docsIndex.start());
  }

  /// Ends the session and closes the databases, the user's first.
  Future<void> close() async {
    await session.close();
    await docsIndex.close();
    await themeMode.close();
    await deviceDb.close();
  }
}

/// Hands the [AppServices] to the widgets below.
///
/// The services never change while the app runs, so looking them up
/// registers no dependency: nothing rebuilds because of this widget.
class AppScope extends InheritedWidget {
  const AppScope({super.key, required this.services, required super.child});

  final AppServices services;

  static AppServices of(BuildContext context) {
    final scope = context.getInheritedWidgetOfExactType<AppScope>();
    assert(scope != null, 'No AppScope above this widget.');
    return scope!.services;
  }

  @override
  bool updateShouldNotify(AppScope oldWidget) =>
      !identical(services, oldWidget.services);
}
