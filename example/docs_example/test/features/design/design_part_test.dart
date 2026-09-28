import 'package:flutter_test/flutter_test.dart';

import '../../helpers/docs_bundle.dart';
import '../../helpers/part_harness.dart';

/// The design gallery is a part of the app the web build downloads the
/// first time `/design` is opened. One test per binding: opened at its URL
/// on a first visit, the app downloads the gallery's part — once, and
/// nothing else — and then makes and shows the route.
void main() {
  late DocsTestBundle bundle;
  setUpAll(() => bundle = DocsTestBundle.load());

  for (final MapEntry(key: id, value: sample) in designPartRoutes.entries) {
    testDeferredBinding(id, sample, () => bundle);
  }
}
