/// Saving a copy of the log where the platform keeps what a person takes
/// away: a download in a browser (a `Blob`, no share plugin), a file in the
/// app's documents elsewhere. `saveLogFile` returns where it went, in a few
/// words.
library;

export 'package:docs_example/features/logs/data/log_file_native.dart'
    if (dart.library.js_interop) 'log_file_web.dart';
