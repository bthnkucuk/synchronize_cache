import 'package:docs_example/design/design.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// Text needs 4.5:1 (WCAG 2 AA); outlines, the focus ring and the hard
/// shadow need 3:1 against the page to be seen.
const _text = 4.5;
const _nonText = 3.0;

void _atLeast(double ratio, Color fg, Color bg, String what) => expect(
  contrastRatio(fg, bg),
  greaterThanOrEqualTo(ratio),
  reason: '$what: ${contrastRatio(fg, bg).toStringAsFixed(2)}:1',
);

void main() {
  for (final (name, c) in [
    ('light', AppColors.light),
    ('dark', AppColors.dark),
  ]) {
    group(name, () {
      final surfaces = {'paper': c.paper, 'sheet': c.sheet, 'wash': c.wash};

      test('ink, muted ink and links read on every page surface', () {
        for (final MapEntry(key: surface, value: bg) in surfaces.entries) {
          _atLeast(_text, c.ink, bg, 'ink on $surface');
          _atLeast(_text, c.inkMuted, bg, 'inkMuted on $surface');
          _atLeast(_text, c.link, bg, 'link on $surface');
        }
      });

      test('every tone reads as text on paper and on sheets', () {
        for (final tone in AppTone.values) {
          _atLeast(_text, c.text(tone), c.paper, '${tone.name} on paper');
          _atLeast(_text, c.text(tone), c.sheet, '${tone.name} on sheet');
        }
      });

      // QA 2026-09-28 F12: a sticker's content is printed in the sticker's
      // print — the light theme's inks — in both themes.
      test("a sticker card's text reads on the armed card's fill: its ink, "
          'its muted ink and the negative text of the sticker print', () {
        final print = AppTheme.onSticker.extension<AppColors>()!;
        final fill = c.fill(AppTone.accent);
        _atLeast(_text, print.ink, fill, 'ink on the accent sticker');
        _atLeast(_text, print.inkMuted, fill, 'muted ink on it');
        _atLeast(
          _text,
          print.text(AppTone.negative),
          fill,
          'negative text on it',
        );
      });

      test('sticker ink reads on every sticker fill', () {
        for (final tone in AppTone.values) {
          _atLeast(_text, c.stickerInk, c.fill(tone), 'ink on ${tone.name}');
        }
      });

      test('outlines, the focus ring and the shadow stand out from the '
          'page', () {
        _atLeast(_nonText, c.ink, c.paper, 'outline');
        _atLeast(_nonText, c.focus, c.paper, 'focus ring on paper');
        _atLeast(_nonText, c.focus, c.sheet, 'focus ring on a sheet');
        _atLeast(_nonText, c.shadow, c.paper, 'hard shadow');
        _atLeast(_nonText, c.negativeText, c.sheet, 'error outline');
      });

      test('selected text and the search mark stay readable', () {
        final selected = Color.alphaBlend(c.selection, c.paper);
        _atLeast(_text, c.ink, selected, 'ink on the selection');
        _atLeast(_text, c.stickerInk, c.accent, 'search mark');
      });

      test('the color scheme pairs read', () {
        final s = AppTheme.fromColors(c).colorScheme;
        final pairs = {
          'onSurface': (s.onSurface, s.surface),
          'onSurfaceVariant': (s.onSurfaceVariant, s.surface),
          'onSurface on containers': (s.onSurface, s.surfaceContainerHighest),
          'onPrimary': (s.onPrimary, s.primary),
          'onPrimaryContainer': (s.onPrimaryContainer, s.primaryContainer),
          'onSecondary': (s.onSecondary, s.secondary),
          'onSecondaryContainer': (
            s.onSecondaryContainer,
            s.secondaryContainer,
          ),
          'onTertiary': (s.onTertiary, s.tertiary),
          'onTertiaryContainer': (s.onTertiaryContainer, s.tertiaryContainer),
          'onError': (s.onError, s.error),
          'onErrorContainer': (s.onErrorContainer, s.errorContainer),
          'onInverseSurface': (s.onInverseSurface, s.inverseSurface),
        };
        for (final MapEntry(key: role, value: (fg, bg)) in pairs.entries) {
          _atLeast(_text, fg, bg, role);
        }
      });

      test('the syntax colors read on the code sheet', () {
        for (final MapEntry(key: token, value: style) in AppSyntax.theme(
          c,
        ).entries) {
          if (style.color == null) continue;
          _atLeast(_text, style.color!, c.sheet, 'syntax "$token"');
        }
      });

      test('the text theme prints in page ink, bodySmall in muted ink', () {
        final t = AppTheme.fromColors(c).textTheme;
        for (final style in [
          t.displayLarge,
          t.headlineSmall,
          t.titleMedium,
          t.bodyLarge,
          t.bodyMedium,
          t.labelLarge,
        ]) {
          expect(style?.color, c.ink);
        }
        expect(t.bodySmall?.color, c.inkMuted);
      });
    });
  }
}
