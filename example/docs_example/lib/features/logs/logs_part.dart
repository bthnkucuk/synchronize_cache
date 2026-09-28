/// The log's screens — `/logs` and the sheets and the dialog over it — as
/// one library: the routes the site's router binds those URLs to.
///
/// `config/router/module.dart` imports it `deferred as logs_part`: on the
/// web the log's page, its cubits and its filters are a part of their own,
/// downloaded the first time `/logs` is opened. What keeps the log — the
/// store talker writes to from the first line of the app on
/// (`log_store.dart`) — is the device's, and stays in the main bundle.
library;

export 'package:docs_example/features/logs/views/clear_logs_dialog_view.dart'
    show ClearLogsDialogRoute;
export 'package:docs_example/features/logs/views/log_entry_sheet_view.dart'
    show LogEntrySheetRoute;
export 'package:docs_example/features/logs/views/logs_download_sheet_view.dart'
    show LogsDownloadSheetRoute;
export 'package:docs_example/features/logs/views/logs_filters_sheet_view.dart'
    show LogsFiltersSheetRoute;
export 'package:docs_example/features/logs/views/logs_view.dart' show LogsRoute;
