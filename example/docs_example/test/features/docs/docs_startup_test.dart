import 'package:docs_example/config/di.dart';
import 'package:docs_example/features/docs/cubit/docs_index.dart';
import 'package:docs_example/features/docs/data/docs_source.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../helpers/docs_bundle.dart';
import '../../helpers/test_app.dart';

/// The first time the app runs on a device, the docs index reads and
/// parses every page. The landing page's first frame does not wait for it:
/// the index starts once that frame is out, and parses the pages one at a
/// time.
void main() {
  late DocsTestBundle bundle;
  setUpAll(() => bundle = DocsTestBundle.load());

  testWidgets("the landing page's first frame comes before the docs index "
      'reads a page', (tester) async {
    final source = _CountingSource(AssetDocsSource(bundle: bundle));
    final app = TestApp(bundle: bundle, docsSource: source);
    int? readByFirstFrame;
    await app.pump(
      tester,
      beforeFirstFrame: () {
        startServices();
        SchedulerBinding.instance.addPostFrameCallback(
          (_) => readByFirstFrame ??= source.reads.length,
        );
      },
    );
    debugPrint('Pages read by the first frame: $readByFirstFrame');
    expect(readByFirstFrame, 0);

    await TestApp.drive(tester, app.docsIndex.started);
    for (
      var i = 0;
      i < 100 && app.docsIndex.value.phase == DocsIndexPhase.indexing;
      i++
    ) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(app.docsIndex.value.phase, DocsIndexPhase.ready);
    expect(source.reads.toSet(), hasLength(bundle.slugs.length));

    await app.close(tester);
  });
}

/// The pages of [_inner], and which were read.
final class _CountingSource implements DocsSource {
  new(this._inner);

  final DocsSource _inner;
  final reads = <String>[];

  @override
  String get origin => _inner.origin;

  @override
  Future<DocsManifest> manifest() => _inner.manifest();

  @override
  Future<String> read(String slug) {
    reads.add(slug);
    return _inner.read(slug);
  }
}
