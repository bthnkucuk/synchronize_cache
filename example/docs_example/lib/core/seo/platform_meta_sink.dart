/// The `MetaSink` of this platform, `platformMetaSink()`: the document's
/// head in a browser (`WebMetaSink`), nowhere elsewhere (`NoopMetaSink`).
library;

export 'package:docs_example/core/seo/platform_meta_sink_native.dart'
    if (dart.library.js_interop) 'platform_meta_sink_web.dart';
