import 'dart:async';

import 'package:docs_example/config/di.dart';
import 'package:docs_example/core/logging/setup_talker.dart';
import 'package:drift/drift.dart';
import 'package:talker_flutter/talker_flutter.dart';

/// Runs before every test file of this package.
///
/// The tests open fresh in-memory databases, which drift would otherwise
/// report as "created the database class multiple times" in every file —
/// noise that hides a real warning when one appears. The app's log is
/// registered in `DI` the way `bootstrap` registers it: it keeps its history
/// but prints nothing. A test that fails before it closes its app leaves its
/// services behind; the next one may register its own over them.
Future<void> testExecutable(FutureOr<void> Function() testMain) async {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  DI
    ..allowReassignment = true
    ..registerSingleton<Talker>(setupTalker(console: false));
  await testMain();
}
