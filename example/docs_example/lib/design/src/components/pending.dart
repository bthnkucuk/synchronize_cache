import 'dart:async';
import 'dart:math' as math;

import 'package:docs_example/design/src/components/status.dart';
import 'package:docs_example/design/src/tokens.dart';
import 'package:flutter/rendering.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

// Transient states — what is on its way: a list, a page, a sheet's content,
// a sync, the work a button started. DESIGN.md, "Transient states", is the
// rule; this file is its one implementation.

/// Where a transient state stands on screen.
enum _Phase {
  /// Nothing is on its way — or it was, and ended before it was shown.
  idle,

  /// On its way, and not shown: it has lasted less than
  /// [AppMotion.pendingDelay].
  waiting,

  /// On its way, and shown.
  shown,

  /// No longer on its way, and still shown: it has been on screen less than
  /// [AppMotion.pendingMinimum].
  holding,
}

/// The clock of one transient state.
///
/// A state that turns pending is shown once it has lasted
/// [AppMotion.pendingDelay], and once shown it stays at least
/// [AppMotion.pendingMinimum], however soon it ends. The widget says whether
/// its state is pending now ([pendingNow]), starts the clock in `initState`
/// ([startPending]) and follows it in `didUpdateWidget` ([followPending]);
/// the clock rebuilds it when a timer moves the phase on, and tells it
/// through [pendingShown] and [pendingGone].
mixin _PendingClock<W extends StatefulWidget> on State<W> {
  _Phase _phase = _Phase.idle;
  Timer? _delay;
  Timer? _minimum;
  bool _minimumPassed = false;

  /// Whether the state is on its way now, as the widget says.
  bool get pendingNow;

  /// Starts the clock: a state pending from the start waits for the delay,
  /// or is shown at once when there is nothing else to show.
  void startPending({required bool showAtOnce}) {
    if (!pendingNow) return;
    if (showAtOnce) {
      _show();
    } else {
      _wait();
    }
  }

  /// Follows the widget's state after it changed.
  void followPending() {
    final pending = pendingNow;
    switch (_phase) {
      case _Phase.idle:
        if (pending) _wait();
      case _Phase.waiting:
        if (!pending) {
          _delay?.cancel();
          _phase = _Phase.idle;
        }
      case _Phase.shown:
        if (!pending) _phase = _minimumPassed ? _Phase.idle : _Phase.holding;
      case _Phase.holding:
        if (pending) _phase = _Phase.shown;
    }
  }

  void _wait() {
    _phase = _Phase.waiting;
    _delay?.cancel();
    _delay = Timer(AppMotion.pendingDelay, () {
      if (!mounted || _phase != _Phase.waiting) return;
      setState(() {
        _show();
        pendingShown();
      });
    });
  }

  void _show() {
    _phase = _Phase.shown;
    _minimumPassed = false;
    _minimum?.cancel();
    _minimum = Timer(AppMotion.pendingMinimum, () {
      _minimumPassed = true;
      if (!mounted || _phase != _Phase.holding) return;
      setState(() {
        _phase = _Phase.idle;
        pendingGone();
      });
    });
  }

  /// The delay passed with the state still pending: it is shown now.
  void pendingShown() {}

  /// The minimum passed after the state ended: it is gone now.
  void pendingGone() {}

  @override
  void dispose() {
    _delay?.cancel();
    _minimum?.cancel();
    super.dispose();
  }
}

/// [value] as the reader should see it, by the rule of transient states: a
/// value that [isPending] — "Syncing", "Searching…", a running verdict — is
/// shown only once it has lasted [AppMotion.pendingDelay], and then for at
/// least [AppMotion.pendingMinimum]; meanwhile [builder] keeps getting what
/// it showed before. Any other value is shown at once — unless a pending
/// one is still being held, which it then follows.
///
/// So a state that flips and flips back within the delay is never seen,
/// and one that is seen never flickers: the status pill, the verdict of a
/// scenario, the line that says a search runs.
///
/// The first [value] is shown as it is, pending or not: a status always
/// says something. [AppSettled.quietFirst] holds back a first value that is
/// pending too.
class AppSettled<T> extends StatefulWidget {
  const new({
    super.key,
    required this.value,
    required this.isPending,
    required this.builder,
  }) : quiet = null,
       _waitsFirst = false;

  /// The same, and a first [value] that is pending waits as well, with
  /// [quiet] shown meanwhile.
  const new quietFirst({
    super.key,
    required this.value,
    required this.isPending,
    required this.builder,
    required T this.quiet,
  }) : _waitsFirst = true;

  /// The value as it is now.
  final T value;

  /// Whether a value is a transient one.
  final bool Function(T value) isPending;

  /// Builds what shows the value to show.
  final Widget Function(BuildContext context, T value) builder;

  /// What a first pending value is held back behind.
  final T? quiet;

  final bool _waitsFirst;

  @override
  State<AppSettled<T>> createState() => _AppSettledState<T>();
}

class _AppSettledState<T> extends State<AppSettled<T>>
    with _PendingClock<AppSettled<T>> {
  late T _shown;

  @override
  bool get pendingNow => widget.isPending(widget.value);

  @override
  void initState() {
    super.initState();
    final waits = widget._waitsFirst && pendingNow;
    _shown = waits ? widget.quiet as T : widget.value;
    startPending(showAtOnce: !widget._waitsFirst);
  }

  @override
  void didUpdateWidget(AppSettled<T> oldWidget) {
    super.didUpdateWidget(oldWidget);
    followPending();
    // A quiet value at once; one pending value after another at once too.
    // Waiting, or holding a pending one, the screen keeps what it shows.
    if (_phase == _Phase.idle || _phase == _Phase.shown) _shown = widget.value;
  }

  @override
  void pendingShown() => _shown = widget.value;

  @override
  void pendingGone() => _shown = widget.value;

  @override
  Widget build(BuildContext context) => widget.builder(context, _shown);
}

/// Whether something that is on its way should look it: [builder] gets
/// `true` once [pending] has lasted [AppMotion.pendingDelay], and keeps
/// getting it for at least [AppMotion.pendingMinimum].
///
/// For what shows work in progress in place: a button that is busy (it
/// looks disabled and carries an [AppButtonProgress]), a bar in a slot that
/// keeps its room. Work that ends within the delay is never shown — the
/// press of the button was its acknowledgement — and work that is shown
/// never flickers. The work itself must not be started twice meanwhile:
/// what the button calls ignores a press while its work runs.
class AppPendingBuilder extends StatelessWidget {
  const new({super.key, required this.pending, required this.builder});

  /// Whether the work runs now.
  final bool pending;

  /// Builds with whether the work is to be shown.
  final Widget Function(BuildContext context, bool pending) builder;

  static bool _itself(bool value) => value;

  @override
  Widget build(BuildContext context) => AppSettled<bool>.quietFirst(
    value: pending,
    isPending: _itself,
    quiet: false,
    builder: builder,
  );
}

/// Something that is read before it is shown — a list, a page, a sheet's
/// content — shown by the rule of transient states:
///
/// - for the first [AppMotion.pendingDelay] of [pending] nothing is shown
///   but the room the [placeholder] takes: what arrives by then is simply
///   there, with no indicator and no intermediate frame — the empty state
///   included, which is only ever what a finished read found;
/// - after that the [placeholder] — the design's loading stamp saying
///   [label], unless another is given — fades in, and stays at least
///   [AppMotion.pendingMinimum], so it never flickers;
/// - then what [builder] builds cross-fades in over [AppMotion.base].
///
/// [builder] is only called while nothing is pending. Read again — pending
/// once more — the content that is there stays until the delay has passed.
/// A content with a key of its own cross-fades with the next content of
/// another key: give an empty state, an error and a list keys of their
/// own, and a list that empties fades into its empty state.
///
/// Used over a whole region (a tab, a page) it fills it; in a sheet or a
/// card it takes the size of what it shows, and the surface around it
/// follows ([AppAnimatedBody]).
class AppPending extends StatefulWidget {
  const new({
    super.key,
    required this.pending,
    required this.builder,
    this.label = 'Loading',
    this.placeholder,
  });

  /// Whether what [builder] shows is still on its way.
  final bool pending;

  /// What is there, once nothing is pending.
  final WidgetBuilder builder;

  /// What the loading stamp says: "Loading the todos".
  final String label;

  /// What stands in while [pending], after the delay: the room it takes is
  /// kept from the start. The loading stamp saying [label] when `null`.
  final Widget? placeholder;

  @override
  State<AppPending> createState() => _AppPendingState();
}

class _AppPendingState extends State<AppPending>
    with _PendingClock<AppPending> {
  /// What [AppPending.builder] built last.
  Widget? _content;

  /// A switcher of its own for a content shown without a cross-fade: one
  /// that arrived within the delay replaces nothing that was seen.
  int _switcher = 0;

  @override
  bool get pendingNow => widget.pending;

  @override
  void initState() {
    super.initState();
    startPending(showAtOnce: false);
  }

  @override
  void didUpdateWidget(AppPending oldWidget) {
    super.didUpdateWidget(oldWidget);
    final unseen = _phase == _Phase.waiting && _content == null;
    followPending();
    if (unseen && _phase == _Phase.idle) _switcher++;
  }

  static Widget _layout(Widget? current, List<Widget> previous) => Stack(
    alignment: AlignmentDirectional.topStart,
    fit: StackFit.passthrough,
    children: [
      // What leaves fades out under what comes, and is not touched or read
      // any more. Every child is wrapped alike, so the one that starts to
      // leave keeps its state.
      for (final child in previous) _leaving(child, leaving: true),
      if (current != null) _leaving(current, leaving: false),
    ],
  );

  static Widget _leaving(Widget child, {required bool leaving}) =>
      ExcludeSemantics(
        key: child.key,
        excluding: leaving,
        child: IgnorePointer(ignoring: leaving, child: child),
      );

  @override
  Widget build(BuildContext context) {
    final Widget child;
    switch (_phase) {
      case _Phase.idle:
        final content = widget.builder(context);
        _content = content;
        child = KeyedSubtree(key: _ContentKey(content.key), child: content);
      case _Phase.waiting when _content != null:
        final content = _content!;
        child = KeyedSubtree(key: _ContentKey(content.key), child: content);
      case _Phase.waiting || _Phase.shown || _Phase.holding:
        child = KeyedSubtree(
          key: const ValueKey<Symbol>(#placeholder),
          child: _Placeholder(
            visible: _phase != _Phase.waiting,
            child: widget.placeholder ?? _LoadingStamp(label: widget.label),
          ),
        );
    }
    return AnimatedSwitcher(
      key: ValueKey<int>(_switcher),
      duration: AppMotion.duration(context, AppMotion.base),
      switchInCurve: AppMotion.enter,
      switchOutCurve: AppMotion.exit,
      layoutBuilder: _layout,
      child: child,
    );
  }
}

/// The key of a content in an [AppPending]'s switcher: its own key, so that
/// contents of different keys cross-fade.
@immutable
final class _ContentKey extends LocalKey {
  const new(this.key);

  final Key? key;

  @override
  bool operator ==(Object other) => other is _ContentKey && other.key == key;

  @override
  int get hashCode => Object.hash(_ContentKey, key);
}

/// The placeholder, taking its room from the start: invisible, still and
/// silent while the delay runs, then fading in.
class _Placeholder extends StatelessWidget {
  const new({required this.visible, required this.child});

  final bool visible;
  final Widget child;

  @override
  Widget build(BuildContext context) => AnimatedOpacity(
    opacity: visible ? 1 : 0,
    duration: visible
        ? AppMotion.duration(context, AppMotion.fast)
        : Duration.zero,
    child: TickerMode(
      enabled: visible,
      child: ExcludeSemantics(excluding: !visible, child: child),
    ),
  );
}

/// The design's word for "on its way", where a region waits.
class _LoadingStamp extends StatelessWidget {
  const new({required this.label});

  final String label;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const .all(AppTokens.spaceLg),
    child: Center(
      child: Semantics(liveRegion: true, child: AppLoadingStamp(label)),
    ),
  );
}

/// A button's own progress, in place: [child] — the button's icon, or its
/// label — and, while [busy], a small spinner where it was. The child keeps
/// its room, invisible (a screen reader still hears it), so the button
/// never changes size and nothing next to it moves. Where motion is
/// reduced the spinner is a still icon.
///
/// [busy] is what an [AppPendingBuilder] says — never the work's own flag,
/// or a press that ends at once flashes a spinner. The button looks
/// disabled meanwhile (`onPressed: null`); there is never a second
/// indicator under it or beside it.
class AppButtonProgress extends StatelessWidget {
  const new({super.key, required this.busy, required this.child, this.value});

  /// Whether the button shows its work.
  final bool busy;

  /// The icon or the label it stands for.
  final Widget child;

  /// How far the work is, 0 to 1; `null` while nobody knows.
  final double? value;

  @override
  Widget build(BuildContext context) {
    final icon = IconTheme.of(context);
    final color = icon.color ?? DefaultTextStyle.of(context).style.color;
    final side = math.min(icon.size ?? AppTokens.iconMd, AppTokens.iconMd);
    final Widget mark = AppMotion.reduced(context)
        ? Icon(LucideIcons.loaderCircle, size: side, color: color)
        : SizedBox.square(
            dimension: side,
            child: CircularProgressIndicator(
              value: value,
              strokeWidth: 2,
              color: color,
            ),
          );
    return Stack(
      alignment: Alignment.center,
      children: [
        Opacity(
          opacity: busy ? 0 : 1,
          alwaysIncludeSemantics: true,
          child: child,
        ),
        if (busy)
          Positioned.fill(
            child: Center(child: ExcludeSemantics(child: mark)),
          ),
      ],
    );
  }
}

/// A button that starts work and waits for it — Arm, Look, Run all: it
/// shows its own work in place, by the rule of transient states.
///
/// [onPressed] starts the work and completes once it is done; `null`
/// disables the button. [builder] builds the button with the callback to
/// give it and whether its own work shows — put an [AppButtonProgress] in
/// its icon or its label. Work that ends within [AppMotion.pendingDelay]
/// leaves the button as it was; work that lasts disables it with its
/// progress in place for at least [AppMotion.pendingMinimum]. [blocked] —
/// other work under way that this button must not start beside — disables
/// it the same way, settled, without a spinner. A press while its own work
/// runs is ignored; the work itself ignores one while other work runs.
class AppBusyButton extends StatefulWidget {
  const new({
    super.key,
    required this.onPressed,
    required this.builder,
    this.blocked = false,
  });

  /// Starts the work; the future completes when it is done.
  final Future<void> Function()? onPressed;

  /// Whether other work that this button's must not run beside is under
  /// way.
  final bool blocked;

  /// Builds the button with the callback to give it — `null` while it
  /// shows it is busy — and whether its own work shows.
  final Widget Function(
    BuildContext context,
    VoidCallback? onPressed,
    bool busy,
  )
  builder;

  @override
  State<AppBusyButton> createState() => _AppBusyButtonState();
}

typedef _Work = ({bool mine, bool any});

class _AppBusyButtonState extends State<AppBusyButton> {
  /// Whether the work of this button's last press is under way.
  bool _working = false;

  static bool _busy(_Work work) => work.any;

  void _press() {
    final start = widget.onPressed;
    if (start == null || _working) return;
    setState(() => _working = true);
    unawaited(
      start().whenComplete(() {
        if (mounted) setState(() => _working = false);
      }),
    );
  }

  @override
  Widget build(BuildContext context) => AppSettled<_Work>.quietFirst(
    value: (mine: _working, any: _working || widget.blocked),
    isPending: _busy,
    quiet: (mine: false, any: false),
    builder: (context, work) => widget.builder(
      context,
      work.any || widget.onPressed == null ? null : _press,
      work.mine,
    ),
  );
}

/// A surface whose content changes height — a sheet whose loader gives way
/// to what it loaded, a palette whose answers change, a card that gains its
/// evidence, a section that opens: the surface follows over
/// [AppMotion.base] instead of jumping (DESIGN.md, "Transient states").
///
/// Only a change of the content animates. A change of the room it is given
/// — a window resized, the keyboard coming up, a tight size — is followed
/// at once, and so is everything under reduced motion. While it grows, what
/// does not fit yet is clipped: the surface opens over its new content from
/// the top.
class AppAnimatedBody extends StatefulWidget {
  const new({super.key, required this.child});

  final Widget child;

  @override
  State<AppAnimatedBody> createState() => _AppAnimatedBodyState();
}

class _AppAnimatedBodyState extends State<AppAnimatedBody>
    with SingleTickerProviderStateMixin {
  @override
  Widget build(BuildContext context) => _AnimatedBody(
    vsync: this,
    duration: AppMotion.duration(context, AppMotion.base),
    textDirection: Directionality.maybeOf(context) ?? TextDirection.ltr,
    child: widget.child,
  );
}

class _AnimatedBody extends SingleChildRenderObjectWidget {
  const new({
    required this.vsync,
    required this.duration,
    required this.textDirection,
    super.child,
  });

  final TickerProvider vsync;
  final Duration duration;
  final TextDirection textDirection;

  @override
  _RenderAnimatedBody createRenderObject(BuildContext context) =>
      _RenderAnimatedBody(
        vsync: vsync,
        duration: duration,
        textDirection: textDirection,
      );

  @override
  void updateRenderObject(
    BuildContext context,
    _RenderAnimatedBody renderObject,
  ) {
    renderObject
      ..vsync = vsync
      ..duration = duration
      ..textDirection = textDirection;
  }
}

class _RenderAnimatedBody extends RenderAligningShiftedBox {
  new({
    required TickerProvider vsync,
    required Duration duration,
    required super.textDirection,
  }) : _vsync = vsync,
       super(alignment: AlignmentDirectional.topStart) {
    _controller = AnimationController(
      vsync: vsync,
      duration: duration,
      value: 1,
    )..addListener(_tick);
  }

  late final AnimationController _controller;
  final _clip = LayerHandle<ClipRectLayer>();

  /// Where the size goes from and to; the same once it has arrived.
  Size? _from;
  Size? _to;

  /// The room of the last layout: new room is followed at once.
  BoxConstraints? _room;

  /// The controller's value at the last layout.
  double _laidOutAt = 1;

  /// Whether the child is bigger than the box, while it grows.
  bool _overflows = false;

  TickerProvider _vsync;
  set vsync(TickerProvider value) {
    if (value == _vsync) return;
    _vsync = value;
    _controller.resync(value);
  }

  set duration(Duration value) => _controller.duration = value;

  void _tick() {
    if (_controller.value != _laidOutAt) markNeedsLayout();
  }

  Size get _current =>
      Size.lerp(_from, _to, AppMotion.enter.transform(_controller.value))!;

  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    // A size that was on its way when the box left the tree has arrived.
    if (_from != _to) {
      _from = _to;
      markNeedsLayout();
    }
  }

  @override
  void detach() {
    _controller.stop();
    super.detach();
  }

  @override
  void dispose() {
    _controller.dispose();
    _clip.layer = null;
    super.dispose();
  }

  @override
  void performLayout() {
    _laidOutAt = _controller.value;
    final child = this.child;
    final constraints = this.constraints;
    if (child == null || constraints.isTight) {
      _controller.stop();
      _from = _to = null;
      _room = constraints;
      _overflows = false;
      child?.layout(constraints);
      size = constraints.smallest;
      if (child != null) alignChild();
      return;
    }
    child.layout(constraints, parentUsesSize: true);
    final target = child.size;
    if (_to == null ||
        constraints != _room ||
        _controller.duration == Duration.zero) {
      // The first layout, new room, or no motion: at once.
      _controller.stop();
      _from = _to = target;
    } else if (target != _to) {
      // The content changed: from where the box is, to its new size.
      _from = _current;
      _to = target;
      _laidOutAt = 0;
      _controller.forward(from: 0);
    }
    _room = constraints;
    size = constraints.constrain(_current);
    alignChild();
    _overflows =
        size.width < child.size.width || size.height < child.size.height;
  }

  @override
  Size computeDryLayout(covariant BoxConstraints constraints) {
    final child = this.child;
    if (child == null || constraints.isTight) return constraints.smallest;
    return constraints.constrain(child.getDryLayout(constraints));
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    if (child != null && _overflows) {
      _clip.layer = context.pushClipRect(
        needsCompositing,
        offset,
        Offset.zero & size,
        super.paint,
        oldLayer: _clip.layer,
      );
    } else {
      _clip.layer = null;
      super.paint(context, offset);
    }
  }

  @override
  Rect? describeApproximatePaintClip(RenderObject child) =>
      _overflows ? Offset.zero & size : null;
}
