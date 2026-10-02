import 'dart:io';

import 'package:offline_first_sync_conformance/src/cli.dart';

/// `dart run offline_first_sync_conformance --base-url … --token …`: checks
/// a backend against the sync contract; see the package's README.
Future<void> main(List<String> arguments) async {
  exitCode = await runCli(arguments, out: stdout, err: stderr);
}
