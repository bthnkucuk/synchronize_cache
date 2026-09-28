import 'package:docs_example/core/seo/meta_sink.dart';

/// Off the web there is no document to write a page's tags into.
MetaSink platformMetaSink() => const NoopMetaSink();
