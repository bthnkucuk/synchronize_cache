import 'dart:async';

import 'package:drift/drift.dart';

/// Runs before every test file in this package.
///
/// The tests open a fresh in-memory [AppDatabase] each, which drift would
/// otherwise report as "created the database class multiple times" on every
/// file — noise that hides a real warning when one appears.
Future<void> testExecutable(FutureOr<void> Function() testMain) async {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  await testMain();
}
