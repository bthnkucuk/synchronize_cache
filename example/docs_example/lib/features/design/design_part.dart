/// The design gallery — `/design` and the sheets and the dialog it opens
/// over itself — as one library: the routes the site's router binds those
/// URLs to.
///
/// `config/router/module.dart` imports it `deferred as design_part`: on the
/// web the gallery, which shows every token and component of the design
/// system, is a part of its own, downloaded the first time `/design` is
/// opened. The design system itself (`design/design.dart`) is the main
/// bundle's: the landing page and the docs are drawn with it.
library;

export 'package:docs_example/features/design/views/design_discard_dialog_view.dart'
    show DesignDiscardDialogRoute;
export 'package:docs_example/features/design/views/design_sheet_view.dart'
    show DesignSheetRoute;
export 'package:docs_example/features/design/views/design_sort_sheet_view.dart'
    show DesignSortSheetRoute;
export 'package:docs_example/features/design/views/design_view.dart'
    show DesignRoute;
