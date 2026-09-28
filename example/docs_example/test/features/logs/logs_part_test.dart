import 'package:flutter_test/flutter_test.dart';

import '../../helpers/docs_bundle.dart';
import '../../helpers/part_harness.dart';

/// The log's page, its sheets and its dialog are a part of the app the web
/// build downloads the first time `/logs` is opened. One test per binding:
/// opened at its URL on a first visit, the app downloads the log's part —
/// once, and nothing else — and then makes and shows the route.
void main() {
  late DocsTestBundle bundle;
  setUpAll(() => bundle = DocsTestBundle.load());

  for (final MapEntry(key: id, value: sample) in logsPartRoutes.entries) {
    testDeferredBinding(id, sample, () => bundle);
  }
}
