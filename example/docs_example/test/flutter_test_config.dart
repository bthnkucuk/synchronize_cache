import 'dart:async';

import 'package:docs_example/config/di.dart';
import 'package:docs_example/config/router/module.dart';
import 'package:docs_example/core/logging/log_store_observer.dart';
import 'package:docs_example/core/logging/logging.dart';
import 'package:docs_example/core/logging/setup_talker.dart';
import 'package:docs_example/design/design.dart';
import 'package:docs_example/features/docs/views/docs_page_view.dart';
import 'package:drift/drift.dart';

/// Runs before every test file of this package.
///
/// The tests open fresh in-memory databases, which drift would otherwise
/// report as "created the database class multiple times" in every file —
/// noise that hides a real warning when one appears. The app's log is
/// registered in `DI` the way `bootstrap` registers it — its lines kept by
/// the log's store of whichever app a test opens — and prints nothing. A
/// test that fails before it closes its app leaves its services behind;
/// the next one may register its own over them.
///
/// Every part of the app that the web build downloads on demand is loaded
/// here, before the first test, as a native build loads them before its
/// first frame: a download started in one test's fake-async zone could
/// never finish in the next one's. A test of a first visit forgets a part
/// (`DeferredPart.debugForget`, `AppCodeBlock.debugForgetHighlighter`) and
/// loads it again in its own zone.
Future<void> testExecutable(FutureOr<void> Function() testMain) async {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  await Future.wait([
    for (final part in [...AppRouteModule.parts, DocsPageView.renderer])
      part.load(),
    AppCodeBlock.loadHighlighter(),
  ]);
  final logStore = LogStoreObserver();
  DI
    ..allowReassignment = true
    ..registerSingleton<Talker>(setupTalker(console: false, observer: logStore))
    ..registerSingleton<LogStoreObserver>(logStore);
  await testMain();
}
