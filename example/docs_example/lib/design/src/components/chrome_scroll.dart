import 'package:docs_example/design/src/tokens.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

/// A sideways scroll view for the window's chrome — the tab strip, the
/// pills of the title bar: no scrollbar and no overscroll glow, a vertical
/// mouse wheel scrolls it sideways (as a browser's tab strip does), and a
/// fade into [color] marks each side that has more to show.
///
/// The chrome's own part; `design.dart` does not export it.
class ChromeScroll extends StatefulWidget {
  const new({
    super.key,
    required this.color,
    required this.child,
    this.controller,
    this.padding,
    this.fit = StackFit.loose,
    this.fadeBottom = 0,
    this.fadeKey,
  });

  /// How wide a fade is: what a revealed item keeps clear of.
  static const double fadeWidth = AppTokens.spaceXl;

  /// The background the content fades into.
  final Color color;
  final Widget child;

  /// For a caller that scrolls it itself; one of its own otherwise.
  final ScrollController? controller;
  final EdgeInsetsGeometry? padding;

  /// [StackFit.expand] fills the space given; [StackFit.loose] takes what
  /// the content needs, up to that.
  final StackFit fit;

  /// Keeps the fades off the bottom edge: the tab strip's rule.
  final double fadeBottom;

  /// Keys the fades as `<fadeKey>-fade-start` and `<fadeKey>-fade-end`.
  final String? fadeKey;

  @override
  State<ChromeScroll> createState() => _ChromeScrollState();
}

class _ChromeScrollState extends State<ChromeScroll> {
  ScrollController? _own;
  bool _start = false;
  bool _end = false;

  ScrollController get _controller =>
      widget.controller ?? (_own ??= ScrollController());

  @override
  void initState() {
    super.initState();
    _controller.addListener(_update);
    WidgetsBinding.instance.addPostFrameCallback((_) => _update());
  }

  @override
  void didUpdateWidget(ChromeScroll oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      (oldWidget.controller ?? _own)?.removeListener(_update);
      _controller.addListener(_update);
    }
  }

  @override
  void dispose() {
    _controller.removeListener(_update);
    _own?.dispose();
    super.dispose();
  }

  void _update() {
    if (!mounted || !_controller.hasClients) return;
    final position = _controller.position;
    if (!position.hasContentDimensions) return;
    final start = position.pixels > position.minScrollExtent + 0.5;
    final end = position.pixels < position.maxScrollExtent - 0.5;
    if (start != _start || end != _end) {
      setState(() {
        _start = start;
        _end = end;
      });
    }
  }

  void _onPointerSignal(PointerSignalEvent event) {
    if (event is! PointerScrollEvent || !_controller.hasClients) return;
    final delta = event.scrollDelta;
    if (delta.dx != 0 || delta.dy == 0) return;
    final position = _controller.position;
    if (position.maxScrollExtent <= position.minScrollExtent) return;
    GestureBinding.instance.pointerSignalResolver.register(event, (event) {
      position.pointerScroll((event as PointerScrollEvent).scrollDelta.dy);
    });
  }

  Widget _fade({required bool start}) {
    final key = widget.fadeKey;
    return PositionedDirectional(
      start: start ? 0 : null,
      end: start ? null : 0,
      top: 0,
      bottom: widget.fadeBottom,
      width: ChromeScroll.fadeWidth,
      child: IgnorePointer(
        child: DecoratedBox(
          key: key == null
              ? null
              : ValueKey<String>('$key-fade-${start ? 'start' : 'end'}'),
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: start
                  ? AlignmentDirectional.centerStart
                  : AlignmentDirectional.centerEnd,
              end: start
                  ? AlignmentDirectional.centerEnd
                  : AlignmentDirectional.centerStart,
              colors: [widget.color, widget.color.withValues(alpha: 0)],
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) =>
      NotificationListener<ScrollMetricsNotification>(
        onNotification: (_) {
          _update();
          return false;
        },
        child: Stack(
          fit: widget.fit,
          children: [
            Listener(
              onPointerSignal: _onPointerSignal,
              child: ScrollConfiguration(
                behavior: ScrollConfiguration.of(context)
                    .copyWith(scrollbars: false, overscroll: false),
                child: SingleChildScrollView(
                  controller: _controller,
                  scrollDirection: Axis.horizontal,
                  padding: widget.padding,
                  child: widget.child,
                ),
              ),
            ),
            if (_start) _fade(start: true),
            if (_end) _fade(start: false),
          ],
        ),
      );
}
