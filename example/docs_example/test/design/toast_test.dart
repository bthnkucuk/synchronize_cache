import 'package:docs_example/design/design.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import 'harness.dart';

Widget _button(void Function(BuildContext context) onPressed) => Builder(
  builder: (context) => Center(
    child: FilledButton(
      onPressed: () => onPressed(context),
      child: const Text('Show'),
    ),
  ),
);

/// Lets every toast time out and every zentoast timer run.
Future<void> _finish(WidgetTester tester) async {
  for (var i = 0; i < 12; i++) {
    await tester.pump(const Duration(seconds: 2));
  }
  await tester.pumpAndSettle();
}

/// Shows the toast and lets its entrance finish: zentoast holds a new
/// toast invisible, and deaf to taps, for its first 300 ms.
Future<void> _show(WidgetTester tester) async {
  await tester.tap(find.text('Show'));
  for (var i = 0; i < 6; i++) {
    await tester.pump(const Duration(milliseconds: 250));
  }
}

void main() {
  for (final kind in AppToastKind.values) {
    testWidgets('a ${kind.name} toast shows its message, detail and icon', (
      tester,
    ) async {
      await pumpDesign(
        tester,
        _button(
          (context) => AppToast.show(
            context,
            'Synced',
            kind: kind,
            detail: '3 sent, 2 received',
          ),
        ),
      );
      await _show(tester);
      expect(find.text('Synced'), findsOneWidget);
      expect(find.text('3 sent, 2 received'), findsOneWidget);
      expect(tester.widget<AppToastCard>(find.byType(AppToastCard)).kind, kind);
      expect(
        find.descendant(
          of: find.byType(AppToastCard),
          matching: find.byIcon(kind.icon),
        ),
        findsOneWidget,
      );
      await _finish(tester);
      expect(find.byType(AppToastCard), findsNothing);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('the close button dismisses a toast before its time', (
    tester,
  ) async {
    await pumpDesign(
      tester,
      _button((context) => AppToast.show(context, 'Log cleared')),
    );
    await _show(tester);
    await tester.tap(
      find.descendant(
        of: find.byType(AppToastCard),
        matching: find.byIcon(LucideIcons.x),
      ),
    );
    await tester.pump(const Duration(milliseconds: 800));
    await tester.pump(const Duration(milliseconds: 800));
    expect(find.text('Log cleared'), findsNothing);
    await _finish(tester);
  });

  // QA round 6's tree check (A11Y-3): the ×'s node, `excludeSemantics` over
  // its ink well, had neither its tap nor its focus — a screen reader's
  // activation did nothing.
  testWidgets('the close button is one node: a button called Close, with '
      'its tap and its focus; a screen reader\'s tap dismisses the toast', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    await pumpDesign(
      tester,
      _button((context) => AppToast.show(context, 'Log cleared')),
    );
    await _show(tester);
    final close = find.descendant(
      of: find.byType(AppToastCard),
      matching: find.byIcon(LucideIcons.x),
    );
    expect(
      tester.getSemantics(close),
      matchesSemantics(
        label: 'Close',
        isButton: true,
        hasTapAction: true,
        hasFocusAction: true,
        isFocusable: true,
      ),
    );
    tester.semantics.tap(find.semantics.byLabel('Close'));
    await tester.pump(const Duration(milliseconds: 800));
    await tester.pump(const Duration(milliseconds: 800));
    expect(find.text('Log cleared'), findsNothing);
    await _finish(tester);
    semantics.dispose();
  });

  testWidgets('a toast leaves by itself after its duration', (tester) async {
    await pumpDesign(
      tester,
      _button((context) => AppToast.show(context, 'Log cleared')),
    );
    await _show(tester);
    expect(find.text('Log cleared'), findsOneWidget);
    await tester.pump(AppToastLayer.duration);
    await tester.pump(const Duration(seconds: 1));
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('Log cleared'), findsNothing);
    await _finish(tester);
  });

  testWidgets('on a phone a toast drops in at the top, full width', (
    tester,
  ) async {
    await pumpDesign(
      tester,
      _button(
        (context) =>
            AppToast.show(context, 'Deleted here', kind: AppToastKind.warning),
      ),
      size: phone,
    );
    await _show(tester);
    final rect = tester.getRect(find.byType(AppToastCard));
    expect(rect.top, lessThan(phone.height / 4));
    // zentoast's spring may still be a hair over 1 in scale.
    expect(rect.width, closeTo(phone.width - 2 * AppTokens.spaceSm, 1));
    await _finish(tester);
  });

  testWidgets('on a desktop toasts stack in the bottom-right corner', (
    tester,
  ) async {
    await pumpDesign(
      tester,
      _button(
        (context) => AppToast.show(
          context,
          'Sync failed',
          kind: AppToastKind.error,
          detail: 'Your changes are still queued.',
        ),
      ),
      size: desktop,
    );
    await _show(tester);
    final rect = tester.getRect(find.byType(AppToastCard));
    expect(rect.width, closeTo(AppTokens.toastWidth, 1));
    expect(rect.right, closeTo(desktop.width - AppTokens.spaceLg, 1));
    expect(rect.bottom, greaterThan(desktop.height * 3 / 4));
    await _finish(tester);
  });

  testWidgets('a toast is as tall as its text, at any text scale', (
    tester,
  ) async {
    late double plain;
    late double detailed;
    Widget probe() => Builder(
      builder: (context) {
        plain = AppToastCard.heightFor(context, message: 'Synced');
        detailed = AppToastCard.heightFor(
          context,
          message: 'Synced',
          detail:
              'Three changes were sent and two received; the next '
              'automatic sync runs in thirty seconds.',
        );
        return const SizedBox();
      },
    );
    await pumpDesign(tester, probe());
    expect(plain, greaterThanOrEqualTo(AppTokens.minTarget));
    expect(detailed, greaterThan(plain));
    final normal = detailed;
    await pumpDesign(tester, probe(), textScale: 2);
    expect(detailed, greaterThan(normal));
  });

  testWidgets('without a toast layer a toast falls back to a snack bar', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light(),
        home: Scaffold(
          body: _button(
            (context) => AppToast.show(context, 'Synced', detail: '3 sent'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Show'));
    await tester.pump();
    expect(find.byType(SnackBar), findsOneWidget);
    expect(find.text('Synced — 3 sent'), findsOneWidget);
    await tester.pumpAndSettle(const Duration(seconds: 5));
  });
}
