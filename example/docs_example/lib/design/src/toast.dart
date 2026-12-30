import 'dart:math' as math;

import 'package:docs_example/design/src/colors.dart';
import 'package:docs_example/design/src/hard_shadow.dart';
import 'package:docs_example/design/src/over_page.dart';
import 'package:docs_example/design/src/tokens.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';
import 'package:zentoast/zentoast.dart';

/// What a toast says, and how loudly.
enum AppToastKind {
  success(AppTone.positive, LucideIcons.check, ToastCategory.success),
  info(AppTone.info, LucideIcons.info, ToastCategory.general),
  warning(AppTone.caution, LucideIcons.triangleAlert, ToastCategory.warning),
  error(AppTone.negative, LucideIcons.octagonAlert, ToastCategory.error);

  const new(this.tone, this.icon, this.category);

  /// The sticker the toast is printed on.
  final AppTone tone;
  final IconData icon;

  /// zentoast's category for this kind.
  final ToastCategory category;
}

/// Short messages that need no answer: "Synced", "Sync failed, still
/// queued".
///
/// A toast is a sticker in the kind's tone with an ink outline and a hard
/// shadow. On a phone it drops in at the top, full width; on anything wider
/// it stacks in the bottom-right corner, [AppTokens.toastWidth] wide. Each
/// stays [AppToastLayer.duration]; hovering or touching the stack holds it,
/// a swipe or the close button dismisses it.
///
/// A toast never races a route over the page: while a sheet, a dialog or a
/// palette is closing — the sheet that saved, the dialog that confirmed —
/// it waits, and comes once that is gone ([AppOverPage]).
///
/// Needs an [AppToastLayer] above the navigator (see DESIGN.md, "What the
/// app root needs"). Without one it falls back to a snack bar, so a screen
/// test that pumps a lone screen still works.
abstract final class AppToast {
  static void show(
    BuildContext context,
    String message, {
    AppToastKind kind = AppToastKind.info,
    String? detail,
  }) {
    final layer = context
        .getElementForInheritedWidgetOfExactType<ToastProvider>();
    if (layer == null) {
      _fallback(context, message, kind, detail);
      return;
    }
    final height = AppToastCard.heightFor(
      context,
      message: message,
      detail: detail,
    );
    // The provider, not the caller's context, shows and hides it: the
    // screen that showed a toast may be gone by the time it comes, or by
    // the time somebody closes it.
    ToastProvider? provider() =>
        layer.mounted ? layer.widget as ToastProvider : null;
    final toast = Toast(
      height: height,
      category: kind.category,
      builder: (toast) => AppToastCard(
        kind: kind,
        message: message,
        detail: detail,
        height: toast.height,
        onClose: () => provider()?.hide(toast),
      ),
    );
    AppOverPage.whenNoneCloses(() => provider()?.show(toast));
  }

  static void _fallback(
    BuildContext context,
    String message,
    AppToastKind kind,
    String? detail,
  ) {
    final messenger = ScaffoldMessenger.maybeOf(context);
    if (messenger == null) {
      debugPrint(
        'AppToast: no AppToastLayer and no ScaffoldMessenger for '
        '"$message".',
      );
      return;
    }
    messenger.showSnackBar(
      SnackBar(content: Text(detail == null ? message : '$message — $detail')),
    );
  }
}

/// Where toasts appear. Put it in `MaterialApp.builder`, around the
/// navigator:
///
/// ```dart
/// MaterialApp.router(
///   builder: (context, child) => AppToastLayer(child: child!),
///   …
/// )
/// ```
///
/// It uses the zentoast [ToastProvider] above it (the app root's
/// `ToastProvider.create`), or makes one when there is none.
class AppToastLayer extends StatelessWidget {
  const new({super.key, required this.child});

  /// How long a toast stays when nobody touches it.
  static const Duration duration = Duration(seconds: 5);

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final stack = _ToastStack(child: child);
    final hasProvider =
        context.getInheritedWidgetOfExactType<ToastProvider>() != null;
    return hasProvider ? stack : ToastProvider.create(child: stack);
  }
}

class _ToastStack extends StatelessWidget {
  const new({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final compact =
        MediaQuery.sizeOf(context).width < AppTokens.compactBreakpoint;
    final padding = compact ? AppTokens.spaceSm : AppTokens.spaceLg;
    return Stack(
      fit: .expand,
      children: [
        child,
        SafeArea(
          child: ToastThemeProvider(
            data: ToastTheme(
              viewerPadding: .all(padding),
              gap: AppTokens.spaceSm,
            ),
            child: ToastViewer(
              // zentoast 0.2.0 positions corner alignments only; a corner at
              // full width is the phone's top edge.
              alignment: compact ? Alignment.topRight : Alignment.bottomRight,
              delay: AppToastLayer.duration,
              visibleCount: 3,
              width: AppTokens.toastWidth + 2 * padding,
              thresholdFullWidth: AppTokens.compactBreakpoint,
            ),
          ),
        ),
      ],
    );
  }
}

/// One toast, as drawn. Exposed for the gallery and for tests; screens call
/// [AppToast.show].
class AppToastCard extends StatelessWidget {
  const new({
    super.key,
    required this.kind,
    required this.message,
    required this.height,
    required this.onClose,
    this.detail,
  });

  final AppToastKind kind;
  final String message;
  final String? detail;

  /// zentoast lays toasts out at a height known in advance; [heightFor]
  /// measures it.
  final double height;
  final VoidCallback onClose;

  static const double _padding = AppTokens.spaceSmPlus;
  static const double _iconBox = 28;
  static const double _gap = AppTokens.spaceSmPlus;
  static const double _close = AppTokens.minTarget;

  static TextStyle _titleStyle(BuildContext context, Color ink) =>
      Theme.of(context).textTheme.titleMedium!
          .copyWith(color: ink, fontSize: 15, fontWeight: .w700);

  static TextStyle _detailStyle(BuildContext context, Color ink) =>
      Theme.of(context).textTheme.bodySmall!
          .copyWith(color: ink, fontSize: 13.5, height: 1.35);

  /// The height of the toast for [message] and [detail] in [context]'s
  /// width, text scale and theme.
  static double heightFor(
    BuildContext context, {
    required String message,
    String? detail,
  }) {
    final media = MediaQuery.of(context);
    final screen = media.size.width - media.padding.horizontal;
    final compact = media.size.width < AppTokens.compactBreakpoint;
    final viewerPadding = compact ? AppTokens.spaceSm : AppTokens.spaceLg;
    final cardWidth = compact
        ? screen - 2 * viewerPadding
        : math.min(AppTokens.toastWidth, screen - 2 * viewerPadding);
    final textWidth = math.max(
      80.0,
      cardWidth -
          2 * AppTokens.borderWidth -
          2 * _padding -
          _iconBox -
          _gap -
          _close,
    );
    final ink = AppColors.of(context).stickerInk;
    final direction = Directionality.maybeOf(context) ?? TextDirection.ltr;

    double measure(String text, TextStyle style, int maxLines) {
      final painter = TextPainter(
        text: TextSpan(text: text, style: style),
        textDirection: direction,
        textScaler: media.textScaler,
        maxLines: maxLines,
        ellipsis: '…',
      )..layout(maxWidth: textWidth);
      final height = painter.height;
      painter.dispose();
      return height;
    }

    var content = measure(message, _titleStyle(context, ink), 2);
    if (detail != null && detail.isNotEmpty) {
      content +=
          AppTokens.space2xs + measure(detail, _detailStyle(context, ink), 3);
    }
    content = math.max(content, _close);
    return (content + 2 * _padding + 2 * AppTokens.borderWidth).ceilToDouble();
  }

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    final ink = colors.stickerInk;
    return Semantics(
      container: true,
      liveRegion: true,
      child: Material(
        type: MaterialType.transparency,
        child: Container(
          height: height,
          width: double.infinity,
          decoration: BoxDecoration(
            color: colors.fill(kind.tone),
            borderRadius: const .all(Radius.circular(AppTokens.radiusLg)),
            border: Border.all(color: ink, width: AppTokens.borderWidth),
            boxShadow: [
              AppDecorations.hardShadow(colors.shadow, AppTokens.shadowLg),
            ],
          ),
          padding: const .fromLTRB(_padding, _padding, 0, _padding),
          child: Row(
            children: [
              Container(
                width: _iconBox,
                height: _iconBox,
                alignment: .center,
                decoration: BoxDecoration(
                  // Part of the sticker, so the same paper in both themes.
                  color: AppColors.light.sheet,
                  borderRadius: const .all(Radius.circular(AppTokens.radiusSm)),
                  border: Border.all(color: ink, width: AppTokens.borderWidth),
                ),
                child: Icon(kind.icon, size: AppTokens.iconSm, color: ink),
              ),
              const SizedBox(width: _gap),
              Expanded(
                // The height was measured for this text; if a font or a
                // width differs by a pixel, clip rather than overflow.
                child: ClipRect(
                  child: OverflowBox(
                    alignment: .centerLeft,
                    maxHeight: double.infinity,
                    child: Column(
                      mainAxisSize: .min,
                      crossAxisAlignment: .start,
                      children: [
                        Text(
                          message,
                          style: _titleStyle(context, ink),
                          maxLines: 2,
                          overflow: .ellipsis,
                        ),
                        if (detail != null && detail!.isNotEmpty) ...[
                          const SizedBox(height: AppTokens.space2xs),
                          Text(
                            detail!,
                            style: _detailStyle(context, ink),
                            maxLines: 3,
                            overflow: .ellipsis,
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
              ),
              // One node, a button called Close — with the ink well's tap and
              // focus merged into it (QA round 6's tree check: excluded, they
              // left a screen reader's activation doing nothing).
              MergeSemantics(
                child: Semantics(
                  button: true,
                  label: MaterialLocalizations.of(context).closeButtonLabel,
                  child: InkWell(
                    onTap: onClose,
                    customBorder: const RoundedRectangleBorder(
                      borderRadius: .all(Radius.circular(AppTokens.radiusSm)),
                    ),
                    child: SizedBox.square(
                      dimension: _close,
                      child: Icon(LucideIcons.x, size: 18, color: ink),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
