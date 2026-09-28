import 'dart:io';

import 'package:docs_example/design/design.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('every bundled font file is in the asset bundle and loads', () async {
    for (final MapEntry(key: family, value: files) in AppFonts.files.entries) {
      final loader = FontLoader(family);
      for (final file in files) {
        loader.addFont(rootBundle.load(file));
      }
      await loader.load();
    }
  });

  // QA 2026-09-28 #14: the web build fetched Roboto from fonts.gstatic.com —
  // CanvasKit's own fallback font, downloaded unless the app bundles a family
  // by that name, whatever the app's styles name.
  test("the web engine's fallback family is bundled under its name — "
      "Inter's regular face — and loads", () async {
    final pubspec = File('pubspec.yaml').readAsStringSync();
    expect(
      pubspec,
      contains(
        '- family: ${AppFonts.webFallback}\n'
        '      fonts:\n'
        '        - asset: ${AppFonts.webFallbackFile}',
      ),
    );
    expect(AppFonts.webFallback, 'Roboto');
    expect(AppFonts.files[AppFonts.text], contains(AppFonts.webFallbackFile));
    final loader = FontLoader(AppFonts.webFallback)
      ..addFont(rootBundle.load(AppFonts.webFallbackFile));
    await loader.load();
    // Not a family the app's styles may name: the existing test holds them
    // to [AppFonts.files], which it is not in.
    expect(AppFonts.files.keys, isNot(contains(AppFonts.webFallback)));
  });

  test('the pubspec declares every family and every file', () {
    final pubspec = File('pubspec.yaml').readAsStringSync();
    for (final MapEntry(key: family, value: files) in AppFonts.files.entries) {
      expect(pubspec, contains('- family: $family'));
      for (final file in files) {
        expect(pubspec, contains('asset: $file'));
      }
    }
  });

  test('the themes name only the bundled families', () {
    for (final theme in [AppTheme.light(), AppTheme.dark()]) {
      final t = theme.textTheme;
      final typo = theme.extension<AppTypography>()!;
      final styles = [
        t.displayLarge,
        t.displayMedium,
        t.displaySmall,
        t.headlineLarge,
        t.headlineMedium,
        t.headlineSmall,
        t.titleLarge,
        t.titleMedium,
        t.titleSmall,
        t.bodyLarge,
        t.bodyMedium,
        t.bodySmall,
        t.labelLarge,
        t.labelMedium,
        t.labelSmall,
        typo.prose,
        typo.lead,
        typo.code,
        typo.codeInline,
        typo.data,
        typo.stamp,
        typo.eyebrow,
        typo.chip,
        theme.appBarTheme.titleTextStyle,
      ];
      for (final style in styles) {
        expect(AppFonts.files.keys, contains(style?.fontFamily));
      }
    }
  });

  test('the fonts\' licenses are on the license page', () async {
    AppFonts.registerLicenses();
    final entries = await LicenseRegistry.licenses.toList();
    final packages = {for (final entry in entries) ...entry.packages};
    expect(
      packages,
      containsAll([
        'Space Grotesk (font)',
        'Inter (font)',
        'JetBrains Mono (font)',
      ]),
    );
    final inter = entries.firstWhere(
      (entry) => entry.packages.contains('Inter (font)'),
    );
    expect(
      inter.paragraphs.map((paragraph) => paragraph.text).join(' '),
      contains('SIL OPEN FONT LICENSE'),
    );
  });
}
