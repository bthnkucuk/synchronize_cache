import 'package:docs_example/design/design.dart';
import 'package:docs_example/design/gallery.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'harness.dart';

const _sections = [
  'Palette',
  'Type',
  'Space, radii, lines, shadows',
  'Buttons',
  'Inputs and controls',
  'Chips, sync states, stamps',
  'Cards',
  'Lists',
  'Tables',
  'Callouts and choices',
  'Pager',
  'Scenario results',
  'Empty and error states',
  'Transient states',
  'Code',
  'Docs page',
  'Toasts, sheets, dialogs',
  'Window',
  'Windows side by side',
  'Menus',
  'Tabs',
  'Sidebar and bottom bar',
  'Search palette',
  'Hero',
];

/// Tall enough that every section of the gallery is built at once — at 320
/// wide too, where the previews are narrow and the text runs long.
Size _tall(Size window) => Size(window.width, 32000);

void main() {
  for (final brightness in Brightness.values) {
    for (final window in [narrowPhone, desktop]) {
      testWidgets('the gallery shows every section in ${brightness.name} at '
          '${window.width.toInt()} wide', (tester) async {
        await pumpDesign(
          tester,
          const DesignGallery(),
          brightness: brightness,
          size: _tall(window),
          scaffold: false,
        );
        await tester.pumpAndSettle();
        for (final section in _sections) {
          expect(
            find.widgetWithText(AppSectionHeader, section),
            findsOneWidget,
            reason: section,
          );
        }
        expect(tester.takeException(), isNull);
      });
    }
  }

  testWidgets('the gallery switches between light and dark', (tester) async {
    await pumpDesign(
      tester,
      const DesignGallery(),
      size: _tall(phone),
      scaffold: false,
    );
    Brightness brightness() =>
        Theme.of(tester.element(find.text('Palette'))).brightness;
    expect(brightness(), Brightness.light);
    await tester.tap(find.text('Dark'));
    await tester.pumpAndSettle();
    expect(brightness(), Brightness.dark);
    expect(tester.takeException(), isNull);
  });

  testWidgets('the gallery asks for its sheets and its dialog — they are '
      "the app's routes — and without anyone to ask, the buttons are off", (
    tester,
  ) async {
    final asked = <String>[];
    await pumpDesign(
      tester,
      DesignGallery(
        onOpenSheet: () => asked.add('sheet'),
        onOpenPicker: () => asked.add('picker'),
        onOpenDialog: () => asked.add('dialog'),
      ),
      size: _tall(phone),
      scaffold: false,
    );
    for (final label in [
      'Open a sheet route',
      'Open a picker route',
      'Open a dialog route',
    ]) {
      await tester.tap(find.text(label));
      await tester.pump();
    }
    expect(asked, ['sheet', 'picker', 'dialog']);
    // Nothing opened in the gallery's own navigator.
    expect(find.byType(AppSheetSurface), findsNothing);
    expect(find.byType(AlertDialog), findsNothing);

    await pumpDesign(
      tester,
      const DesignGallery(),
      size: _tall(phone),
      scaffold: false,
    );
    for (final label in [
      'Open a sheet route',
      'Open a picker route',
      'Open a dialog route',
    ]) {
      final button = find.ancestor(
        of: find.text(label),
        matching: find.byWidgetPredicate(
          (widget) => widget is ButtonStyleButton,
        ),
      );
      expect(tester.widget<ButtonStyleButton>(button).enabled, isFalse);
    }
  });

  testWidgets('the window previews are live: maximize drops the site\'s '
      'masthead, a tab closes, the sidebar collapses', (tester) async {
    await pumpDesign(
      tester,
      const DesignGallery(),
      size: _tall(desktop),
      scaffold: false,
    );
    await tester.pumpAndSettle();
    // Four previews; the fourth is maximized, without the masthead. Then
    // the row's: three windows, two of three (the third out of sight), and
    // one of two on a phone.
    expect(find.byType(AppWindow), findsNWidgets(4 + 3 + 2 + 1));
    expect(find.byType(AppMasthead), findsNWidgets(3));
    await tester.tap(find.byTooltip('Maximize').first);
    await tester.pumpAndSettle();
    expect(find.byType(AppMasthead), findsNWidgets(2));
    expect(find.byTooltip('Restore'), findsNWidgets(2));

    final tabs = find.byType(AppTabStrip);
    final before = tester.widget<AppTabStrip>(tabs.last).tabs.length;
    await tester.tap(
      find.descendant(
        of: tabs.last,
        matching: find.byTooltip('Close tab (⌘W)'),
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.widget<AppTabStrip>(tabs.last).tabs, hasLength(before - 1));

    await tester.tap(find.byTooltip('Collapse the sidebar').first);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });
}
