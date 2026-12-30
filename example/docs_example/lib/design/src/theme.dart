import 'package:cupertino_ui/cupertino_ui.dart'
    show CupertinoPageTransitionsBuilder;
import 'package:docs_example/design/src/colors.dart';
import 'package:docs_example/design/src/hard_shadow.dart';
import 'package:docs_example/design/src/tokens.dart';
import 'package:docs_example/design/src/typography.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

/// The two themes of the app. Both are built from the same tokens, so a
/// screen that looks right in one looks right in the other.
///
/// The direction is "Hard Copy": ink on paper, flat sticker colors, a solid
/// offset shadow under everything that can be picked up. See DESIGN.md.
abstract final class AppTheme {
  static ThemeData light() => fromColors(AppColors.light);

  static ThemeData dark() => fromColors(AppColors.dark);

  /// What a sticker's content is printed in, in both themes — the paper's
  /// own print: sticker ink for the text, and each tone's text ink as it
  /// is on paper. A sticker is printed once and looks the same on any page
  /// (DESIGN.md, "Colors" rule 2); the page's dark-theme inks — near-white
  /// ink, the pastel tone texts — are for the dark paper, not for a
  /// yellow fill. [AppCard] with a tone puts its content in it.
  static final ThemeData onSticker = light();

  /// The theme for a palette. [light] and [dark] are this with
  /// [AppColors.light] and [AppColors.dark].
  static ThemeData fromColors(AppColors colors) => _build(colors);
}

/// Button styles the Material button themes do not cover.
abstract final class AppButtonStyles {
  /// The destructive confirmation — "Delete anyway", "Discard": a tomato
  /// sticker. Use it on a [FilledButton], only for the one button that
  /// destroys something, and only inside the dialog or sheet that asks.
  static ButtonStyle danger(BuildContext context) {
    final colors = AppColors.of(context);
    return _raised(
      colors,
      Theme.of(context).textTheme,
      fill: colors.negative,
      ink: colors.stickerInk,
    );
  }

  /// A smaller button for dense places — a card's action row, a code
  /// block's header. Still [AppTokens.minTarget] tall to hit.
  static ButtonStyle compact(BuildContext context) => ButtonStyle(
    padding: WidgetStateProperty.resolveWith(
      (states) => states.contains(WidgetState.pressed)
          ? _pressedPadding(_compactPadding, AppTokens.shadowMd)
          : _compactPadding,
    ),
    textStyle: WidgetStatePropertyAll(Theme.of(context).textTheme.labelMedium),
    iconSize: const WidgetStatePropertyAll(AppTokens.iconSm),
  );
}

const EdgeInsets _buttonPadding = EdgeInsets.symmetric(
  horizontal: 20,
  vertical: 10,
);
const EdgeInsets _compactPadding = EdgeInsets.symmetric(
  horizontal: 12,
  vertical: 6,
);

/// The padding of a pressed button: the label moves with the face.
EdgeInsets _pressedPadding(EdgeInsets padding, double depth) =>
    EdgeInsets.fromLTRB(
      padding.left + depth,
      padding.top + depth,
      padding.right - depth,
      padding.bottom - depth,
    );

bool _disabled(Set<WidgetState> s) => s.contains(WidgetState.disabled);

/// A raised button: a fill, an outline, a hard shadow, and a press that
/// moves the face onto the shadow.
ButtonStyle _raised(
  AppColors c,
  TextTheme text, {
  required Color fill,
  required Color ink,
  Color? outline,
  double depth = AppTokens.shadowMd,
}) {
  final line = outline ?? ink;
  return ButtonStyle(
    textStyle: WidgetStatePropertyAll(text.labelLarge),
    backgroundColor: WidgetStateProperty.resolveWith(
      (s) => _disabled(s) ? c.wash : fill,
    ),
    foregroundColor: WidgetStateProperty.resolveWith(
      (s) => _disabled(s) ? c.inkDisabled : ink,
    ),
    iconColor: WidgetStateProperty.resolveWith(
      (s) => _disabled(s) ? c.inkDisabled : ink,
    ),
    overlayColor: WidgetStateProperty.resolveWith((s) {
      if (s.contains(WidgetState.pressed)) return ink.withValues(alpha: 0.10);
      if (s.contains(WidgetState.hovered)) return ink.withValues(alpha: 0.06);
      return null;
    }),
    shadowColor: const WidgetStatePropertyAll(Colors.transparent),
    surfaceTintColor: const WidgetStatePropertyAll(Colors.transparent),
    elevation: const WidgetStatePropertyAll(0),
    padding: WidgetStateProperty.resolveWith(
      (s) => s.contains(WidgetState.pressed)
          ? _pressedPadding(_buttonPadding, depth)
          : _buttonPadding,
    ),
    minimumSize: const WidgetStatePropertyAll(Size(64, AppTokens.minTarget)),
    iconSize: const WidgetStatePropertyAll(18),
    side: WidgetStateProperty.resolveWith((s) {
      if (_disabled(s)) {
        return BorderSide(color: c.inkDisabled, width: AppTokens.borderWidth);
      }
      if (s.contains(WidgetState.focused)) {
        return BorderSide(color: c.focus, width: AppTokens.focusWidth);
      }
      return BorderSide(color: line, width: AppTokens.borderWidth);
    }),
    shape: WidgetStateProperty.resolveWith((s) {
      final pressed = s.contains(WidgetState.pressed);
      return AppHardShadowBorder(
        borderRadius: const .all(Radius.circular(AppTokens.radiusMd)),
        shadowOffset: _disabled(s) ? Offset.zero : Offset(depth, depth),
        shadowColor: c.shadow,
        pressOffset: pressed ? Offset(depth, depth) : Offset.zero,
      );
    }),
    animationDuration: Duration.zero,
    splashFactory: NoSplash.splashFactory,
    tapTargetSize: .padded,
    visualDensity: .standard,
    alignment: .center,
  );
}

/// A flat button: ink on the page, a wash on hover, the focus ring.
ButtonStyle _flat(AppColors c, TextTheme text) => ButtonStyle(
  textStyle: WidgetStatePropertyAll(text.labelLarge),
  foregroundColor: WidgetStateProperty.resolveWith(
    (s) => _disabled(s) ? c.inkDisabled : c.ink,
  ),
  iconColor: WidgetStateProperty.resolveWith(
    (s) => _disabled(s) ? c.inkDisabled : c.ink,
  ),
  backgroundColor: const WidgetStatePropertyAll(Colors.transparent),
  overlayColor: WidgetStateProperty.resolveWith((s) {
    if (s.contains(WidgetState.pressed)) return c.ink.withValues(alpha: 0.10);
    if (s.contains(WidgetState.hovered)) return c.ink.withValues(alpha: 0.06);
    return null;
  }),
  shadowColor: const WidgetStatePropertyAll(Colors.transparent),
  surfaceTintColor: const WidgetStatePropertyAll(Colors.transparent),
  elevation: const WidgetStatePropertyAll(0),
  padding: const WidgetStatePropertyAll(
    EdgeInsets.symmetric(horizontal: 12, vertical: 8),
  ),
  minimumSize: const WidgetStatePropertyAll(
    Size(AppTokens.minTarget, AppTokens.minTarget),
  ),
  iconSize: const WidgetStatePropertyAll(18),
  side: WidgetStateProperty.resolveWith(
    (s) => s.contains(WidgetState.focused)
        ? BorderSide(color: c.focus, width: AppTokens.focusWidth)
        : BorderSide.none,
  ),
  shape: const WidgetStatePropertyAll(
    RoundedRectangleBorder(
      borderRadius: .all(Radius.circular(AppTokens.radiusSm)),
    ),
  ),
  animationDuration: Duration.zero,
  splashFactory: NoSplash.splashFactory,
  tapTargetSize: .padded,
  visualDensity: .standard,
);

ColorScheme _scheme(AppColors c) => ColorScheme(
  brightness: c.brightness,
  primary: c.ink,
  onPrimary: c.paper,
  primaryContainer: c.accent,
  onPrimaryContainer: c.stickerInk,
  secondary: c.link,
  onSecondary: c.isDark ? const Color(0xFF0B1640) : const Color(0xFFFFFFFF),
  secondaryContainer: c.accent,
  onSecondaryContainer: c.stickerInk,
  tertiary: c.conflictText,
  onTertiary: c.isDark ? c.stickerInk : const Color(0xFFFFFFFF),
  tertiaryContainer: c.conflict,
  onTertiaryContainer: c.stickerInk,
  error: c.negativeText,
  onError: c.isDark ? c.stickerInk : const Color(0xFFFFFFFF),
  errorContainer: c.negative,
  onErrorContainer: c.stickerInk,
  surface: c.paper,
  onSurface: c.ink,
  onSurfaceVariant: c.inkMuted,
  surfaceDim: c.wash,
  surfaceBright: c.sheet,
  surfaceContainerLowest: c.sheet,
  surfaceContainerLow: c.sheet,
  surfaceContainer: c.sheet,
  surfaceContainerHigh: c.sheet,
  surfaceContainerHighest: c.wash,
  outline: c.ink,
  outlineVariant: c.rule,
  shadow: c.shadow,
  scrim: const Color(0xFF000000),
  inverseSurface: c.ink,
  onInverseSurface: c.paper,
  inversePrimary: c.accent,
  surfaceTint: const Color(0x00000000),
);

TextTheme _textTheme(AppColors c) {
  final t = appTextTheme();
  TextStyle? ink(TextStyle? s) => s?.copyWith(color: c.ink);
  return TextTheme(
    displayLarge: ink(t.displayLarge),
    displayMedium: ink(t.displayMedium),
    displaySmall: ink(t.displaySmall),
    headlineLarge: ink(t.headlineLarge),
    headlineMedium: ink(t.headlineMedium),
    headlineSmall: ink(t.headlineSmall),
    titleLarge: ink(t.titleLarge),
    titleMedium: ink(t.titleMedium),
    titleSmall: ink(t.titleSmall),
    bodyLarge: ink(t.bodyLarge),
    bodyMedium: ink(t.bodyMedium),
    bodySmall: t.bodySmall?.copyWith(color: c.inkMuted),
    labelLarge: ink(t.labelLarge),
    labelMedium: ink(t.labelMedium),
    labelSmall: ink(t.labelSmall),
  );
}

/// Whether scrollbar thumbs stay visible: on desktops, where there is a
/// pointer and no other sign that something scrolls. Phones show them
/// while scrolling.
bool get _desktopPlatform => switch (defaultTargetPlatform) {
  TargetPlatform.macOS ||
  TargetPlatform.windows ||
  TargetPlatform.linux => true,
  TargetPlatform.android ||
  TargetPlatform.iOS ||
  TargetPlatform.fuchsia => false,
};

ThemeData _build(AppColors c) {
  final scheme = _scheme(c);
  final text = _textTheme(c);
  const typo = AppTypography.standard;
  final inkSide = BorderSide(color: c.ink, width: AppTokens.borderWidth);
  final stickerSide = BorderSide(
    color: c.stickerInk,
    width: AppTokens.borderWidth,
  );
  final indicator = AppHardShadowBorder(
    side: stickerSide,
    borderRadius: const .all(Radius.circular(AppTokens.radiusSm)),
    shadowOffset: const Offset(AppTokens.shadowSm, AppTokens.shadowSm),
    shadowColor: c.shadow,
  );
  final raisedMd = AppHardShadowBorder.raised(ink: c.ink, shadow: c.shadow);
  final raisedLg = AppHardShadowBorder.raised(
    ink: c.ink,
    shadow: c.shadow,
    depth: AppTokens.shadowLg,
  );
  final raisedMenu = AppHardShadowBorder.raised(
    ink: c.ink,
    shadow: c.shadow,
    radius: AppTokens.radiusSm,
  );
  final outlined = _raised(c, text, fill: c.sheet, ink: c.ink);

  return ThemeData(
    useMaterial3: true,
    brightness: c.brightness,
    colorScheme: scheme,
    fontFamily: AppFonts.text,
    textTheme: text,
    extensions: <ThemeExtension<dynamic>>[c, typo],
    scaffoldBackgroundColor: c.paper,
    canvasColor: c.paper,
    cardColor: c.sheet,
    dividerColor: c.rule,
    disabledColor: c.inkDisabled,
    hintColor: c.inkMuted,
    focusColor: c.focus.withValues(alpha: 0.16),
    hoverColor: c.ink.withValues(alpha: 0.05),
    highlightColor: c.ink.withValues(alpha: 0.08),
    splashColor: Colors.transparent,
    splashFactory: NoSplash.splashFactory,
    shadowColor: c.shadow,
    visualDensity: .standard,
    materialTapTargetSize: .padded,
    iconTheme: IconThemeData(color: c.ink, size: AppTokens.iconMd),
    primaryIconTheme: IconThemeData(color: c.paper, size: AppTokens.iconMd),
    pageTransitionsTheme: const PageTransitionsTheme(
      builders: {
        TargetPlatform.android: AppPageTransitionsBuilder(),
        TargetPlatform.fuchsia: AppPageTransitionsBuilder(),
        TargetPlatform.linux: AppPageTransitionsBuilder(),
        TargetPlatform.macOS: AppPageTransitionsBuilder(),
        TargetPlatform.windows: AppPageTransitionsBuilder(),
        // The swipe back is part of Cupertino's transition.
        TargetPlatform.iOS: CupertinoPageTransitionsBuilder(),
      },
    ),
    scrollbarTheme: ScrollbarThemeData(
      thumbVisibility: WidgetStatePropertyAll(_desktopPlatform),
      thickness: WidgetStateProperty.resolveWith(
        (s) =>
            s.contains(WidgetState.hovered) || s.contains(WidgetState.dragged)
            ? 9
            : 6,
      ),
      thumbColor: WidgetStateProperty.resolveWith((s) {
        if (s.contains(WidgetState.dragged)) return c.ink;
        if (s.contains(WidgetState.hovered)) {
          return c.ink.withValues(alpha: 0.72);
        }
        return c.ink.withValues(alpha: 0.42);
      }),
      trackVisibility: const WidgetStatePropertyAll(false),
      radius: const Radius.circular(AppTokens.radiusSm / 2),
      crossAxisMargin: 2,
      mainAxisMargin: 2,
      minThumbLength: 48,
      interactive: true,
    ),
    textSelectionTheme: TextSelectionThemeData(
      cursorColor: c.ink,
      selectionColor: c.selection,
      selectionHandleColor: c.ink,
    ),
    appBarTheme: AppBarThemeData(
      backgroundColor: c.paper,
      foregroundColor: c.ink,
      elevation: 0,
      scrolledUnderElevation: 0,
      shadowColor: Colors.transparent,
      surfaceTintColor: Colors.transparent,
      centerTitle: false,
      titleSpacing: AppTokens.spaceMd,
      toolbarHeight: AppTokens.appBarHeight,
      titleTextStyle: text.titleLarge,
      toolbarTextStyle: text.bodyMedium,
      iconTheme: IconThemeData(color: c.ink, size: 22),
      actionsIconTheme: IconThemeData(color: c.ink, size: 22),
      shape: Border(bottom: inkSide),
      systemOverlayStyle: c.isDark
          ? SystemUiOverlayStyle.light
          : SystemUiOverlayStyle.dark,
    ),
    navigationBarTheme: NavigationBarThemeData(
      backgroundColor: c.paper,
      surfaceTintColor: Colors.transparent,
      shadowColor: Colors.transparent,
      elevation: 0,
      height: 72,
      indicatorColor: c.accent,
      indicatorShape: indicator,
      labelBehavior: NavigationDestinationLabelBehavior.alwaysShow,
      iconTheme: WidgetStateProperty.resolveWith(
        (s) => IconThemeData(
          color: s.contains(WidgetState.selected) ? c.stickerInk : c.ink,
          size: 22,
        ),
      ),
      labelTextStyle: WidgetStateProperty.resolveWith(
        (s) => text.labelMedium!.copyWith(
          color: s.contains(WidgetState.selected) ? c.ink : c.inkMuted,
          fontWeight: s.contains(WidgetState.selected)
              ? FontWeight.w700
              : FontWeight.w600,
        ),
      ),
      overlayColor: WidgetStatePropertyAll(c.ink.withValues(alpha: 0.05)),
    ),
    navigationRailTheme: NavigationRailThemeData(
      backgroundColor: c.paper,
      elevation: 0,
      minWidth: 88,
      indicatorColor: c.accent,
      indicatorShape: indicator,
      useIndicator: true,
      labelType: NavigationRailLabelType.all,
      groupAlignment: -1,
      selectedIconTheme: IconThemeData(color: c.stickerInk, size: 22),
      unselectedIconTheme: IconThemeData(color: c.ink, size: 22),
      selectedLabelTextStyle: text.labelMedium!.copyWith(
        color: c.ink,
        fontWeight: .w700,
      ),
      unselectedLabelTextStyle: text.labelMedium!.copyWith(color: c.inkMuted),
    ),
    drawerTheme: DrawerThemeData(
      backgroundColor: c.paper,
      surfaceTintColor: Colors.transparent,
      shadowColor: Colors.transparent,
      elevation: 0,
      scrimColor: c.scrim,
      width: AppTokens.sidebarWidth + AppTokens.spaceXl,
      shape: Border(right: inkSide),
      endShape: Border(left: inkSide),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: _raised(c, text, fill: c.accent, ink: c.stickerInk),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(style: outlined),
    elevatedButtonTheme: ElevatedButtonThemeData(style: outlined),
    textButtonTheme: TextButtonThemeData(style: _flat(c, text)),
    iconButtonTheme: IconButtonThemeData(
      style: ButtonStyle(
        minimumSize: const WidgetStatePropertyAll(
          Size(AppTokens.minTarget, AppTokens.minTarget),
        ),
        padding: const WidgetStatePropertyAll(EdgeInsets.all(10)),
        iconSize: const WidgetStatePropertyAll(AppTokens.iconMd),
        overlayColor: WidgetStateProperty.resolveWith((s) {
          if (s.contains(WidgetState.pressed)) {
            return c.ink.withValues(alpha: 0.10);
          }
          if (s.contains(WidgetState.hovered)) {
            return c.ink.withValues(alpha: 0.06);
          }
          return null;
        }),
        side: WidgetStateProperty.resolveWith(
          (s) => s.contains(WidgetState.focused)
              ? BorderSide(color: c.focus, width: AppTokens.focusWidth)
              : null,
        ),
        shape: const WidgetStatePropertyAll(
          RoundedRectangleBorder(
            borderRadius: .all(Radius.circular(AppTokens.radiusSm)),
          ),
        ),
        animationDuration: Duration.zero,
        splashFactory: NoSplash.splashFactory,
        tapTargetSize: .padded,
        visualDensity: .standard,
      ),
    ),
    floatingActionButtonTheme: FloatingActionButtonThemeData(
      backgroundColor: c.accent,
      foregroundColor: c.stickerInk,
      elevation: 0,
      focusElevation: 0,
      hoverElevation: 0,
      highlightElevation: 0,
      disabledElevation: 0,
      splashColor: Colors.transparent,
      shape: AppHardShadowBorder(
        side: stickerSide,
        borderRadius: const .all(Radius.circular(AppTokens.radiusMd)),
        shadowOffset: const Offset(AppTokens.shadowMd, AppTokens.shadowMd),
        shadowColor: c.shadow,
      ),
      extendedTextStyle: text.labelLarge,
      iconSize: 22,
    ),
    segmentedButtonTheme: SegmentedButtonThemeData(
      style: ButtonStyle(
        textStyle: WidgetStatePropertyAll(text.labelMedium),
        backgroundColor: WidgetStateProperty.resolveWith(
          (s) => s.contains(WidgetState.selected) ? c.accent : c.sheet,
        ),
        foregroundColor: WidgetStateProperty.resolveWith((s) {
          if (_disabled(s)) return c.inkDisabled;
          return s.contains(WidgetState.selected) ? c.stickerInk : c.ink;
        }),
        overlayColor: WidgetStatePropertyAll(c.ink.withValues(alpha: 0.06)),
        side: WidgetStatePropertyAll(inkSide),
        shape: const WidgetStatePropertyAll(
          RoundedRectangleBorder(
            borderRadius: .all(Radius.circular(AppTokens.radiusSm)),
          ),
        ),
        minimumSize: const WidgetStatePropertyAll(
          Size(AppTokens.minTarget, AppTokens.minTarget),
        ),
        animationDuration: Duration.zero,
        splashFactory: NoSplash.splashFactory,
        visualDensity: .standard,
      ),
    ),
    chipTheme: ChipThemeData(
      backgroundColor: c.sheet,
      selectedColor: c.accent,
      disabledColor: c.wash,
      secondarySelectedColor: c.accent,
      checkmarkColor: c.stickerInk,
      deleteIconColor: c.ink,
      showCheckmark: false,
      elevation: 0,
      pressElevation: 0,
      shadowColor: Colors.transparent,
      selectedShadowColor: Colors.transparent,
      surfaceTintColor: Colors.transparent,
      labelStyle: typo.chip.copyWith(
        color: WidgetStateColor.resolveWith(
          (s) => s.contains(WidgetState.selected) ? c.stickerInk : c.ink,
        ),
      ),
      secondaryLabelStyle: typo.chip.copyWith(color: c.stickerInk),
      padding: const .symmetric(horizontal: 6, vertical: 4),
      labelPadding: const .symmetric(horizontal: 4),
      iconTheme: IconThemeData(color: c.ink, size: AppTokens.iconSm),
      side: WidgetStateBorderSide.resolveWith((s) {
        if (s.contains(WidgetState.focused)) {
          return BorderSide(color: c.focus, width: AppTokens.focusWidth);
        }
        if (_disabled(s)) {
          return BorderSide(color: c.inkDisabled, width: AppTokens.borderWidth);
        }
        return s.contains(WidgetState.selected) ? stickerSide : inkSide;
      }),
      shape: WidgetStateOutlinedBorder.resolveWith(
        (s) => AppHardShadowBorder(
          borderRadius: const .all(Radius.circular(AppTokens.radiusSm)),
          shadowOffset: s.contains(WidgetState.selected)
              ? const Offset(AppTokens.shadowSm, AppTokens.shadowSm)
              : Offset.zero,
          shadowColor: c.shadow,
        ),
      ),
    ),
    inputDecorationTheme: InputDecorationThemeData(
      filled: true,
      fillColor: c.sheet,
      hoverColor: Colors.transparent,
      focusColor: Colors.transparent,
      contentPadding: const .symmetric(horizontal: 14, vertical: 14),
      isDense: false,
      border: AppHardShadowInputBorder(borderSide: inkSide),
      enabledBorder: AppHardShadowInputBorder(borderSide: inkSide),
      focusedBorder: AppHardShadowInputBorder(
        borderSide: BorderSide(color: c.focus, width: AppTokens.borderWidth),
        shadowOffset: const Offset(3, 3),
        shadowColor: c.focus,
      ),
      errorBorder: AppHardShadowInputBorder(
        borderSide: BorderSide(
          color: c.negativeText,
          width: AppTokens.borderWidth,
        ),
      ),
      focusedErrorBorder: AppHardShadowInputBorder(
        borderSide: BorderSide(
          color: c.negativeText,
          width: AppTokens.borderWidth,
        ),
        shadowOffset: const Offset(3, 3),
        shadowColor: c.negativeText,
      ),
      disabledBorder: AppHardShadowInputBorder(
        borderSide: BorderSide(
          color: c.inkDisabled,
          width: AppTokens.borderWidth,
        ),
      ),
      labelStyle: text.bodyMedium!.copyWith(color: c.inkMuted),
      floatingLabelStyle: text.labelMedium!.copyWith(color: c.ink),
      hintStyle: text.bodyMedium!.copyWith(color: c.inkMuted),
      helperStyle: text.bodySmall!.copyWith(color: c.inkMuted),
      errorStyle: text.bodySmall!.copyWith(
        color: c.negativeText,
        fontWeight: .w600,
      ),
      // A helper or an error says all of it at a phone's width too: it
      // wraps, where Material's default cuts it to one line with "…".
      helperMaxLines: 3,
      errorMaxLines: 3,
      prefixIconColor: c.ink,
      suffixIconColor: c.ink,
      iconColor: c.ink,
    ),
    searchBarTheme: SearchBarThemeData(
      backgroundColor: WidgetStatePropertyAll(c.sheet),
      surfaceTintColor: const WidgetStatePropertyAll(Colors.transparent),
      shadowColor: const WidgetStatePropertyAll(Colors.transparent),
      elevation: const WidgetStatePropertyAll(0),
      overlayColor: WidgetStatePropertyAll(c.ink.withValues(alpha: 0.04)),
      side: WidgetStateProperty.resolveWith(
        (s) => s.contains(WidgetState.focused)
            ? BorderSide(color: c.focus, width: AppTokens.borderWidth)
            : inkSide,
      ),
      shape: const WidgetStatePropertyAll(
        RoundedRectangleBorder(
          borderRadius: .all(Radius.circular(AppTokens.radiusSm)),
        ),
      ),
      textStyle: WidgetStatePropertyAll(text.bodyLarge),
      hintStyle: WidgetStatePropertyAll(
        text.bodyLarge!.copyWith(color: c.inkMuted),
      ),
      constraints: const BoxConstraints(minHeight: 48),
      padding: const WidgetStatePropertyAll(
        EdgeInsets.symmetric(horizontal: 12),
      ),
    ),
    cardTheme: CardThemeData(
      color: c.sheet,
      surfaceTintColor: Colors.transparent,
      shadowColor: Colors.transparent,
      elevation: 0,
      margin: .zero,
      clipBehavior: .none,
      shape: raisedMd,
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: c.sheet,
      surfaceTintColor: Colors.transparent,
      shadowColor: Colors.transparent,
      elevation: 0,
      shape: raisedLg,
      barrierColor: c.scrim,
      titleTextStyle: text.headlineSmall,
      contentTextStyle: text.bodyMedium,
      insetPadding: const .symmetric(
        horizontal: AppTokens.spaceMd,
        vertical: AppTokens.spaceLg,
      ),
      actionsPadding: const .fromLTRB(
        AppTokens.spaceLg,
        0,
        AppTokens.spaceLg,
        AppTokens.spaceLg,
      ),
      constraints: const BoxConstraints(maxWidth: AppTokens.dialogMaxWidth),
    ),
    bottomSheetTheme: BottomSheetThemeData(
      backgroundColor: c.sheet,
      surfaceTintColor: Colors.transparent,
      shadowColor: Colors.transparent,
      elevation: 0,
      modalElevation: 0,
      modalBarrierColor: c.scrim,
      showDragHandle: true,
      dragHandleColor: c.ink,
      dragHandleSize: const Size(40, 5),
      constraints: const BoxConstraints(maxWidth: AppTokens.sheetMaxWidth),
      shape: RoundedRectangleBorder(
        side: inkSide,
        borderRadius: const .vertical(top: Radius.circular(AppTokens.radiusLg)),
      ),
    ),
    popupMenuTheme: PopupMenuThemeData(
      color: c.sheet,
      surfaceTintColor: Colors.transparent,
      shadowColor: Colors.transparent,
      elevation: 0,
      shape: raisedMenu,
      textStyle: text.bodyMedium,
      labelTextStyle: WidgetStateProperty.resolveWith(
        (s) =>
            text.bodyMedium!.copyWith(color: _disabled(s) ? c.inkMuted : c.ink),
      ),
      menuPadding: const .symmetric(vertical: AppTokens.spaceXs),
    ),
    menuTheme: MenuThemeData(
      style: MenuStyle(
        backgroundColor: WidgetStatePropertyAll(c.sheet),
        surfaceTintColor: const WidgetStatePropertyAll(Colors.transparent),
        shadowColor: const WidgetStatePropertyAll(Colors.transparent),
        elevation: const WidgetStatePropertyAll(0),
        side: WidgetStatePropertyAll(inkSide),
        shape: WidgetStatePropertyAll(raisedMenu),
        padding: const WidgetStatePropertyAll(
          EdgeInsets.symmetric(vertical: AppTokens.spaceXs),
        ),
      ),
    ),
    dropdownMenuTheme: DropdownMenuThemeData(
      textStyle: text.bodyLarge,
      menuStyle: MenuStyle(
        backgroundColor: WidgetStatePropertyAll(c.sheet),
        surfaceTintColor: const WidgetStatePropertyAll(Colors.transparent),
        elevation: const WidgetStatePropertyAll(0),
        side: WidgetStatePropertyAll(inkSide),
        shape: WidgetStatePropertyAll(raisedMenu),
      ),
    ),
    listTileTheme: ListTileThemeData(
      iconColor: c.ink,
      textColor: c.ink,
      titleTextStyle: text.titleMedium,
      subtitleTextStyle: text.bodyMedium!.copyWith(color: c.inkMuted),
      leadingAndTrailingTextStyle: typo.data.copyWith(color: c.inkMuted),
      contentPadding: const .symmetric(horizontal: AppTokens.spaceMd),
      minVerticalPadding: 10,
      minLeadingWidth: 24,
      horizontalTitleGap: AppTokens.spaceSmPlus,
      selectedColor: c.ink,
      selectedTileColor: c.selection,
      tileColor: Colors.transparent,
      visualDensity: .standard,
      shape: const RoundedRectangleBorder(),
    ),
    expansionTileTheme: ExpansionTileThemeData(
      iconColor: c.ink,
      collapsedIconColor: c.ink,
      textColor: c.ink,
      collapsedTextColor: c.ink,
      tilePadding: const .symmetric(horizontal: AppTokens.spaceMd),
      shape: const Border(),
      collapsedShape: const Border(),
    ),
    dividerTheme: DividerThemeData(
      color: c.rule,
      thickness: AppTokens.hairline,
      space: AppTokens.spaceMd,
    ),
    tooltipTheme: TooltipThemeData(
      decoration: BoxDecoration(
        color: c.ink,
        borderRadius: const .all(Radius.circular(AppTokens.radiusSm)),
      ),
      textStyle: text.bodySmall!.copyWith(color: c.paper, fontSize: 12.5),
      padding: const .symmetric(horizontal: AppTokens.spaceSm, vertical: 6),
      margin: const .all(AppTokens.spaceSm),
      waitDuration: const Duration(milliseconds: 400),
      preferBelow: true,
    ),
    snackBarTheme: SnackBarThemeData(
      backgroundColor: c.ink,
      contentTextStyle: text.bodyMedium!.copyWith(color: c.paper),
      actionTextColor: c.accent,
      behavior: SnackBarBehavior.floating,
      elevation: 0,
      width: _desktopPlatform ? 480 : null,
      shape: const RoundedRectangleBorder(
        borderRadius: .all(Radius.circular(AppTokens.radiusSm)),
      ),
    ),
    badgeTheme: BadgeThemeData(
      backgroundColor: c.negative,
      textColor: c.stickerInk,
      textStyle: typo.stamp.copyWith(fontSize: 10.5, letterSpacing: 0.3),
      smallSize: 8,
      largeSize: 18,
    ),
    tabBarTheme: TabBarThemeData(
      indicator: UnderlineTabIndicator(
        borderSide: BorderSide(color: c.ink, width: 3),
      ),
      indicatorSize: TabBarIndicatorSize.tab,
      labelColor: c.ink,
      unselectedLabelColor: c.inkMuted,
      labelStyle: text.labelLarge,
      unselectedLabelStyle: text.labelLarge,
      dividerColor: c.rule,
      dividerHeight: AppTokens.hairline,
      overlayColor: WidgetStatePropertyAll(c.ink.withValues(alpha: 0.05)),
      splashFactory: NoSplash.splashFactory,
    ),
    checkboxTheme: CheckboxThemeData(
      fillColor: WidgetStateProperty.resolveWith((s) {
        if (s.contains(WidgetState.selected)) {
          return _disabled(s) ? c.inkDisabled : c.ink;
        }
        return _disabled(s) ? Colors.transparent : c.sheet;
      }),
      checkColor: WidgetStatePropertyAll(c.paper),
      side: WidgetStateBorderSide.resolveWith(
        (s) => BorderSide(
          color: _disabled(s) ? c.inkDisabled : c.ink,
          width: AppTokens.borderWidth,
        ),
      ),
      shape: const RoundedRectangleBorder(
        borderRadius: .all(Radius.circular(3)),
      ),
      overlayColor: WidgetStatePropertyAll(c.ink.withValues(alpha: 0.08)),
      materialTapTargetSize: .padded,
      visualDensity: .standard,
    ),
    radioTheme: RadioThemeData(
      fillColor: WidgetStateProperty.resolveWith(
        (s) => _disabled(s) ? c.inkDisabled : c.ink,
      ),
      overlayColor: WidgetStatePropertyAll(c.ink.withValues(alpha: 0.08)),
      materialTapTargetSize: .padded,
      visualDensity: .standard,
    ),
    switchTheme: SwitchThemeData(
      thumbColor: WidgetStateProperty.resolveWith((s) {
        if (_disabled(s)) return c.inkDisabled;
        return s.contains(WidgetState.selected) ? c.stickerInk : c.ink;
      }),
      trackColor: WidgetStateProperty.resolveWith((s) {
        if (_disabled(s)) return c.wash;
        return s.contains(WidgetState.selected) ? c.accent : c.wash;
      }),
      trackOutlineColor: WidgetStateProperty.resolveWith((s) {
        if (_disabled(s)) return c.inkDisabled;
        return s.contains(WidgetState.selected) ? c.stickerInk : c.ink;
      }),
      trackOutlineWidth: const WidgetStatePropertyAll(AppTokens.borderWidth),
      overlayColor: WidgetStatePropertyAll(c.ink.withValues(alpha: 0.08)),
      materialTapTargetSize: .padded,
    ),
    sliderTheme: SliderThemeData(
      activeTrackColor: c.ink,
      inactiveTrackColor: c.wash,
      thumbColor: c.ink,
      overlayColor: c.ink.withValues(alpha: 0.08),
      valueIndicatorColor: c.ink,
      valueIndicatorTextStyle: typo.data.copyWith(color: c.paper),
    ),
    progressIndicatorTheme: ProgressIndicatorThemeData(
      color: c.ink,
      linearTrackColor: c.wash,
      circularTrackColor: Colors.transparent,
      linearMinHeight: 6,
      refreshBackgroundColor: c.sheet,
    ),
    datePickerTheme: DatePickerThemeData(
      backgroundColor: c.sheet,
      surfaceTintColor: Colors.transparent,
      shadowColor: Colors.transparent,
      elevation: 0,
      shape: raisedLg,
      headerBackgroundColor: c.accent,
      headerForegroundColor: c.stickerInk,
      headerHeadlineStyle: text.headlineSmall,
      headerHelpStyle: text.labelMedium,
      dividerColor: c.ink,
      weekdayStyle: text.labelMedium!.copyWith(color: c.inkMuted),
      dayStyle: text.bodyMedium,
      dayForegroundColor: WidgetStateProperty.resolveWith((s) {
        if (_disabled(s)) return c.inkDisabled;
        return s.contains(WidgetState.selected) ? c.paper : c.ink;
      }),
      dayBackgroundColor: WidgetStateProperty.resolveWith(
        (s) => s.contains(WidgetState.selected) ? c.ink : null,
      ),
      dayShape: const WidgetStatePropertyAll(
        RoundedRectangleBorder(
          borderRadius: .all(Radius.circular(AppTokens.radiusSm)),
        ),
      ),
      todayForegroundColor: WidgetStateProperty.resolveWith(
        (s) => s.contains(WidgetState.selected) ? c.paper : c.ink,
      ),
      todayBackgroundColor: WidgetStateProperty.resolveWith(
        (s) => s.contains(WidgetState.selected) ? c.ink : null,
      ),
      todayBorder: inkSide,
      yearForegroundColor: WidgetStateProperty.resolveWith(
        (s) => s.contains(WidgetState.selected) ? c.paper : c.ink,
      ),
      yearBackgroundColor: WidgetStateProperty.resolveWith(
        (s) => s.contains(WidgetState.selected) ? c.ink : null,
      ),
      yearShape: const WidgetStatePropertyAll(
        RoundedRectangleBorder(
          borderRadius: .all(Radius.circular(AppTokens.radiusSm)),
        ),
      ),
      rangeSelectionBackgroundColor: c.selection,
      cancelButtonStyle: _flat(c, text),
      confirmButtonStyle: _flat(c, text),
    ),
  );
}

/// Page transitions: the new page fades in and settles 2 % of its height
/// upwards in [AppMotion.slow]; nothing moves when reduced motion is on.
/// iOS keeps Cupertino's slide, which carries the swipe back.
class AppPageTransitionsBuilder extends PageTransitionsBuilder {
  const new();

  static final Animatable<Offset> _rise = Tween<Offset>(
    begin: const Offset(0, 0.02),
    end: Offset.zero,
  ).chain(CurveTween(curve: AppMotion.enter));

  static final Animatable<double> _fade = CurveTween(curve: AppMotion.enter);

  @override
  Duration get transitionDuration => AppMotion.slow;

  @override
  Duration get reverseTransitionDuration => const Duration(milliseconds: 200);

  @override
  Widget buildTransitions<T>(
    PageRoute<T> route,
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    if (AppMotion.reduced(context)) return child;
    return FadeTransition(
      opacity: animation.drive(_fade),
      child: SlideTransition(position: animation.drive(_rise), child: child),
    );
  }
}
