/// Deleting a database for good, where the platform keeps it: a file next to
/// the app's documents natively, IndexedDB or OPFS in a browser.
library;

export 'package:docs_example/database/database_files_native.dart'
    if (dart.library.js_interop) 'database_files_web.dart';
