import 'package:docs_example/core/loadable.dart';
import 'package:docs_example/features/docs/data/docs_library.dart';
import 'package:docs_example/features/docs/data/docs_source.dart';
import 'package:docs_example/features/docs/model/doc_page.dart';

/// The list of pages, for the sidebar, the index and a page's neighbours.
final class DocsManifestCubit extends LoadCubit<DocsManifest> {
  new(DocsLibrary library) : super(library.manifest, name: 'DocsManifestCubit');
}

/// One page, parsed.
final class DocPageCubit extends LoadCubit<DocPage> {
  new(DocsLibrary library, String slug)
    : super(() => library.page(slug), name: 'DocPageCubit');
}

/// Every page's first paragraph, for the index of the documentation.
final class DocsOverviewCubit extends LoadCubit<Map<String, String>> {
  new(DocsLibrary library)
    : super(() async {
        final manifest = await library.manifest();
        final pages = await Future.wait([
          for (final entry in manifest.pages) library.page(entry.slug),
        ]);
        return {for (final page in pages) page.slug: page.description};
      }, name: 'DocsOverviewCubit');
}
