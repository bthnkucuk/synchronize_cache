import 'package:bloc_signals_hydrate/bloc_signals_hydrate.dart';
import 'package:bloc_signals_hydrate/shared_preferences.dart';
import 'package:docs_example/app.dart';
import 'package:docs_example/config/di.dart';
import 'package:docs_example/config/env/env.dart';
import 'package:docs_example/config/router/sticky_query.dart';
import 'package:docs_example/core/demo_connectivity.dart';
import 'package:docs_example/core/device.dart';
import 'package:docs_example/core/logging/log_store_observer.dart';
import 'package:docs_example/core/logging/logging.dart';
import 'package:docs_example/core/logging/setup_talker.dart';
import 'package:docs_example/design/design.dart';
import 'package:docs_example/features/docs/data/docs_source.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_web_plugins/url_strategy.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:zentoast/zentoast.dart';

/// Everything that runs before `runApp` — ire's `bootstrap()`: the URL
/// strategy, the binding, the network the demo's sessions hear, the log,
/// the error hooks, which device this tab is, the storage of what is
/// remembered at once (the theme), and the services in `DI`. Then the app,
/// then the background work.
///
/// URLs are paths (`/docs/sync-engine#users`), with the anchor of a docs
/// heading kept through a refresh. A path URL asks the server to answer
/// `index.html` for every route of the app — `tool/serve_web.dart` does.
Future<void> bootstrap() async {
  // Before anything reads the URL: `usePathUrlStrategy()` would drop the
  // `#anchor` of a docs link on a refresh; this is the same strategy with
  // the hash kept. Nothing happens off the web.
  setUrlStrategy(PathUrlStrategy(BrowserPlatformLocation(), true));
  WidgetsFlutterBinding.ensureInitialized();

  // The network as the demo's sessions hear it: the platform's — the web
  // plugin registered itself before `main` — and what case L5 pretends.
  // Before any session: a session's network handler follows the platform
  // it finds when it starts.
  DemoConnectivity.install();

  // On the web Flutter builds the accessibility tree only after the user
  // opts in through its own hidden control, and screen readers do. Building
  // it up front for everyone costs DOM work on every scrolled frame, so it
  // is only done for a build that asks — browser automation does, with
  // `--dart-define=WEB_SEMANTICS=true`.
  if (kIsWeb && const bool.fromEnvironment('WEB_SEMANTICS')) {
    SemanticsBinding.instance.ensureSemantics();
  }

  AppFonts.registerLicenses();

  // The log before anything that writes to it: the coordinator's route
  // observer reads it when the first navigator mounts. Its lines wait for
  // the device's database, where the log's store keeps them.
  final logStore = LogStoreObserver();
  final talker = setupTalker(observer: logStore);
  DI
    ..registerSingleton<Talker>(talker)
    ..registerSingleton<LogStoreObserver>(logStore);
  FlutterError.onError = (details) {
    talker.handle(details.exception, details.stack, 'Flutter error');
    FlutterError.presentError(details);
  };
  PlatformDispatcher.instance.onError = (error, stackTrace) {
    talker.handle(error, stackTrace, 'Uncaught error');
    return true;
  };

  // Which device this tab is: `?device=B` in the page's URL, or in the
  // route it was opened at. When it came with the route, every URL of the
  // app keeps it.
  final initialRoute =
      Uri.tryParse(PlatformDispatcher.instance.defaultRouteName) ?? Uri();
  final device = Device.from(
    pageUrl: kIsWeb ? Uri.base : null,
    initialRoute: initialRoute,
  );
  if (initialRoute.queryParameters.containsKey('device')) {
    StickyQuery.configure({'device': device.id});
  }

  // What a hydrated cubit reads while it is made — the theme — so the first
  // frame is already right: SharedPreferences, the browser's localStorage
  // on the web, read whole here. Each device the tab pretends to be keeps
  // its own, as it keeps its own database.
  HydratedStorage.storage = SharedPreferencesHydratedStorage(
    await SharedPreferences.getInstance(),
    prefix: 'docs_example.${device.id}.',
  );

  final DocsSource docsSource = Env.docsBaseUrl.isEmpty
      ? AssetDocsSource()
      : HttpDocsSource(Uri.parse(Env.docsBaseUrl));
  await setupDependencies(device: device, docsSource: docsSource);
  // On the web the demo, the log, the design gallery and the docs'
  // renderer are parts of the app downloaded the first time they are
  // needed. Everywhere else they are in the binary — Dart loads a deferred
  // library at once on the VM — and they are loaded here, before the first
  // frame: a native build behaves as if nothing were deferred.
  if (!kIsWeb) await loadEveryPart();
  log(
    LogTopic.session,
    'Started as ${device.label}; pages from ${docsSource.origin}',
  );

  runApp(ToastProvider.create(child: const App()));
  startServices();
}
