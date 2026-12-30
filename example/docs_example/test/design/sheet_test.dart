import 'package:docs_example/design/design.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';
import 'package:stupid_simple_sheet/stupid_simple_sheet.dart';

import 'harness.dart';

/// A navigator driven by pages, the way the router drives the app's: a
/// parent page with an "Open" button, and — once it is tapped — a sheet
/// page over it, until the navigator reports the sheet removed.
class _Host extends StatefulWidget {
  const new({
    required this.sheet,
    this.dismissible = true,
    this.content,
    this.onRemoved,
  });

  /// The sheet's content.
  final WidgetBuilder sheet;

  final bool dismissible;

  /// When given, the sheet is open from the start and shows this text,
  /// following its changes — a router rebuilding the page.
  final ValueNotifier<String>? content;

  final ValueChanged<Page<Object?>>? onRemoved;

  @override
  State<_Host> createState() => _HostState();
}

class _HostState extends State<_Host> {
  late bool _open = widget.content != null;

  @override
  Widget build(BuildContext context) {
    final content = widget.content;
    Widget navigator(String? text) => Navigator(
      pages: [
        MaterialPage<void>(
          key: const ValueKey('parent'),
          child: Scaffold(
            body: Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Text('Parent'),
                  FilledButton(
                    onPressed: () => setState(() => _open = true),
                    child: const Text('Open'),
                  ),
                ],
              ),
            ),
          ),
        ),
        if (_open)
          AppSheet.page<Object?>(
            key: const ValueKey('sheet'),
            dismissible: widget.dismissible,
            child: text == null ? Builder(builder: widget.sheet) : Text(text),
          ),
      ],
      onDidRemovePage: (page) {
        widget.onRemoved?.call(page);
        setState(() => _open = false);
      },
    );
    if (content == null) return navigator(null);
    return ValueListenableBuilder(
      valueListenable: content,
      builder: (context, text, _) => navigator(text),
    );
  }
}

Future<void> _open(WidgetTester tester) async {
  await tester.tap(find.text('Open'));
  await tester.pumpAndSettle();
}

void main() {
  for (final reducedMotion in [true, false]) {
    final motion = reducedMotion ? 'reduced motion' : 'full motion';
    testWidgets('a sheet page opens its content with a drag handle, and a '
        'barrier tap closes it ($motion)', (tester) async {
      final removed = <Page<Object?>>[];
      await pumpDesign(
        tester,
        _Host(
          sheet: (_) => const Text('Sheet content'),
          onRemoved: removed.add,
        ),
        reducedMotion: reducedMotion,
      );
      await _open(tester);
      expect(find.text('Sheet content'), findsOneWidget);
      final surface = tester.widget<AppSheetSurface>(
        find.byType(AppSheetSurface),
      );
      expect(surface.showHandle, isTrue);
      expect(surface.floating, isFalse);

      await tester.tapAt(const Offset(20, 20));
      await tester.pumpAndSettle();
      expect(find.text('Sheet content'), findsNothing);
      expect(removed.single.key, const ValueKey('sheet'));
    });
  }

  testWidgets('a sheet that is not dismissible stays on a barrier tap and '
      'on back', (tester) async {
    await pumpDesign(
      tester,
      _Host(
        dismissible: false,
        sheet: (context) => FilledButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Done'),
        ),
      ),
    );
    await _open(tester);
    await tester.tapAt(const Offset(20, 20));
    await tester.pumpAndSettle();
    expect(find.text('Done'), findsOneWidget);
    // Back: what the router asks the navigator for.
    await tester.state<NavigatorState>(find.byType(Navigator).last).maybePop();
    await tester.pumpAndSettle();
    expect(find.text('Done'), findsOneWidget);

    await tester.tap(find.text('Done'));
    await tester.pumpAndSettle();
    expect(find.text('Done'), findsNothing);
  });

  testWidgets('the sheet route completes with what the sheet pops with — '
      "a picker's pick", (tester) async {
    await pumpDesign(
      tester,
      _Host(
        sheet: (context) => FilledButton(
          onPressed: () => Navigator.pop(context, 'newest'),
          child: const Text('Pick'),
        ),
      ),
    );
    await _open(tester);
    Object? result;
    final route = ModalRoute.of(tester.element(find.text('Pick')))!;
    route.popped.then((value) => result = value).ignore();
    await tester.tap(find.text('Pick'));
    await tester.pumpAndSettle();
    expect(result, 'newest');
  });

  testWidgets('content taller than the sheet scrolls inside it', (
    tester,
  ) async {
    await pumpDesign(
      tester,
      _Host(
        sheet: (_) => Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [for (var i = 0; i < 60; i++) Text('Row $i')],
        ),
      ),
    );
    await _open(tester);
    expect(tester.takeException(), isNull);
    final sheet = tester.getRect(find.byType(AppSheetSurface));
    expect(sheet.top, greaterThanOrEqualTo(AppTokens.spaceXl));
    expect(tester.getRect(find.text('Row 59')).top, greaterThan(phone.height));

    await tester.dragUntilVisible(
      find.text('Row 59'),
      find.descendant(
        of: find.byType(AppSheetSurface),
        matching: find.byType(SingleChildScrollView),
      ),
      const Offset(0, -300),
    );
    await tester.pumpAndSettle();
    expect(find.text('Row 59').hitTestable(), findsOneWidget);
    expect(find.text('Row 0'), findsOneWidget);
  });

  testWidgets('on a wide window the sheet floats, centered, at most '
      '${AppTokens.sheetMaxWidth.toInt()} wide', (tester) async {
    await pumpDesign(
      tester,
      _Host(sheet: (_) => const Text('Wide')),
      size: desktop,
    );
    await _open(tester);
    final surface = tester.widget<AppSheetSurface>(
      find.byType(AppSheetSurface),
    );
    expect(surface.floating, isTrue);
    final rect = tester.getRect(find.byType(AppSheetSurface));
    expect(rect.width, AppTokens.sheetMaxWidth);
    expect(rect.center.dx, closeTo(desktop.width / 2, 0.5));
    expect(desktop.height - rect.bottom, AppTokens.spaceLg);
  });

  testWidgets('page() makes a stupid_simple_sheet route that shows the page', (
    tester,
  ) async {
    late Route<void> route;
    await pumpDesign(
      tester,
      Builder(
        builder: (context) {
          route = AppSheet.page<void>(
            key: const ValueKey('sheet'),
            child: const Text('Edit todo'),
            restorationId: 'edit',
          ).createRoute(context);
          return const SizedBox();
        },
      ),
    );
    expect(route, isA<StupidSimpleSheetRoute<void>>());
    expect(route, isA<AppSheetRoute<void>>());
    expect(route.settings, isA<AppSheetPage<void>>());
    expect((route.settings as Page<void>).restorationId, 'edit');
    expect((route as AppSheetRoute<void>).opaque, isFalse);
  });

  testWidgets('a sheet page opens over its parent, follows a rebuilt page and '
      'reports its removal', (tester) async {
    final content = ValueNotifier('Edit todo');
    addTearDown(content.dispose);
    final removed = <Page<Object?>>[];
    await pumpDesign(
      tester,
      _Host(
        sheet: (_) => const SizedBox(),
        content: content,
        onRemoved: removed.add,
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Edit todo'), findsOneWidget);
    expect(find.text('Parent'), findsOneWidget);

    content.value = 'Edit todo, again';
    await tester.pumpAndSettle();
    expect(find.text('Edit todo, again'), findsOneWidget);

    await tester.tapAt(const Offset(20, 20));
    await tester.pumpAndSettle();
    expect(removed.single.key, const ValueKey('sheet'));
    expect(find.text('Edit todo, again'), findsNothing);
    expect(find.text('Parent'), findsOneWidget);
  });

  testWidgets('a sheet layout keeps its actions in view and closes with its '
      'close button', (tester) async {
    await pumpDesign(
      tester,
      _Host(
        sheet: (_) => AppSheetLayout(
          title: 'Edit todo',
          subtitle: '/app/todos/7f3a/edit',
          body: Column(
            children: [for (var i = 0; i < 40; i++) Text('Field $i')],
          ),
          actions: [FilledButton(onPressed: () {}, child: const Text('Save'))],
        ),
      ),
    );
    await _open(tester);
    expect(tester.takeException(), isNull);
    expect(tester.getRect(find.text('Save')).bottom, lessThan(phone.height));
    expect(find.text('Save').hitTestable(), findsOneWidget);

    await tester.tap(find.byIcon(LucideIcons.x));
    await tester.pumpAndSettle();
    expect(find.text('Edit todo'), findsNothing);
  });

  testWidgets('a sheet takes the width its navigator is given, not the '
      'screen\'s: in a column narrower than the screen it is as wide as the '
      'column holds, centered in it', (tester) async {
    // A desktop screen, and a navigator in a column capped at 880 — as the
    // site's shell once capped a section while another was on screen.
    await pumpDesign(
      tester,
      Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 880),
          child: _Host(sheet: (_) => const Text('Sheet content')),
        ),
      ),
      size: desktop,
    );
    await _open(tester);

    expect(tester.takeException(), isNull);
    final column = tester.getRect(find.byType(Navigator).last);
    final surface = tester.getRect(find.byType(AppSheetSurface));
    expect(column.width, 880);
    // Centered by the screen's 1440 it would be 32 wide; it is the
    // column's.
    expect(surface.width, AppTokens.sheetMaxWidth);
    expect(
      surface.left - column.left,
      moreOrLessEquals(column.right - surface.right),
    );
    expect(
      tester.widget<AppSheetSurface>(find.byType(AppSheetSurface)).floating,
      isTrue,
    );
  });

  testWidgets('a column narrower than a tablet gets the phone\'s edge to '
      'edge sheet, whatever the screen', (tester) async {
    await pumpDesign(
      tester,
      Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 480),
          child: _Host(sheet: (_) => const Text('Sheet content')),
        ),
      ),
      size: desktop,
    );
    await _open(tester);

    expect(tester.takeException(), isNull);
    expect(tester.getRect(find.byType(AppSheetSurface)).width, 480);
    expect(
      tester.widget<AppSheetSurface>(find.byType(AppSheetSurface)).floating,
      isFalse,
    );
  });
}
