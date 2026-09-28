import 'package:flutter_test/flutter_test.dart';

import '../../helpers/docs_bundle.dart';
import '../../helpers/part_harness.dart';

/// The demo is a part of the app the web build downloads the first time a
/// URL of `/app` is opened: every route of it is bound with zenrouter's
/// `RouteBinding.deferred`. One test per binding: opened at its URL on a
/// first visit, the app downloads the demo — once, and nothing else — and
/// then makes and shows the route.
void main() {
  late DocsTestBundle bundle;
  setUpAll(() => bundle = DocsTestBundle.load());

  for (final MapEntry(key: id, value: sample) in demoPartRoutes.entries) {
    testDeferredBinding(id, sample, () => bundle);
  }
}
