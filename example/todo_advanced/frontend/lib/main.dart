import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:provider/provider.dart';

import 'app/device.dart';
import 'app/todo_advanced_app.dart';
import 'database/device_database.dart';
import 'session/device_settings.dart';
import 'session/session.dart';
import 'session/session_controller.dart';

/// Backend server URL.
///
/// Change this to your actual backend URL.
/// Default: localhost:8080 for dart_frog dev server.
///
/// For production, configure via --dart-define:
/// flutter run --dart-define=BACKEND_URL=https://api.example.com
const kBackendUrl = String.fromEnvironment(
  'BACKEND_URL',
  defaultValue: 'http://localhost:8080',
);

void main() async {
  WidgetsFlutterBinding.ensureInitialized();

  // On the web Flutter only builds the accessibility tree after the user opts
  // in. Enable it up front so screen readers — and browser automation such as
  // the Playwright scenario checks — can see the UI immediately.
  if (kIsWeb) {
    SemanticsBinding.instance.ensureSemantics();
  }

  // Which device this tab is. `?device=B` in the browser, or
  // `--dart-define=DEVICE=B` natively. Every user gets a database of their
  // own on every device; the device's own database only remembers who.
  final device = Device.fromEnvironment();
  final backendUrl = Uri.parse(kBackendUrl);
  // Signs users in through the device's network switch, like every other
  // request of the device.
  final environment = SessionEnvironment(
    backendUrl: backendUrl,
    device: device,
  );
  final sessions = SessionController(
    device: device,
    settings: DeviceSettings(
      DeviceDatabase.open(name: device.settingsDatabaseName),
    ),
    openSession: (userId) => Session.open(environment, userId: userId),
  );

  // Whoever was signed in when the app last ran is signed in again before
  // the first frame, so the app starts where it was left instead of
  // flashing the sign-in screen. Opening a session does not wait for the
  // index to be complete — on a device with thousands of rows that would
  // hold the first frame back for as long as the backfill takes.
  await sessions.restore();

  runApp(
    MultiProvider(
      providers: [
        Provider<Device>.value(value: device),
        ChangeNotifierProvider<SessionController>.value(value: sessions),
      ],
      child: const TodoAdvancedApp(),
    ),
  );
}
