import 'package:docs_example/design/design.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'harness.dart';

/// `AppTableSection`, `AppTableRow`, `AppTableNote`: a table of a database,
/// row by row — the demo's Tables page.
void main() {
  Widget table({List<Widget>? rows, String? empty}) => AppTableSection(
    name: 'checklist_items',
    count: 1204,
    badges: const [AppStamp('composite key', tone: AppTone.accent)],
    sentence: 'The items of the checklists.',
    features: const [
      ('A composite key · R2', 'Keyed on (checklist_id, position).'),
    ],
    actions: [
      OutlinedButton(onPressed: () {}, child: const Text('Add an item')),
    ],
    rows:
        rows ??
        const [
          AppTableRow(
            title: 'Passport',
            status: AppStatusChip(
              kind: AppStatusKind.synced,
              label: 'Synced',
              dense: true,
            ),
            meta: [Text('updated 14:02:07')],
          ),
          AppTableRow(
            title: 'Charger',
            depth: 1,
            deleted: true,
            meta: [Text('updated 14:02:08')],
            notes: [
              AppTableNote(
                label: 'The server',
                tone: AppTone.negative,
                child: Text('The server could not be asked.'),
              ),
            ],
          ),
        ],
    empty: empty,
  );

  testWidgets('the head says the table, its count, its badges, what it is and '
      'what each of its features is; its buttons are under it', (tester) async {
    await pumpDesign(tester, table(), scroll: true);

    expect(find.textContaining('checklist_items'), findsOneWidget);
    expect(find.textContaining('1,204', findRichText: true), findsOneWidget);
    expect(find.text('COMPOSITE KEY'), findsOneWidget);
    expect(find.text('The items of the checklists.'), findsOneWidget);
    expect(
      find.textContaining(
        'Keyed on (checklist_id, position).',
        findRichText: true,
      ),
      findsOneWidget,
    );
    expect(find.text('Add an item'), findsOneWidget);
    expect(find.bySemanticsLabel(RegExp('checklist_items')), findsWidgets);
  });

  testWidgets('a child row hangs under its parent; a deleted row is struck '
      'through; a note says what it is in capitals, with a bar in its tone', (
    tester,
  ) async {
    await pumpDesign(tester, table(), scroll: true);

    final parent = tester.getTopLeft(find.text('Passport')).dx;
    final child = tester.getTopLeft(find.text('Charger')).dx;
    expect(child - parent, AppTokens.spaceLg);
    final struck = tester.widget<Text>(find.text('Charger'));
    expect(struck.style?.decoration, TextDecoration.lineThrough);
    expect(find.text('THE SERVER'), findsOneWidget);
    final note = tester.widget<Container>(
      find
          .ancestor(
            of: find.text('THE SERVER'),
            matching: find.byType(Container),
          )
          .first,
    );
    final colors = AppColors.of(tester.element(find.text('THE SERVER')));
    final border =
        (note.decoration! as BoxDecoration).border! as BorderDirectional;
    expect(border.start.color, colors.text(AppTone.negative));
    expect(border.start.width, 4);
  });

  testWidgets('a table without rows says so', (tester) async {
    await pumpDesign(
      tester,
      table(rows: const [], empty: 'No item on this device yet.'),
      scroll: true,
    );

    expect(find.text('No item on this device yet.'), findsOneWidget);
    expect(find.byType(AppTableRow), findsNothing);
  });

  for (final brightness in Brightness.values) {
    testWidgets('at 320 wide with text at 1.5×, in ${brightness.name}, a long '
        'chip takes at most half the line and nothing overflows', (
      tester,
    ) async {
      await pumpDesign(
        tester,
        table(
          rows: const [
            AppTableRow(
              title: 'A title long enough to wrap onto a second line here',
              status: AppStatusChip(
                kind: AppStatusKind.conflict,
                label: 'Conflict — needs your decision',
                dense: true,
              ),
              meta: [
                Text('updated 14:02:07'),
                AppStamp('this device', tone: AppTone.info),
              ],
            ),
          ],
        ),
        size: narrowPhone,
        textScale: 1.5,
        brightness: brightness,
        scroll: true,
      );

      expect(tester.takeException(), isNull);
      final row = tester.getSize(find.byType(AppTableRow)).width;
      final chip = tester.getSize(find.byType(AppStatusChip)).width;
      expect(chip, lessThanOrEqualTo(row / 2));
    });
  }
}
