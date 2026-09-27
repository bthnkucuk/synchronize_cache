import 'package:docs_example/design/src/colors.dart';
import 'package:docs_example/design/src/components/section_header.dart';
import 'package:docs_example/design/src/hard_shadow.dart';
import 'package:docs_example/design/src/tokens.dart';
import 'package:docs_example/design/src/typography.dart';
import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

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
    Widget chip = onTap == null
        ? sticker
        : _Pressable(onTap: onTap!, semanticLabel: text, child: sticker);
    if (tooltip != null) chip = Tooltip(message: tooltip, child: chip);
    return chip;
  }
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
      foregroundDecoration: focused
          ? BoxDecoration(
              borderRadius: const .all(Radius.circular(AppTokens.radiusSm)),
              border: Border.all(
                color: colors.focus,
                width: AppTokens.focusWidth,
              ),
            )
          : null,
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
  const new({
    required this.onTap,
    required this.child,
    required this.semanticLabel,
  });

  final VoidCallback onTap;
  final _StickerLabel child;
  final String semanticLabel;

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
    return Semantics(
      button: true,
      label: widget.semanticLabel,
      excludeSemantics: true,
      child: Material(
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

/// The state of the connection, for the status pill in the masthead.
enum AppConnection {
  online('Online', AppTone.positive, LucideIcons.wifi),
  syncing('Syncing', AppTone.info, LucideIcons.refreshCw),
  offline('Offline', AppTone.neutral, LucideIcons.wifiOff),
  error('Sync failed', AppTone.negative, LucideIcons.cloudAlert);

  const new(this.label, this.tone, this.icon);

  final String label;
  final AppTone tone;
  final IconData icon;
}

/// The masthead's one-glance sync summary: a colored lamp, the state in
/// words, and how many changes wait to be sent. Tapping it opens the sync
/// panel.
///
/// [compact] — a phone's masthead, which also holds the search — keeps the
/// lamp and the count; the words stay in what a screen reader hears.
///
/// While [AppConnection.syncing] the lamp is a small spinner — the only
/// thing in the app that moves on its own, because it says work is
/// happening — and a still icon when reduced motion is on.
class AppStatusPill extends StatefulWidget {
  const new({
    super.key,
    required this.connection,
    this.pending = 0,
    this.label,
    this.onTap,
    this.compact = false,
  });

  final AppConnection connection;

  /// Changes waiting in the outbox.
  final int pending;
  final String? label;
  final VoidCallback? onTap;

  /// The lamp and the count only.
  final bool compact;

  @override
  State<AppStatusPill> createState() => _AppStatusPillState();
}

class _AppStatusPillState extends State<AppStatusPill> {
  bool _hovered = false;
  bool _focused = false;
  bool _pressed = false;

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    final typo = AppTypography.of(context);
    final theme = Theme.of(context);
    final connection = widget.connection;
    final label = widget.label ?? connection.label;
    final waiting = widget.pending > 0 ? '${widget.pending} waiting' : null;

    final Widget lamp;
    if (connection == AppConnection.syncing && !AppMotion.reduced(context)) {
      lamp = SizedBox.square(
        dimension: 12,
        child: CircularProgressIndicator(strokeWidth: 2, color: colors.ink),
      );
    } else {
      lamp = Container(
        width: 12,
        height: 12,
        decoration: AppDecorations.sticker(
          colors,
          connection.tone,
          radius: 2,
        ).copyWith(border: Border.all(color: colors.stickerInk, width: 1.5)),
      );
    }

    final depth = widget.onTap == null
        ? 0.0
        : _pressed
        ? 0.0
        : _hovered
        ? AppTokens.shadowMd
        : AppTokens.shadowSm;

    Widget pill = AnimatedContainer(
      duration: AppMotion.duration(context, AppMotion.fast),
      padding: const .symmetric(horizontal: 10, vertical: 6),
      decoration: AppDecorations.raised(
        colors,
        radius: AppTokens.radiusSm,
        depth: depth,
      ),
      foregroundDecoration: _focused
          ? BoxDecoration(
              borderRadius: const .all(Radius.circular(AppTokens.radiusSm)),
              border: Border.all(
                color: colors.focus,
                width: AppTokens.focusWidth,
              ),
            )
          : null,
      child: Row(
        mainAxisSize: .min,
        children: [
          lamp,
          if (!widget.compact) ...[
            const SizedBox(width: AppTokens.spaceSm),
            Flexible(
              child: Text.rich(
                TextSpan(
                  text: label,
                  children: [
                    if (waiting != null)
                      TextSpan(
                        text: ' · $waiting',
                        style: typo.data.copyWith(color: colors.inkMuted),
                      ),
                  ],
                ),
                maxLines: 1,
                overflow: .ellipsis,
                style: theme.textTheme.labelMedium?.copyWith(color: colors.ink),
              ),
            ),
          ] else if (widget.pending > 0) ...[
            const SizedBox(width: AppTokens.spaceXs + AppTokens.space2xs),
            Text(
              groupDigits(widget.pending),
              maxLines: 1,
              style: typo.data.copyWith(color: colors.ink),
            ),
          ],
        ],
      ),
    );

    final semantics = waiting == null ? label : '$label, $waiting';
    if (widget.onTap == null) {
      return Semantics(label: semantics, excludeSemantics: true, child: pill);
    }
    return Semantics(
      button: true,
      label: semantics,
      excludeSemantics: true,
      child: Material(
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
              widthFactor: 1,
              heightFactor: 1,
              child: Padding(
                padding: const .only(
                  right: AppTokens.shadowMd,
                  bottom: AppTokens.shadowMd,
                ),
                child: pill,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
