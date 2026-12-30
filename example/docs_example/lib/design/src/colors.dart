import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

/// What a colored thing means. Every colored element of the app — a toast,
/// a sync chip, a callout, a PASS/FAIL stamp — picks one of these, never a
/// color: [AppColors.fill] and [AppColors.text] turn it into ink.
enum AppTone {
  /// Nothing to say: offline, not run, a plain note. Putty.
  neutral,

  /// The one highlight of a page: the primary action, a search hit, the
  /// selected destination. Highlighter yellow.
  accent,

  /// Done and safe: synced, passed, saved. Lime.
  positive,

  /// On its way or worth knowing: queued, running, info. Sky.
  info,

  /// Needs patience: waiting to retry, a warning. Orange.
  caution,

  /// Needs a decision: a sync conflict. Pink.
  conflict,

  /// Went wrong: an error, a stuck change, a failed check. Tomato.
  negative,
}

/// The palette of "Hard Copy": ink on paper, and flat sticker colors.
///
/// Three rules decide every color in the app:
/// - page surfaces ([paper], [sheet], [wash]) carry page ink ([ink],
///   [inkMuted]) and are outlined in [ink];
/// - stickers — the tone fills from [fill] — carry [stickerInk] for their
///   text, icons and outline, in both themes, because a sticker is printed
///   once and looks the same on any page;
/// - hard shadows are [shadow], and a pastel fill never stands on the page
///   without an ink outline (it is too close to the paper to be seen alone).
///
/// Read it with [AppColors.of].
@immutable
class AppColors extends ThemeExtension<AppColors> {
  const new({
    required this.brightness,
    required this.paper,
    required this.sheet,
    required this.wash,
    required this.ink,
    required this.inkMuted,
    required this.rule,
    required this.shadow,
    required this.link,
    required this.focus,
    required this.selection,
    required this.scrim,
    required this.stickerInk,
    required this.accent,
    required this.positive,
    required this.info,
    required this.caution,
    required this.conflict,
    required this.negative,
    required this.neutral,
    required this.accentText,
    required this.positiveText,
    required this.infoText,
    required this.cautionText,
    required this.conflictText,
    required this.negativeText,
    required this.neutralText,
  });

  final Brightness brightness;

  /// The page itself: the scaffold, the app bar, the navigation.
  final Color paper;

  /// Anything raised off the page: cards, sheets, dialogs, inputs, code.
  final Color sheet;

  /// A quiet fill on the page: hovered rows, table headers, inline code,
  /// tracks. A shade darker than [paper] in the light theme, lighter in the
  /// dark one.
  final Color wash;

  /// Text, icons, outlines.
  final Color ink;

  /// Secondary text. At least 4.5:1 on [paper], [sheet] and [wash].
  final Color inkMuted;

  /// Hairline rules between rows. Decorative: it carries no meaning alone.
  final Color rule;

  /// The solid offset shadow of raised things.
  final Color shadow;

  /// Links in running text.
  final Color link;

  /// The keyboard focus ring.
  final Color focus;

  /// Selected text: the highlighter.
  final Color selection;

  /// Behind a sheet or a dialog.
  final Color scrim;

  /// Text, icons and outlines on a sticker fill, in both themes.
  final Color stickerInk;

  /// Sticker fills, one per [AppTone].
  final Color accent;
  final Color positive;
  final Color info;
  final Color caution;
  final Color conflict;
  final Color negative;
  final Color neutral;

  /// Text in a tone's color directly on the page (not on its sticker). At
  /// least 4.5:1 on [paper] and [sheet].
  final Color accentText;
  final Color positiveText;
  final Color infoText;
  final Color cautionText;
  final Color conflictText;
  final Color negativeText;
  final Color neutralText;

  /// Disabled text and outlines. Exempt from contrast rules, like every
  /// disabled control.
  Color get inkDisabled => ink.withValues(alpha: 0.38);

  bool get isDark => brightness == Brightness.dark;

  /// The sticker fill of [tone].
  Color fill(AppTone tone) => switch (tone) {
    AppTone.neutral => neutral,
    AppTone.accent => accent,
    AppTone.positive => positive,
    AppTone.info => info,
    AppTone.caution => caution,
    AppTone.conflict => conflict,
    AppTone.negative => negative,
  };

  /// [tone]'s color for text and icons directly on the page.
  Color text(AppTone tone) => switch (tone) {
    AppTone.neutral => neutralText,
    AppTone.accent => accentText,
    AppTone.positive => positiveText,
    AppTone.info => infoText,
    AppTone.caution => cautionText,
    AppTone.conflict => conflictText,
    AppTone.negative => negativeText,
  };

  /// The light theme: newsprint and black ink.
  static const AppColors light = AppColors(
    brightness: Brightness.light,
    paper: Color(0xFFF4EFE6),
    sheet: Color(0xFFFFFDF8),
    wash: Color(0xFFEAE3D6),
    ink: Color(0xFF151515),
    inkMuted: Color(0xFF58534A),
    rule: Color(0xFFD3CBBC),
    shadow: Color(0xFF151515),
    link: Color(0xFF1F45E6),
    focus: Color(0xFF1F45E6),
    selection: Color(0x8CFFD93D),
    scrim: Color(0x66151515),
    stickerInk: Color(0xFF151515),
    accent: Color(0xFFFFD93D),
    positive: Color(0xFFB4EC84),
    info: Color(0xFFA6D4FF),
    caution: Color(0xFFFFB25B),
    conflict: Color(0xFFFFA8DC),
    negative: Color(0xFFFF7A6A),
    neutral: Color(0xFFD7D1C5),
    accentText: Color(0xFF7A5A00),
    positiveText: Color(0xFF2C6B12),
    infoText: Color(0xFF0A5AA6),
    cautionText: Color(0xFF8A4600),
    conflictText: Color(0xFF9A1C69),
    negativeText: Color(0xFFB8261B),
    neutralText: Color(0xFF58534A),
  );

  /// The dark theme: the same print, as a negative. The stickers do not
  /// change; the shadow is a dimmed ink so it reads as shade, not glare.
  static const AppColors dark = AppColors(
    brightness: Brightness.dark,
    paper: Color(0xFF141414),
    sheet: Color(0xFF1D1D1D),
    wash: Color(0xFF262626),
    ink: Color(0xFFF1EBDF),
    inkMuted: Color(0xFFB3AB9C),
    rule: Color(0xFF34312C),
    shadow: Color(0xFF7C766C),
    link: Color(0xFF9DB1FF),
    focus: Color(0xFF9DB1FF),
    selection: Color(0x59FFD93D),
    scrim: Color(0x99000000),
    stickerInk: Color(0xFF151515),
    accent: Color(0xFFFFD93D),
    positive: Color(0xFFB4EC84),
    info: Color(0xFFA6D4FF),
    caution: Color(0xFFFFB25B),
    conflict: Color(0xFFFFA8DC),
    negative: Color(0xFFFF7A6A),
    neutral: Color(0xFFD7D1C5),
    accentText: Color(0xFFFFD93D),
    positiveText: Color(0xFFB4EC84),
    infoText: Color(0xFFA6D4FF),
    cautionText: Color(0xFFFFB25B),
    conflictText: Color(0xFFFFA8DC),
    negativeText: Color(0xFFFF7A6A),
    neutralText: Color(0xFFB3AB9C),
  );

  /// The palette of the theme [context] is in; the light or dark default
  /// when the theme was not built by [AppTheme].
  static AppColors of(BuildContext context) {
    final theme = Theme.of(context);
    return theme.extension<AppColors>() ??
        (theme.brightness == Brightness.dark ? dark : light);
  }

  @override
  AppColors copyWith({
    Brightness? brightness,
    Color? paper,
    Color? sheet,
    Color? wash,
    Color? ink,
    Color? inkMuted,
    Color? rule,
    Color? shadow,
    Color? link,
    Color? focus,
    Color? selection,
    Color? scrim,
    Color? stickerInk,
    Color? accent,
    Color? positive,
    Color? info,
    Color? caution,
    Color? conflict,
    Color? negative,
    Color? neutral,
    Color? accentText,
    Color? positiveText,
    Color? infoText,
    Color? cautionText,
    Color? conflictText,
    Color? negativeText,
    Color? neutralText,
  }) {
    return AppColors(
      brightness: brightness ?? this.brightness,
      paper: paper ?? this.paper,
      sheet: sheet ?? this.sheet,
      wash: wash ?? this.wash,
      ink: ink ?? this.ink,
      inkMuted: inkMuted ?? this.inkMuted,
      rule: rule ?? this.rule,
      shadow: shadow ?? this.shadow,
      link: link ?? this.link,
      focus: focus ?? this.focus,
      selection: selection ?? this.selection,
      scrim: scrim ?? this.scrim,
      stickerInk: stickerInk ?? this.stickerInk,
      accent: accent ?? this.accent,
      positive: positive ?? this.positive,
      info: info ?? this.info,
      caution: caution ?? this.caution,
      conflict: conflict ?? this.conflict,
      negative: negative ?? this.negative,
      neutral: neutral ?? this.neutral,
      accentText: accentText ?? this.accentText,
      positiveText: positiveText ?? this.positiveText,
      infoText: infoText ?? this.infoText,
      cautionText: cautionText ?? this.cautionText,
      conflictText: conflictText ?? this.conflictText,
      negativeText: negativeText ?? this.negativeText,
      neutralText: neutralText ?? this.neutralText,
    );
  }

  @override
  AppColors lerp(covariant AppColors? other, double t) {
    if (other == null) return this;
    Color l(Color a, Color b) => Color.lerp(a, b, t)!;
    return AppColors(
      brightness: t < 0.5 ? brightness : other.brightness,
      paper: l(paper, other.paper),
      sheet: l(sheet, other.sheet),
      wash: l(wash, other.wash),
      ink: l(ink, other.ink),
      inkMuted: l(inkMuted, other.inkMuted),
      rule: l(rule, other.rule),
      shadow: l(shadow, other.shadow),
      link: l(link, other.link),
      focus: l(focus, other.focus),
      selection: l(selection, other.selection),
      scrim: l(scrim, other.scrim),
      stickerInk: l(stickerInk, other.stickerInk),
      accent: l(accent, other.accent),
      positive: l(positive, other.positive),
      info: l(info, other.info),
      caution: l(caution, other.caution),
      conflict: l(conflict, other.conflict),
      negative: l(negative, other.negative),
      neutral: l(neutral, other.neutral),
      accentText: l(accentText, other.accentText),
      positiveText: l(positiveText, other.positiveText),
      infoText: l(infoText, other.infoText),
      cautionText: l(cautionText, other.cautionText),
      conflictText: l(conflictText, other.conflictText),
      negativeText: l(negativeText, other.negativeText),
      neutralText: l(neutralText, other.neutralText),
    );
  }
}

/// The WCAG 2 contrast ratio of two opaque colors, from 1 to 21.
///
/// Text needs 4.5:1 against what is behind it, large text and the outlines
/// of controls 3:1. The design tests assert every text role with this.
double contrastRatio(Color a, Color b) {
  final la = a.computeLuminance();
  final lb = b.computeLuminance();
  return (math.max(la, lb) + 0.05) / (math.min(la, lb) + 0.05);
}
