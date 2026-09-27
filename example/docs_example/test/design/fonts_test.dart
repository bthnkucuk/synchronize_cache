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
