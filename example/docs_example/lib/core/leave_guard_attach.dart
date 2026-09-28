/// `attachLeaveQuestion`: the browser's `beforeunload` on the web
/// (`leave_guard_attach_web.dart`), nothing elsewhere.
library;

export 'package:docs_example/core/leave_guard_attach_native.dart'
    if (dart.library.js_interop) 'leave_guard_attach_web.dart';
