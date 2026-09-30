import 'package:docs_example/design/design.dart';
import 'package:docs_example/features/docs/model/doc_page.dart';
import 'package:docs_example/features/docs/model/docs_manifest.dart';
import 'package:docs_example/features/docs/views/docs_page_view.dart';
import 'package:docs_example/features/docs/widgets/docs_sidebar.dart';
import 'package:docs_example/features/docs/widgets/docs_toc.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers/docs_bundle.dart';
import '../helpers/test_app.dart';
import '../helpers/web_a11y.dart';

/// QA round 7 (N46–N50): the keyboard's walk of a docs page at the heights
/// of a browser's window. `tab_stops_test` lays the tall pages out whole —
/// every stop built and on screen — and so saw none of this: at 900 px Tab
/// never reached the masthead, the rail or most of the sidebar (N48), a
/// press moved the focus to a stop nobody could see (N47, N49), and the
/// article's stops were the few its lazy list had built (N50).
///
/// From a fresh load, forward and backward, with the accessibility tree on
/// ([WebA11y]): every press moves Flutter's focus to a stop whose element
/// has the browser's focus and which is inside the viewport — the window's
/// and every scroll view's around it; one cycle visits each region of the
/// frame once, in the frame's order — masthead, rail, sidebar, page,
/// outline — and reaches every page of the sidebar, every stop of the
/// article and every entry of the outline; backward is the same cycle in
/// reverse.
void main() {
  late DocsTestBundle bundle;
  setUpAll(() => bundle = DocsTestBundle.load());

  const slug = 'quick-start';

  /// The region of the frame [focus] is in, by the widgets around it.
  String regionOf(FocusNode focus) {
    final context = focus.context!;
    bool under<T extends Widget>() =>
        context.findAncestorWidgetOfExactType<T>() != null;
    if (under<AppMasthead>()) return 'masthead';
    if (under<AppNavRail>()) return 'rail';
    if (under<DocsSidebar>()) return 'sidebar';
    if (under<DocsToc>()) return 'outline';
    if (under<DocArticle>()) return 'page';
    return 'elsewhere';
  }

  /// Where [focus] is along the content of the vertical scroll view it is
  /// in — the same place however far that is scrolled, and whether its
  /// widget was built again on the way — or on the window, outside one.
  double along(FocusNode focus) {
    final top = focus.rect.top;
    final scrollable = Scrollable.maybeOf(focus.context!, axis: Axis.vertical);
    if (scrollable == null) return top;
    final box = scrollable.context.findRenderObject()! as RenderBox;
    return top - box.localToGlobal(Offset.zero).dy + scrollable.position.pixels;
  }

  /// Where [focus] is not seen: outside the window, or outside a scroll view
  /// it is in; `null` when it is inside all of them.
  String? unseen(WidgetTester tester, FocusNode focus) {
    final rect = focus.rect;
    var clip = Offset.zero & tester.view.physicalSize;
    focus.context!.visitAncestorElements((element) {
      if (element.widget is Scrollable) {
        final box = element.findRenderObject()! as RenderBox;
        clip = clip.intersect(box.localToGlobal(Offset.zero) & box.size);
      }
      return true;
    });
    const slack = 0.5;
    final inside =
        rect.left >= clip.left - slack &&
        rect.top >= clip.top - slack &&
        rect.right <= clip.right + slack &&
        rect.bottom <= clip.bottom + slack;
    return inside ? null : 'at $rect, outside $clip';
  }

  /// Presses Tab — Shift+Tab when not [forward] — until the walk comes
  /// round to the stop it started at. Returns the stops, each its region,
  /// its name and where it is, and adds to [problems] every press that did
  /// not land on a stop the browser's focus is on, inside the viewport.
  Future<List<_Stop>> walk(
    WidgetTester tester,
    WebA11y web, {
    required bool forward,
    required List<String> problems,
  }) async {
    final stops = <_Stop>[];
    var last = FocusManager.instance.primaryFocus;
    for (var press = 1; press <= 300; press++) {
      if (!forward) await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      if (!forward) await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      await web.settle(frames: 4, step: WebA11y.frame);
      final focus = FocusManager.instance.primaryFocus;
      if (focus == null || focus == last || focus.context == null) {
        problems.add('press $press: the focus did not move ($focus)');
        continue;
      }
      last = focus;
      final node = WebA11y.nodeOfFocus(focus);
      final data = node?.getSemanticsData();
      // A card's node reads its name, then what it shows: the name is the
      // first line.
      final name = data == null
          ? '${focus.context?.widget.runtimeType}'
          : (data.label.isNotEmpty ? data.label : data.tooltip).split('\n')[0];
      final stop = _Stop(regionOf(focus), name, along(focus));
      if (stops.isNotEmpty && stops.contains(stop)) {
        if (stop != stops.first) {
          problems.add(
            'press $press: came round to $stop, not to where it began',
          );
        }
        return stops;
      }
      stops.add(stop);
      final what = 'press $press: $stop';
      if (focus is FocusScopeNode) problems.add('$what — a scope');
      if (node == null || web.domFocus != node.id) {
        problems.add(
          '$what — the browser\'s focus is on '
          '${web.domFocusLabel ?? web.domFocus ?? 'the body'}',
        );
      }
      final where = unseen(tester, focus);
      if (where != null) problems.add('$what — not seen: $where');
    }
    problems.add('Tab never came round in 300 presses');
    return stops;
  }

  /// [stops]' regions, one entry per run of stops in the same region.
  List<String> regions(List<_Stop> stops) => [
    for (final (index, stop) in stops.indexed)
      if (index == 0 || stops[index - 1].region != stop.region) stop.region,
  ];

  /// [cycle] turned to start at [first].
  List<T> from<T>(T first, List<T> cycle) {
    final at = cycle.indexOf(first);
    if (at < 0) return cycle;
    return [...cycle.sublist(at), ...cycle.sublist(0, at)];
  }

  /// Whether [a] is the cycle [b], turned.
  bool sameCycle<T>(List<T> a, List<T> b) {
    if (a.length != b.length) return false;
    for (var shift = 0; shift < b.length; shift++) {
      var same = true;
      for (var i = 0; i < a.length && same; i++) {
        same = a[i] == b[(i + shift) % b.length];
      }
      if (same) return true;
    }
    return a.isEmpty;
  }

  List<String> names(List<_Stop> stops, String region) => [
    for (final stop in stops)
      if (stop.region == region) stop.name,
  ];

  // A desktop's window at two heights — the sidebar and the outline fit, or
  // their last entries are below the fold — and a tablet's, where the page
  // is the text alone with its outline folded over it: a stop in the
  // article's head, which is always built.
  for (final size in const [
    Size(1440, 1200),
    Size(1440, 900),
    Size(900, 900),
  ]) {
    final columns = size.width >= AppTokens.wideBreakpoint;
    final order = columns
        ? ['masthead', 'rail', 'sidebar', 'page', 'outline']
        : ['masthead', 'rail', 'page'];
    testWidgets(
      'at ${size.width.round()}×${size.height.round()}, Tab and Shift+Tab '
      'from a fresh load of /docs/$slug: every press lands on a stop the '
      'browser focuses and the reader sees; one cycle visits ${order.join(', ')} '
      'once each, in that order, reaching every stop; backward is its reverse',
      (tester) async {
        final source = await bundle.loadString('assets/docs/$slug.md');
        final page = DocPage.parse(slug, source);
        final fences = RegExp(
          r'^\s*```',
          multiLine: true,
        ).allMatches(page.markdown).length;

        late DocsManifest manifest;
        Future<(List<_Stop>, List<String>)> walkFrom({
          required bool forward,
        }) async {
          final web = WebA11y(tester);
          final app = TestApp(bundle: bundle);
          await app.pump(tester, location: '/docs/$slug');
          tester.view.physicalSize = size;
          await app.settle(tester);
          await web.settle(frames: 10, step: WebA11y.frame);
          manifest = app.docs.loaded.value!;
          final problems = <String>[];
          final stops = await walk(
            tester,
            web,
            forward: forward,
            problems: problems,
          );
          expect(tester.takeException(), isNull);
          await app.close(tester);
          web.dispose();
          return (stops, problems);
        }

        final (forward, forwardProblems) = await walkFrom(forward: true);
        final (backward, backwardProblems) = await walkFrom(forward: false);
        final pages = [
          for (final row in manifest.rows)
            if (row case DocsPageRow(:final page)) page.label,
        ];
        String show(List<_Stop> stops) =>
            [for (final (index, stop) in stops.indexed) '${index + 1}. $stop']
                .join('\n');

        expect(
          forwardProblems,
          isEmpty,
          reason:
              'Tab:\n${forwardProblems.join('\n')}\n\nthe stops:\n'
              '${show(forward)}',
        );
        expect(
          backwardProblems,
          isEmpty,
          reason:
              'Shift+Tab:\n${backwardProblems.join('\n')}\n\nthe stops:\n'
              '${show(backward)}',
        );
        expect(
          from('masthead', regions(forward)),
          order,
          reason: 'Tab:\n${show(forward)}',
        );
        expect(from('masthead', regions(backward)), [
          'masthead',
          ...order.skip(1).toList().reversed,
        ], reason: 'Shift+Tab:\n${show(backward)}');
        expect(names(forward, 'masthead'), [
          startsWith('Search the docs'),
          if (!columns) 'Contents',
          startsWith('Theme'),
        ]);
        expect(names(forward, 'rail'), ['Home', 'Docs', 'App', 'Logs']);
        if (columns) {
          expect(names(forward, 'sidebar'), pages);
          expect(names(forward, 'outline'), [
            for (final heading in page.outline) heading.text,
          ]);
        }
        final article = names(forward, 'page');
        expect(
          {
            for (final name in article.toSet())
              name: article.where((each) => each == name).length,
          },
          {
            if (!columns) 'On this page': 1,
            'Link to this section': page.outline.length,
            'Copy': fences ~/ 2,
            'Next: ${manifest.after(slug)!.label}': 1,
            'This page on GitHub': 1,
          },
          reason: 'the article\'s stops:\n${article.join('\n')}',
        );
        expect(
          sameCycle(backward.reversed.toList(), forward),
          isTrue,
          reason:
              'Shift+Tab is not Tab in reverse.\nTab:\n${show(forward)}\n\n'
              'Shift+Tab:\n${show(backward)}',
        );
      },
      // A desktop browser's platform, as QA's: a desktop's vertical lists
      // keep a scroll controller of their own.
      variant: TargetPlatformVariant.only(TargetPlatform.macOS),
    );
  }
}

/// A stop of the walk: its region, its name, and where it is — along the
/// scroll view it is in, which tells two "Copy"s apart and the same one
/// built again.
@immutable
final class _Stop {
  const new(this.region, this.name, this.along);

  final String region;
  final String name;
  final double along;

  @override
  bool operator ==(Object other) =>
      other is _Stop &&
      other.region == region &&
      other.name == name &&
      (other.along - along).abs() < 1;

  @override
  int get hashCode => Object.hash(region, name);

  @override
  String toString() => '$region "$name" at ${along.round()}';
}
