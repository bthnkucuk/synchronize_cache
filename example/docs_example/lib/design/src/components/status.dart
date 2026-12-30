import 'dart:math' as math;

import 'package:docs_example/design/src/colors.dart';
import 'package:docs_example/design/src/components/masthead_action.dart';
import 'package:docs_example/design/src/components/pending.dart';
import 'package:docs_example/design/src/components/tooltip.dart';
import 'package:docs_example/design/src/hard_shadow.dart';
import 'package:docs_example/design/src/tokens.dart';
import 'package:docs_example/design/src/typography.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

/// A verdict or a label printed like a rubber stamp: PASS, FAIL, DART,
/// ARMED, CHANGED. Mono, bold, upper case, on a sticker of its [tone].
class AppStamp extends StatelessWidget {
  const new(
    this.label, {
    super.key,
    this.tone = AppTone.neutral,
    this.icon,
    this.leading,
  });

  final String label;
  final AppTone tone;
  final IconData? icon;

  /// A widget in place of [icon], e.g. a small progress indicator.
  final Widget? leading;

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    final ink = colors.stickerInk;
    final start =
        leading ?? (icon == null ? null : Icon(icon, size: 13, color: ink));
    return Container(
      constraints: const BoxConstraints(minHeight: 22),
      padding: const .symmetric(horizontal: 7, vertical: 3),
      decoration: AppDecorations.sticker(colors, tone),
      child: Row(
        mainAxisSize: .min,
        children: [
          if (start != null) ...[start, const SizedBox(width: 5)],
          Flexible(
            child: Text(
              label.toUpperCase(),
              maxLines: 1,
              overflow: .ellipsis,
              style: AppTypography.of(context).stamp.copyWith(color: ink),
            ),
          ),
        ],
      ),
    );
  }
}

/// Something on its way — a part of the app downloading, a scenario that
/// runs: an [AppStamp] in sky with a small spinner. Where motion is reduced
/// the spinner is a still icon.
class AppLoadingStamp extends StatelessWidget {
  const new(this.label, {super.key});

  final String label;

  @override
  Widget build(BuildContext context) {
    if (AppMotion.reduced(context)) {
      return AppStamp(
        label,
        tone: AppTone.info,
        icon: LucideIcons.loaderCircle,
      );
    }
    return AppStamp(
      label,
      tone: AppTone.info,
      leading: SizedBox.square(
        dimension: 11,
        child: CircularProgressIndicator(
          strokeWidth: 2,
          color: AppColors.of(context).stickerInk,
        ),
      ),
    );
  }
}

/// A count printed on a small sticker of its [tone]: the rail's most urgent
/// count, the filters a button has on. Mono, at least 18 square, "99+"
/// past 99. It is a picture of the number: say the count in the words of
/// the control it sits on.
class AppCountSticker extends StatelessWidget {
  const new({super.key, required this.count, this.tone = AppTone.accent});

  final int count;
  final AppTone tone;

  static const double _side = 18;
  static const double _padding = 3;
  static const double _line = 1.5;

  static TextStyle _style(BuildContext context, Color ink) =>
      AppTypography.of(context).stamp
          .copyWith(color: ink, fontSize: 10, letterSpacing: 0);

  /// How wide a sticker is at most — "99+" — at the reader's text size: the
  /// room to keep for one whose count changes.
  static double widest(BuildContext context) {
    final text = TextPainter(
      text: TextSpan(
        text: '99+',
        style: DefaultTextStyle.of(context).style
            .merge(_style(context, AppColors.of(context).stickerInk)),
      ),
      textScaler: MediaQuery.textScalerOf(context),
      textDirection: .ltr,
      maxLines: 1,
    )..layout();
    final width = math.max(_side, text.width + 2 * (_padding + _line));
    text.dispose();
    return width.ceilToDouble();
  }

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    return Container(
      constraints: const BoxConstraints(minWidth: _side, minHeight: _side),
      padding: const .symmetric(horizontal: _padding),
      decoration: BoxDecoration(
        color: colors.fill(tone),
        borderRadius: const .all(Radius.circular(AppTokens.radiusSm)),
        border: Border.all(color: colors.stickerInk, width: _line),
      ),
      // Centered in its square, and never grown to what holds it.
      child: Align(
        widthFactor: 1,
        heightFactor: 1,
        child: Text(
          count > 99 ? '99+' : '$count',
          maxLines: 1,
          style: _style(context, colors.stickerInk),
        ),
      ),
    );
  }
}

/// [child] — an icon — with [count] on an [AppCountSticker] over its top end
/// corner, the way the rail marks a section: a filter button with the
/// filters it has on. Nothing while [count] is 0. The sticker is drawn
/// outside [child]'s box and takes no room of its own, so the icon never
/// moves when a count comes or goes; it is not read out — say the count in
/// the button's tooltip.
class AppIconBadge extends StatelessWidget {
  const new({
    super.key,
    required this.child,
    required this.count,
    this.tone = AppTone.accent,
  });

  final Widget child;
  final int count;
  final AppTone tone;

  @override
  Widget build(BuildContext context) => Stack(
    clipBehavior: .none,
    children: [
      child,
      if (count > 0)
        PositionedDirectional(
          top: -AppTokens.spaceSm,
          end: -AppTokens.spaceSm - AppTokens.space2xs,
          child: ExcludeSemantics(
            child: AppCountSticker(count: count, tone: tone),
          ),
        ),
    ],
  );
}

/// Where one item stands between this device and the server.
enum AppStatusKind {
  /// Same here and on the server.
  synced('Synced', AppTone.positive, LucideIcons.cloudCheck),

  /// Saved here, waiting in the outbox.
  queued('Queued', AppTone.info, LucideIcons.cloudUpload),

  /// The last attempt failed for a reason that is not the item's fault.
  retrying('Waiting to retry', AppTone.caution, LucideIcons.refreshCw),

  /// Changed here and elsewhere; waits for a decision.
  conflict('Conflict', AppTone.conflict, LucideIcons.gitMerge),

  /// Rejected until the retry budget ran out: stuck.
  error('Error', AppTone.negative, LucideIcons.octagonAlert),

  /// Nothing can be sent right now.
  offline('Offline', AppTone.neutral, LucideIcons.cloudOff);

  const new(this.label, this.tone, this.icon);

  /// What the chip says when the screen gives no label of its own.
  final String label;
  final AppTone tone;
  final IconData icon;
}

/// The small label on every card that says where that item stands: a
/// sticker in the kind's tone with its icon and a word or two.
///
/// Screens map their own states onto the six kinds and may say it in their
/// own words — "Only on this device" is a [AppStatusKind.queued] chip with
/// that [label]. With [onTap] it opens the item's story: it then takes a
/// full [AppTokens.minTarget] of height, shows a shadow on hover and a
/// focus ring for the keyboard.
class AppStatusChip extends StatelessWidget {
  const new({
    super.key,
    required this.kind,
    this.label,
    this.tooltip,
    this.onTap,
    this.dense = false,
  });

  final AppStatusKind kind;
  final String? label;

  /// One sentence of explanation, on hover and long press.
  final String? tooltip;
  final VoidCallback? onTap;

  /// A smaller chip for crowded rows.
  final bool dense;

  @override
  Widget build(BuildContext context) {
    final text = label ?? kind.label;
    final sticker = _StickerLabel(
      tone: kind.tone,
      icon: kind.icon,
      label: text,
      dense: dense,
    );
    final onTap = this.onTap;
    // One node of its own to a screen reader: the words and what they mean.
    // As an annotation of the row, a tappable chip's button spanned the
    // chips beside it and its activation did nothing (QA 2026-09-28 F7).
    if (onTap == null) {
      return Semantics(
        container: true,
        label: text,
        tooltip: tooltip,
        excludeSemantics: true,
        child: _withTooltip(sticker),
      );
    }
    // Tappable, it is a button: the ink well's tap, focus action and focus
    // merge into its one node — an element the browser's focus follows onto
    // the chip, and back to it when what it opened closes (QA round 6, N39:
    // excluded with what the chip draws, they left a Tab stop of Flutter's
    // that no element stood for). What it draws is not read twice.
    return MergeSemantics(
      child: Semantics(
        button: true,
        label: text,
        tooltip: tooltip,
        child: _withTooltip(_Pressable(onTap: onTap, child: sticker)),
      ),
    );
  }

  /// [chip] with its sentence on hover and long press — said on the chip's
  /// node, not a second time by the tooltip.
  Widget _withTooltip(Widget chip) => switch (tooltip) {
    final tooltip? => AppTooltip(
      message: tooltip,
      excludeFromSemantics: true,
      child: chip,
    ),
    null => chip,
  };
}

class _StickerLabel extends StatelessWidget {
  const new({
    required this.tone,
    required this.icon,
    required this.label,
    this.dense = false,
    this.depth = 0,
    this.focused = false,
  });

  final AppTone tone;
  final IconData icon;
  final String label;
  final bool dense;
  final double depth;
  final bool focused;

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    final ink = colors.stickerInk;
    return AnimatedContainer(
      duration: AppMotion.duration(context, AppMotion.fast),
      constraints: BoxConstraints(minHeight: dense ? 22 : 26),
      padding: .symmetric(
        horizontal: dense ? 6 : AppTokens.spaceSm,
        vertical: 3,
      ),
      decoration: AppDecorations.sticker(colors, tone, depth: depth),
      foregroundDecoration: AppDecorations.focusRing(
        colors,
        focused: focused,
        radius: const .all(Radius.circular(AppTokens.radiusSm)),
      ),
      child: Row(
        mainAxisSize: .min,
        children: [
          Icon(icon, size: dense ? 12 : 14, color: ink),
          SizedBox(width: dense ? 4 : 5),
          Flexible(
            child: Text(
              label,
              maxLines: 1,
              overflow: .ellipsis,
              style: AppTypography.of(context).chip
                  .copyWith(color: ink, fontSize: dense ? 11.5 : 12.5),
            ),
          ),
        ],
      ),
    );
  }
}

/// A small sticker that can be tapped: [AppTokens.minTarget] tall to hit,
/// a hard shadow on hover, a focus ring.
class _Pressable extends StatefulWidget {
  const new({required this.onTap, required this.child});

  final VoidCallback onTap;
  final _StickerLabel child;

  @override
  State<_Pressable> createState() => _PressableState();
}

class _PressableState extends State<_Pressable> {
  bool _hovered = false;
  bool _focused = false;
  bool _pressed = false;

  @override
  Widget build(BuildContext context) {
    final label = widget.child;
    final depth = _pressed
        ? 0.0
        : _hovered
        ? AppTokens.shadowSm
        : 0.0;
    return Material(
      type: MaterialType.transparency,
      child: InkWell(
        onTap: widget.onTap,
        onHover: (value) => setState(() => _hovered = value),
        onFocusChange: (value) => setState(() => _focused = value),
        onHighlightChanged: (value) => setState(() => _pressed = value),
        overlayColor: const WidgetStatePropertyAll(Colors.transparent),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: AppTokens.minTarget),
          child: Align(
            alignment: .centerLeft,
            widthFactor: 1,
            heightFactor: 1,
            child: Padding(
              padding: const .only(
                right: AppTokens.shadowSm,
                bottom: AppTokens.shadowSm,
              ),
              // The chip's node says the words ([AppStatusChip]).
              child: ExcludeSemantics(
                child: _StickerLabel(
                  tone: label.tone,
                  icon: label.icon,
                  label: label.label,
                  dense: label.dense,
                  depth: depth,
                  focused: _focused,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// What a status pill shows: its state, and the sentence that explains it.
typedef _PillState = ({AppConnection connection, String? tooltip});

/// The state of the connection, for the status pill in the masthead.
enum AppConnection {
  online('Online', AppTone.positive, LucideIcons.wifi),
  syncing('Syncing', AppTone.info, LucideIcons.refreshCw),
  offline('Offline', AppTone.neutral, LucideIcons.wifiOff),

  /// Nothing runs but a sync that waits for the user to settle a conflict.
  decision('Needs you', AppTone.caution, LucideIcons.gitMerge),
  error('Sync failed', AppTone.negative, LucideIcons.cloudAlert);

  const new(this.label, this.tone, this.icon);

  final String label;
  final AppTone tone;
  final IconData icon;
}

/// The masthead's one-glance sync summary: a colored lamp, the state in
/// words, and how many changes wait to be sent — on a sticker. Tapping it
/// opens the sync panel.
///
/// It is a masthead action ([AppMastheadAction]):
/// [AppTokens.mastheadActionHeight] tall in the masthead's style, and **one
/// width whatever it says** — as wide as its widest words (every
/// [AppConnection]'s, and [label]) and its widest count ("99+"), measured
/// in its own text style at the reader's text size. A tap, a sync that
/// starts or ends, a change queued: the pill keeps its size, and nothing
/// beside it moves. Its words and its count sit in the middle of it.
///
/// [compact] — a phone's masthead, which also holds the search — keeps the
/// lamp and the count. The words, and "N waiting", are always in what a
/// screen reader hears.
///
/// While [AppConnection.syncing] the lamp is a small spinner — the only
/// thing in the app that moves on its own, because it says work is
/// happening — and a still icon when reduced motion is on.
///
/// "Syncing" is a transient state ([AppSettled]): a sync that ends within
/// [AppMotion.pendingDelay] leaves the pill as it was, and one that shows
/// stays at least [AppMotion.pendingMinimum] — the pill never flips within
/// a frame, and two flips in a row are one settled state.
class AppStatusPill extends StatelessWidget {
  const new({
    super.key,
    required this.connection,
    this.pending = 0,
    this.label,
    this.onTap,
    this.compact = false,
    this.tooltip,
  });

  final AppConnection connection;

  /// Changes waiting in the outbox.
  final int pending;
  final String? label;
  final VoidCallback? onTap;

  /// The lamp and the count only.
  final bool compact;

  /// Why the state is what it is, in a sentence — on hover and long press.
  /// It is settled with the state: while "Syncing" is held back, the
  /// sentence of the state shown stays too.
  final String? tooltip;

  static const double _lamp = 12;

  /// Between the words and the count.
  static const double _countGap = AppTokens.spaceXs + AppTokens.space2xs;

  /// The pill's width: its padding and outline, the lamp, the widest words
  /// it can say and the widest count, in [words] at the reader's text size.
  double _width(BuildContext context, TextStyle words, double padding) {
    final scaler = MediaQuery.textScalerOf(context);
    double measure(String text) {
      final painter = TextPainter(
        text: TextSpan(text: text, style: words),
        textScaler: scaler,
        textDirection: .ltr,
        maxLines: 1,
      )..layout();
      final width = painter.width;
      painter.dispose();
      return width;
    }

    final says = compact
        ? 0.0
        : AppTokens.spaceSm +
              [
                for (final connection in AppConnection.values) connection.label,
                ?label,
              ].map(measure).reduce(math.max);
    return (2 * (padding + AppTokens.borderWidth) +
            _lamp +
            says +
            _countGap +
            AppCountSticker.widest(context))
        .ceilToDouble();
  }

  static bool _syncing(_PillState state) =>
      state.connection == AppConnection.syncing;

  @override
  Widget build(BuildContext context) => AppSettled<_PillState>(
    value: (connection: connection, tooltip: tooltip),
    isPending: _syncing,
    builder: (context, shown) {
      final pill = _pill(context, shown.connection, shown.tooltip);
      final tooltip = shown.tooltip;
      // The sentence is on the pill's own node (below): a screen reader
      // hears it with the words.
      return tooltip == null
          ? pill
          : AppTooltip(
              message: tooltip,
              excludeFromSemantics: true,
              child: pill,
            );
    },
  );

  Widget _pill(
    BuildContext context,
    AppConnection connection,
    String? tooltip,
  ) {
    final colors = AppColors.of(context);
    final theme = Theme.of(context);
    final label = this.label ?? connection.label;
    final waiting = pending > 0 ? '$pending waiting' : null;

    final Widget lamp;
    if (connection == AppConnection.syncing && !AppMotion.reduced(context)) {
      lamp = SizedBox.square(
        dimension: _lamp,
        child: CircularProgressIndicator(strokeWidth: 2, color: colors.ink),
      );
    } else {
      lamp = Container(
        width: _lamp,
        height: _lamp,
        decoration: AppDecorations.sticker(
          colors,
          connection.tone,
          radius: 2,
        ).copyWith(border: Border.all(color: colors.stickerInk, width: 1.5)),
      );
    }

    final words = DefaultTextStyle.of(context).style
        .merge(theme.textTheme.labelMedium?.copyWith(color: colors.ink));
    final padding = compact ? AppTokens.spaceSm : AppTokens.spaceSmPlus;
    // One node, the pill's: its words, its sentence and — when it opens
    // something — the frame's button, with the button's tap and focus: an
    // element the browser's focus follows onto it, and back to it when
    // what it opened closes (QA round 5, N35: a Tab stop of Flutter's the
    // browser could not follow, and a node that did nothing when a screen
    // reader activated it). What the pill draws is not read twice.
    return MergeSemantics(
      child: Semantics(
        button: onTap != null,
        label: waiting == null ? label : '$label, $waiting',
        tooltip: tooltip,
        child: AppMastheadFrame(
          width: _width(context, words, padding),
          onTap: onTap,
          padding: .symmetric(horizontal: padding),
          child: ExcludeSemantics(
            child: Row(
              mainAxisAlignment: .center,
              children: [
                lamp,
                if (!compact) ...[
                  const SizedBox(width: AppTokens.spaceSm),
                  Flexible(
                    child: Text(
                      label,
                      maxLines: 1,
                      overflow: .ellipsis,
                      style: words,
                    ),
                  ),
                ],
                if (pending > 0) ...[
                  const SizedBox(width: _countGap),
                  AppCountSticker(count: pending, tone: AppTone.info),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}
