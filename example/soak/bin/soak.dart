import 'dart:io';

import 'package:soak/src/orchestrator/cli.dart';

/// `fvm dart run soak [scenario] [options]`: devices of the demo's schema
/// syncing against the demo backend for as long as they are told; see the
/// package's README.
Future<void> main(List<String> arguments) async {
  exitCode = await runCli(arguments);
  // The control server and the device processes are closed; anything still
  // holding the event loop (a socket the backend left half open) must not
  // keep the CLI alive.
  exit(exitCode);
}
