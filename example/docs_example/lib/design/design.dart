/// The design system of the app: everything visual comes from here, and
/// nothing visual is decided anywhere else.
///
/// This file is the CONTRACT between the screens and the design work. The
/// screens build against the names it exports: [AppTheme], [AppTokens],
/// [AppDestination], [AppToastKind], [AppToast], [AppSheet] and [AppDialog]
/// keep the signatures they were agreed with; everything else is added on
/// top. The implementation lives in `src/`, the written rules in DESIGN.md
/// next to `pubspec.yaml`, and every piece is on show in `DesignGallery`.
///
/// The frame of a screen is not a widget of this file: the router's layout
/// routes build it — a `Scaffold` with an [AppMasthead], an [AppNavRail] or
/// an [AppBottomBar], and the section's navigator as the body, in an
/// [AppFocusRegion] (the keyboard goes round the frame by regions). The demo is
/// an app inside the site: its layout route draws it in an [AppWindow],
/// with an [AppTabStrip], an [AppSidebar] or an [AppWindowBottomBar] — one
/// window per device, side by side in an [AppWindowRow], with an
/// [AppWindowSwitcher] where they do not all fit.
///
/// The direction is "Hard Copy": ink on paper, flat sticker colors, a solid
/// offset shadow under everything that can be picked up.
///
/// Rules for both sides:
/// - screens never pick a color, a font size, a radius or a spacing
///   themselves: they use [AppTokens], the theme, [AppColors] and
///   [AppTypography];
/// - toasts go through [AppToast]; sheets, dialogs and palettes are routes,
///   presented with [AppSheet.page], [AppDialog.page] and [AppPalettePage];
///   the frame of a screen is its layout route's, from [AppMasthead],
///   [AppNavRail] and [AppBottomBar];
/// - icons are `lucide_icons_flutter`'s, nowhere `Icons.*`;
/// - a tooltip is an [AppTooltip] and an icon button an [AppIconButton],
///   never Flutter's `Tooltip` or `IconButton(tooltip:)`: those stay painted,
///   and swallow Esc, once their tab goes out of sight, and while they show
///   the page's semantics elements move — the browser's focus is lost;
/// - a text field passes `autofillHints: null`: a field that autofills
///   leaves its value behind in a hidden form;
/// - the keyboard's walk is the design's: the app's root has an
///   [AppFocusTraversal]; a traversal group is an [AppFocusRegion] or an
///   [AppLazyTraversal], never a `FocusTraversalGroup` with Flutter's
///   default policy;
/// - what is on its way — a read, a sync, a button's work — is shown through
///   [AppPending], [AppSettled], [AppPendingBuilder] or [AppBusyButton] with
///   [AppButtonProgress], never a spinner of a screen's own; a surface whose
///   content changes height is an [AppAnimatedBody] (DESIGN.md, "Transient
///   states").
///
/// Two pieces of the design are libraries of their own, which the web
/// build loads on demand and so this file does not export: the gallery
/// (`gallery.dart`, `DesignGallery`) and the docs' Markdown style
/// (`markdown.dart`, `AppMarkdownStyle`). A file that uses them is loaded
/// on demand itself and imports them directly.
library;

export 'src/colors.dart' show AppColors, AppTone, contrastRatio;
export 'src/components/callout.dart' show AppCallout;
export 'src/components/card.dart' show AppCard;
export 'src/components/choice_card.dart' show AppChoiceCard;
export 'src/components/code_block.dart' show AppCodeBlock, AppSyntax;
export 'src/components/docs_layout.dart' show AppDocsColumns, AppDocsLayout;
export 'src/components/empty_state.dart' show AppEmptyState;
export 'src/components/list_row.dart' show AppListRow;
export 'src/components/logo.dart' show AppLogo;
export 'src/components/masthead_action.dart' show AppMastheadAction;
export 'src/components/menu.dart'
    show
        AppMenu,
        AppMenuController,
        AppMenuDivider,
        AppMenuEntry,
        AppMenuHeading,
        AppMenuItem,
        AppMenuPlacement,
        AppMenuSheetList;
export 'src/components/pager.dart' show AppPager;
export 'src/components/palette.dart'
    show
        AppKeyHint,
        AppPalette,
        AppPaletteInput,
        AppPalettePage,
        AppPaletteRoute,
        AppSearchTrigger;
export 'src/components/pending.dart'
    show
        AppAnimatedBody,
        AppBusyButton,
        AppButtonProgress,
        AppPending,
        AppPendingBuilder,
        AppSettled;
export 'src/components/result_row.dart' show AppResultRow, AppResultState;
export 'src/components/search_mark.dart' show AppSearchMark;
export 'src/components/section_header.dart'
    show AppSectionHeader, counted, groupDigits, nounOf;
export 'src/components/selection_area.dart' show AppSelectionArea;
export 'src/components/sidebar.dart'
    show
        AppSidebar,
        AppSidebarBadge,
        AppSidebarItem,
        AppSidebarSection,
        AppWindowBottomBar;
export 'src/components/status.dart'
    show
        AppConnection,
        AppCountSticker,
        AppIconBadge,
        AppLoadingStamp,
        AppStamp,
        AppStatusChip,
        AppStatusKind,
        AppStatusPill;
export 'src/components/sync_diagram.dart' show AppSyncDiagram, AppSyncScene;
export 'src/components/tab_strip.dart' show AppTab, AppTabStrip;
export 'src/components/table_section.dart'
    show AppTableNote, AppTableRow, AppTableSection;
export 'src/components/tooltip.dart'
    show AppIconButton, AppTooltip, AppTooltipState;
export 'src/components/window.dart' show AppWindow;
export 'src/components/window_row.dart'
    show
        AppWindowRow,
        AppWindowRowItem,
        AppWindowSwitcher,
        AppWindowSwitcherItem;
export 'src/dialog.dart' show AppDialog, AppDialogPage;
export 'src/focus_trap.dart' show AppRouteFocusTrap;
export 'src/focus_traversal.dart'
    show AppFocusRegion, AppFocusTraversal, AppFrameRegion;
export 'src/hard_shadow.dart'
    show AppDecorations, AppHardShadowBorder, AppHardShadowInputBorder;
export 'src/lazy_traversal.dart' show AppLazyTraversal;
export 'src/navigation.dart'
    show
        AppBottomBar,
        AppDestination,
        AppDestinationMenu,
        AppMasthead,
        AppNavRail;
export 'src/over_page.dart' show AppOverPage;
export 'src/page_focus.dart' show AppPageFocus;
export 'src/scroll_behavior.dart' show AppScrollBehavior;
export 'src/sheet.dart'
    show AppSheet, AppSheetLayout, AppSheetPage, AppSheetRoute, AppSheetSurface;
export 'src/theme.dart'
    show AppButtonStyles, AppPageTransitionsBuilder, AppTheme;
export 'src/toast.dart'
    show AppToast, AppToastCard, AppToastKind, AppToastLayer;
export 'src/tokens.dart' show AppMotion, AppTokens, AppWindowSize;
export 'src/typography.dart' show AppFonts, AppTypography, appTextTheme;
