import 'dart:io';

import 'package:docs_example/design/design.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show ScrollCacheExtent;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'harness.dart';

/// How the keyboard goes round the app (QA round 7, N47–N50): the frame's
/// regions in an order of their own, every stop scrolled into view from
/// whichever side it is on, and every stop of a lazily built scroll view
/// reached in order. Each against Flutter's defaults, which show the
/// defect.
void main() {
  /// The label of the button with the primary focus.
  String? focused() {
    final context = FocusManager.instance.primaryFocus?.context;
    if (context == null) return null;
    String? label;
    void visit(Element element) {
      if (label != null) return;
      final widget = element.widget;
      if (widget is Text) {
        label = widget.data;
        return;
      }
      element.visitChildren(visit);
    }

    (context as Element).visitChildren(visit);
    return label;
  }

  Future<void> press(WidgetTester tester, {bool back = false}) async {
    if (back) await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    if (back) await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 16));
    }
  }

  /// The labels of [count] presses from the button [from].
  Future<List<String?>> walk(
    WidgetTester tester, {
    required String from,
    required int count,
    bool back = false,
  }) async {
    Focus.of(tester.element(find.text(from))).requestFocus();
    await tester.pump();
    return [
      for (var i = 0; i < count; i++)
        await press(tester, back: back).then((_) => focused()),
    ];
  }

  Widget button(String label) =>
      TextButton(onPressed: () {}, child: Text(label));

  group('the frame\'s regions go in their order, whatever is scrolled where '
      '(N48)', () {
    /// A frame at 800×400: the masthead over the rail, the sidebar (twelve
    /// pages, the last ones below the fold), the page and the outline.
    Widget frame({required bool regions}) {
      Widget region(AppFrameRegion kind, Widget child) =>
          regions ? AppFocusRegion(region: kind, child: child) : child;
      final body = Column(
        children: [
          region(
            AppFrameRegion.masthead,
            SizedBox(height: 56, child: Row(children: [button('Search')])),
          ),
          Expanded(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                region(
                  AppFrameRegion.rail,
                  SizedBox(
                    width: 100,
                    child: Column(children: [button('Home'), button('Docs')]),
                  ),
                ),
                Expanded(
                  child: region(
                    AppFrameRegion.section,
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        SizedBox(
                          width: 240,
                          child: region(
                            AppFrameRegion.sidebar,
                            ListView(
                              children: [
                                for (var i = 1; i <= 12; i++)
                                  SizedBox(
                                    height: 40,
                                    child: button('Page $i'),
                                  ),
                              ],
                            ),
                          ),
                        ),
                        Expanded(
                          child: region(
                            AppFrameRegion.page,
                            Align(
                              alignment: Alignment.topCenter,
                              child: button('Article'),
                            ),
                          ),
                        ),
                        SizedBox(
                          width: 160,
                          child: region(
                            AppFrameRegion.outline,
                            Align(
                              alignment: Alignment.topCenter,
                              child: button('Heading'),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      );
      return regions ? AppFocusTraversal(child: body) : body;
    }

    final cycle = [
      'Home', 'Docs', //
      for (var i = 1; i <= 12; i++) 'Page $i',
      'Article', 'Heading', 'Search',
    ];

    testWidgets('Tab: masthead, rail, every page of the sidebar, the page, '
        'the outline, and round; Shift+Tab the reverse', (tester) async {
      await pumpDesign(
        tester,
        frame(regions: true),
        size: const Size(800, 400),
      );
      expect(await walk(tester, from: 'Search', count: cycle.length), cycle);
      expect(
        await walk(tester, from: 'Search', count: cycle.length, back: true),
        [...cycle.reversed.skip(1), 'Search'],
      );
    });

    testWidgets('Flutter\'s reading order over the whole frame goes another '
        'way', (tester) async {
      await pumpDesign(
        tester,
        frame(regions: false),
        size: const Size(800, 400),
      );
      expect(
        await walk(tester, from: 'Search', count: cycle.length),
        isNot(cycle),
      );
    });
  });

  group('a stop is scrolled into view from whichever side it is on, also '
      'where Tab goes round (N47, N49)', () {
    /// A scroll view 300 tall, scrolled to the middle of its 2 000 px, with
    /// a stop at its top and one at its bottom — both out of view — and a
    /// button under it. The view is a group, as the app's scroll views are
    /// in a region: Tab from the button goes round to the top stop, above
    /// the viewport; Shift+Tab back to the bottom one, below it.
    Widget column({required bool app}) {
      final body = Column(
        children: [
          SizedBox(
            height: 300,
            child: FocusTraversalGroup(
              policy: app ? AppFocusTraversal.policy : null,
              child: SingleChildScrollView(
                controller: ScrollController(initialScrollOffset: 1000),
                child: Column(
                  children: [
                    button('Top'),
                    const SizedBox(height: 2000),
                    button('Bottom'),
                  ],
                ),
              ),
            ),
          ),
          button('Outside'),
        ],
      );
      return app ? AppFocusTraversal(child: body) : body;
    }

    bool inView(WidgetTester tester, String label) {
      final view = tester.getRect(find.byType(SingleChildScrollView));
      final rect = tester.getRect(find.text(label));
      return rect.top >= view.top && rect.bottom <= view.bottom;
    }

    testWidgets('Tab onto a stop above the viewport scrolls up to it; '
        'Shift+Tab onto one below scrolls down', (tester) async {
      await pumpDesign(tester, column(app: true), size: desktop);
      expect(await walk(tester, from: 'Outside', count: 1), ['Top']);
      expect(inView(tester, 'Top'), isTrue);
      expect(await walk(tester, from: 'Outside', count: 1, back: true), [
        'Bottom',
      ]);
      expect(inView(tester, 'Bottom'), isTrue);
    });

    testWidgets('Flutter\'s own scrolls to neither', (tester) async {
      await pumpDesign(tester, column(app: false), size: desktop);
      expect(await walk(tester, from: 'Outside', count: 1), ['Top']);
      expect(inView(tester, 'Top'), isFalse);
      expect(await walk(tester, from: 'Outside', count: 1, back: true), [
        'Bottom',
      ]);
      expect(inView(tester, 'Bottom'), isFalse);
    });
  });

  group('a lazily built scroll view has all its stops, in order (N50)', () {
    /// A scroll view 400 tall of sixty 100 px items, a stop every tenth —
    /// 1 000 px apart, four times the cache extent — and a footer that is
    /// always built; a button above and below it. Without the app's
    /// traversal, the view is a group of Flutter's own, as the lazy view is
    /// one of the app's.
    Widget lazy({required bool app, double initialScrollOffset = 0}) {
      final controller = ScrollController(
        initialScrollOffset: initialScrollOffset,
      );
      Widget view(BuildContext context, ScrollCacheExtent? cacheExtent) =>
          CustomScrollView(
            controller: controller,
            scrollCacheExtent: cacheExtent,
            slivers: [
              SliverList.builder(
                itemCount: 60,
                itemBuilder: (context, index) => SizedBox(
                  height: 100,
                  child: index % 10 == 0
                      ? button('Item $index')
                      : Text('Text $index'),
                ),
              ),
              SliverToBoxAdapter(child: button('Footer')),
            ],
          );
      final body = Column(
        children: [
          button('Above'),
          SizedBox(
            height: 400,
            child: app
                ? AppLazyTraversal(controller: controller, builder: view)
                : FocusTraversalGroup(
                    child: Builder(builder: (context) => view(context, null)),
                  ),
          ),
          button('Below'),
        ],
      );
      return app ? AppFocusTraversal(child: body) : body;
    }

    const items = [
      'Item 0',
      'Item 10',
      'Item 20',
      'Item 30',
      'Item 40',
      'Item 50',
      'Footer',
    ];

    testWidgets('Tab reaches every stop, then the footer and out; '
        'Shift+Tab the reverse', (tester) async {
      await pumpDesign(tester, lazy(app: true), size: desktop);
      expect(await walk(tester, from: 'Above', count: 8), [...items, 'Below']);
      expect(await walk(tester, from: 'Below', count: 8, back: true), [
        ...items.reversed,
        'Above',
      ]);
    });

    testWidgets('coming in from outside, Tab starts at the first stop and '
        'Shift+Tab at the last, however far the view is scrolled', (
      tester,
    ) async {
      await pumpDesign(
        tester,
        lazy(app: true, initialScrollOffset: 2500),
        size: desktop,
      );
      expect(await walk(tester, from: 'Above', count: 2), [
        'Item 0',
        'Item 10',
      ]);
      await tester.drag(find.byType(CustomScrollView), const Offset(0, 5000));
      await tester.pumpAndSettle();
      expect(await walk(tester, from: 'Below', count: 2, back: true), [
        'Footer',
        'Item 50',
      ]);
    });

    testWidgets('presses made while a stop is looked for are all made', (
      tester,
    ) async {
      await pumpDesign(tester, lazy(app: true), size: desktop);
      Focus.of(tester.element(find.text('Item 0'))).requestFocus();
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      for (var i = 0; i < 20; i++) {
        await tester.pump(const Duration(milliseconds: 16));
      }
      expect(focused(), 'Item 30');
    });

    testWidgets('Flutter\'s own jumps from the first stop to the footer', (
      tester,
    ) async {
      await pumpDesign(tester, lazy(app: false), size: desktop);
      expect(await walk(tester, from: 'Above', count: 2), ['Item 0', 'Footer']);
    });
  });

  group('a press with nowhere else to go keeps the key (N51)', () {
    /// A closed loop with one stop — a sheet with its "Close" — over a page
    /// with a stop of its own.
    Widget sheet({required bool app}) {
      final body = Column(
        children: [
          button('Page'),
          FocusScope(
            node: FocusScopeNode(
              traversalEdgeBehavior: TraversalEdgeBehavior.closedLoop,
            ),
            child: button('Close'),
          ),
        ],
      );
      return app ? AppFocusTraversal(child: body) : body;
    }

    /// Whether the framework handled Tab (and Shift+Tab) on "Close" — what
    /// a browser asks before it does its own.
    Future<List<bool>> handled(WidgetTester tester) async {
      Focus.of(tester.element(find.text('Close'))).requestFocus();
      await tester.pump();
      final forward = await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
      await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      final back = await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      await tester.pump();
      return [forward, back];
    }

    testWidgets('Tab and Shift+Tab on a sheet\'s only stop are handled, and '
        'the focus stays on it', (tester) async {
      await pumpDesign(tester, sheet(app: true), size: desktop);
      expect(await handled(tester), [true, true]);
      expect(focused(), 'Close');
    });

    testWidgets('Flutter\'s own leaves the key to the browser', (tester) async {
      await pumpDesign(tester, sheet(app: false), size: desktop);
      expect(await handled(tester), [false, false]);
      expect(focused(), 'Close');
    });
  });

  test('every traversal group of lib is the design\'s — an `AppFocusRegion` '
      'or an `AppLazyTraversal`, with the app\'s policy: a group with '
      'Flutter\'s default policy scrolls its stops the default way', () {
    final found = <String>[];
    for (final file in Directory('lib').listSync(recursive: true)) {
      if (file is! File || !file.path.endsWith('.dart')) continue;
      final path = file.path.replaceAll(r'\', '/');
      if (path.endsWith('design/src/focus_traversal.dart') ||
          path.endsWith('design/src/lazy_traversal.dart')) {
        continue;
      }
      final source = file
          .readAsLinesSync()
          .map((line) => line.trimLeft().startsWith('//') ? '' : line)
          .join('\n');
      for (final group in RegExp(
        r'(?<![A-Za-z_.])FocusTraversalGroup\(',
      ).allMatches(source)) {
        final line = '\n'.allMatches(source.substring(0, group.start)).length;
        found.add('$path:${line + 1}');
      }
    }
    expect(found, isEmpty);
  });
}
