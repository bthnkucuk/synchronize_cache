import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

/// The three bundled font families, declared under `flutter: fonts:` in the
/// app's pubspec. Nothing is downloaded at run time.
abstract final class AppFonts {
  /// Space Grotesk (500, 600, 700): headings, titles, buttons, labels.
  static const String display = 'SpaceGrotesk';

  /// Inter (400, 400 italic, 600): everything that is read.
  static const String text = 'Inter';

  /// JetBrains Mono (400, 700): code, and data — ids, times, counts,
  /// stamps.
  static const String mono = 'JetBrainsMono';

  /// Where a glyph a family lacks is looked for next. Space Grotesk has no
  /// Cyrillic, Inter has it.
  static const List<String> fallback = [text];

  /// The web engine's own fallback family. CanvasKit downloads a font by
  /// this name from fonts.gstatic.com unless the app bundles one — however
  /// every style of the app names its family — so Inter's regular face is
  /// bundled under this name too ([webFallbackFile]): nothing is fetched
  /// from a CDN to start, and a glyph none of the app's families has is
  /// looked for in Inter — then in the Noto fonts the engine fetches on
  /// demand, for an emoji or a CJK character. Not a family a style names.
  static const String webFallback = 'Roboto';

  /// The file bundled as [webFallback].
  static const String webFallbackFile =
      'assets/design/fonts/inter/Inter-Regular.otf';

  /// The font files and their licenses, family by family, as bundled.
  static const Map<String, List<String>> files = {
    display: [
      'assets/design/fonts/space_grotesk/SpaceGrotesk-Medium.ttf',
      'assets/design/fonts/space_grotesk/SpaceGrotesk-SemiBold.ttf',
      'assets/design/fonts/space_grotesk/SpaceGrotesk-Bold.ttf',
    ],
    text: [
      'assets/design/fonts/inter/Inter-Regular.otf',
      'assets/design/fonts/inter/Inter-Italic.otf',
      'assets/design/fonts/inter/Inter-SemiBold.otf',
    ],
    mono: [
      'assets/design/fonts/jetbrains_mono/JetBrainsMono-Regular.ttf',
      'assets/design/fonts/jetbrains_mono/JetBrainsMono-Bold.ttf',
    ],
  };

  static const Map<String, String> _licenses = {
    'Space Grotesk (font)': 'assets/design/fonts/space_grotesk/OFL.txt',
    'Inter (font)': 'assets/design/fonts/inter/OFL.txt',
    'JetBrains Mono (font)': 'assets/design/fonts/jetbrains_mono/OFL.txt',
  };

  static bool _registered = false;

  /// Adds the fonts' SIL Open Font License texts to the [LicenseRegistry],
  /// so they show on the license page. Call once, in `main`.
  static void registerLicenses() {
    if (_registered) return;
    _registered = true;
    LicenseRegistry.addLicense(() async* {
      for (final entry in _licenses.entries) {
        final text = await rootBundle.loadString(entry.value);
        yield LicenseEntryWithLineBreaks([entry.key], text);
      }
    });
  }
}

TextStyle _display(
  double size,
  double height,
  double tracking,
  FontWeight weight,
) => TextStyle(
  fontFamily: AppFonts.display,
  fontFamilyFallback: AppFonts.fallback,
  fontSize: size,
  height: height,
  letterSpacing: tracking,
  fontWeight: weight,
  leadingDistribution: .even,
);

TextStyle _text(double size, double height, double tracking) => TextStyle(
  fontFamily: AppFonts.text,
  fontSize: size,
  height: height,
  letterSpacing: tracking,
  fontWeight: .w400,
  leadingDistribution: .even,
);

/// The Material type scale in the app's fonts. Display and headline roles
/// are Space Grotesk Bold with tight tracking; titles and labels are Space
/// Grotesk SemiBold; body roles are Inter.
///
/// Colors are not set here: the theme gives every role the page ink, and
/// [TextTheme.bodySmall] the muted ink.
TextTheme appTextTheme() => TextTheme(
  displayLarge: _display(56, 1.05, -1.6, FontWeight.w700),
  displayMedium: _display(44, 1.08, -1.1, FontWeight.w700),
  displaySmall: _display(36, 1.1, -0.7, FontWeight.w700),
  headlineLarge: _display(32, 1.15, -0.5, FontWeight.w700),
  headlineMedium: _display(28, 1.2, -0.4, FontWeight.w700),
  headlineSmall: _display(24, 1.25, -0.2, FontWeight.w700),
  titleLarge: _display(20, 1.3, -0.1, FontWeight.w700),
  titleMedium: _display(16, 1.35, 0, FontWeight.w600),
  titleSmall: _display(14, 1.35, 0.1, FontWeight.w600),
  bodyLarge: _text(16, 1.5, 0),
  bodyMedium: _text(15, 1.5, 0),
  bodySmall: _text(13, 1.45, 0.1),
  labelLarge: _display(15, 1.2, 0.1, FontWeight.w600),
  labelMedium: _display(13, 1.2, 0.2, FontWeight.w600),
  labelSmall: _display(11.5, 1.2, 0.4, FontWeight.w600),
);

/// The roles the Material scale does not have. Read with
/// [AppTypography.of]; like the text theme, they carry no color.
@immutable
class AppTypography extends ThemeExtension<AppTypography> {
  const new({
    required this.prose,
    required this.lead,
    required this.code,
    required this.codeInline,
    required this.data,
    required this.stamp,
    required this.eyebrow,
    required this.chip,
  });

  /// Docs paragraphs: Inter 17 on 1.65, about 75 characters to a line in
  /// [AppTokens.readingMaxWidth].
  final TextStyle prose;

  /// The paragraph under a landing page headline.
  final TextStyle lead;

  /// Code blocks: JetBrains Mono 13.5 on 1.6, no ligatures — what is shown
  /// is what is typed.
  final TextStyle code;

  /// Code inside a sentence, a notch smaller than [prose].
  final TextStyle codeInline;

  /// Machine data in the UI: ids, timestamps, counts, durations.
  final TextStyle data;

  /// Verdicts and labels printed like a rubber stamp: PASS, FAIL, DART,
  /// ARMED. Always upper case (the widgets do that).
  final TextStyle stamp;

  /// The small upper-case line over a heading, and group titles in the docs
  /// sidebar.
  final TextStyle eyebrow;

  /// Sync-state chips and other small labels in words.
  final TextStyle chip;

  static const AppTypography standard = AppTypography(
    prose: TextStyle(
      fontFamily: AppFonts.text,
      fontSize: 17,
      height: 1.65,
      fontWeight: .w400,
      leadingDistribution: .even,
    ),
    lead: TextStyle(
      fontFamily: AppFonts.text,
      fontSize: 19,
      height: 1.55,
      fontWeight: .w400,
      leadingDistribution: .even,
    ),
    code: TextStyle(
      fontFamily: AppFonts.mono,
      fontFamilyFallback: AppFonts.fallback,
      fontSize: 13.5,
      height: 1.6,
      fontWeight: .w400,
      leadingDistribution: .even,
    ),
    codeInline: TextStyle(
      fontFamily: AppFonts.mono,
      fontFamilyFallback: AppFonts.fallback,
      fontSize: 15,
      fontWeight: .w400,
    ),
    data: TextStyle(
      fontFamily: AppFonts.mono,
      fontFamilyFallback: AppFonts.fallback,
      fontSize: 12.5,
      height: 1.4,
      fontWeight: .w400,
      leadingDistribution: .even,
    ),
    stamp: TextStyle(
      fontFamily: AppFonts.mono,
      fontFamilyFallback: AppFonts.fallback,
      fontSize: 11.5,
      height: 1.1,
      letterSpacing: 1.1,
      fontWeight: .w700,
      leadingDistribution: .even,
    ),
    eyebrow: TextStyle(
      fontFamily: AppFonts.display,
      fontFamilyFallback: AppFonts.fallback,
      fontSize: 12,
      height: 1.2,
      letterSpacing: 1.4,
      fontWeight: .w600,
      leadingDistribution: .even,
    ),
    chip: TextStyle(
      fontFamily: AppFonts.display,
      fontFamilyFallback: AppFonts.fallback,
      fontSize: 12.5,
      height: 1.15,
      letterSpacing: 0.1,
      fontWeight: .w600,
      leadingDistribution: .even,
    ),
  );

  /// The roles of the theme [context] is in.
  static AppTypography of(BuildContext context) =>
      Theme.of(context).extension<AppTypography>() ?? standard;

  @override
  AppTypography copyWith({
    TextStyle? prose,
    TextStyle? lead,
    TextStyle? code,
    TextStyle? codeInline,
    TextStyle? data,
    TextStyle? stamp,
    TextStyle? eyebrow,
    TextStyle? chip,
  }) => AppTypography(
    prose: prose ?? this.prose,
    lead: lead ?? this.lead,
    code: code ?? this.code,
    codeInline: codeInline ?? this.codeInline,
    data: data ?? this.data,
    stamp: stamp ?? this.stamp,
    eyebrow: eyebrow ?? this.eyebrow,
    chip: chip ?? this.chip,
  );

  @override
  AppTypography lerp(covariant AppTypography? other, double t) {
    if (other == null) return this;
    TextStyle l(TextStyle a, TextStyle b) => TextStyle.lerp(a, b, t)!;
    return AppTypography(
      prose: l(prose, other.prose),
      lead: l(lead, other.lead),
      code: l(code, other.code),
      codeInline: l(codeInline, other.codeInline),
      data: l(data, other.data),
      stamp: l(stamp, other.stamp),
      eyebrow: l(eyebrow, other.eyebrow),
      chip: l(chip, other.chip),
    );
  }
}
