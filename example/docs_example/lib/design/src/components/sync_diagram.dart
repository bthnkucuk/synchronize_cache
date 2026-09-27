import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../colors.dart';
import '../hard_shadow.dart';
import '../tokens.dart';
import '../typography.dart';

/// Which story [AppSyncDiagram] tells.
enum AppSyncScene {
  /// One device and the server: changes go up, the others' come down.
  single,

  /// A phone, a tablet and a laptop sharing one server.
  multi,
}

/// The landing page's hero illustration: devices and a server joined by
/// ink lines, with square packets travelling along them — highlighter
/// yellow going up (push), lime coming down (pull).
///
/// It is the old site's animation, redrawn in the app's print: the same
/// scenes and timings, on paper instead of a purple glow. One ticker drives
/// it; with reduced motion on it is a still picture with the packets
/// parked halfway. It fits from 280 px wide up, so it works in a phone's
/// hero.
class AppSyncDiagram extends StatefulWidget {
  const AppSyncDiagram({super.key, this.scene = AppSyncScene.single});

  final AppSyncScene scene;

  @override
  State<AppSyncDiagram> createState() => _AppSyncDiagramState();
}

class _AppSyncDiagramState extends State<AppSyncDiagram>
    with SingleTickerProviderStateMixin {
  late final Ticker _ticker = createTicker(
    (elapsed) => _seconds.value = elapsed.inMicroseconds / 1e6,
  );
  final ValueNotifier<double> _seconds = ValueNotifier(0);
  bool _reduced = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _reduced = AppMotion.reduced(context);
    if (_reduced && _ticker.isActive) _ticker.stop();
    if (!_reduced && !_ticker.isActive) _ticker.start();
  }

  @override
  void dispose() {
    _ticker.dispose();
    _seconds.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    final typo = AppTypography.of(context);
    final single = widget.scene == AppSyncScene.single;
    final label = single ? 'Single client' : 'Multi client';
    final description = single
        ? 'This device pushes its queued changes to the server and pulls '
              'the changes made elsewhere.'
        : 'A phone, a tablet and a laptop each push their changes to one '
              'server and pull the others\'.';

    return Semantics(
      label: '$label: $description',
      excludeSemantics: true,
      child: Container(
        decoration: AppDecorations.raised(colors),
        padding: const EdgeInsets.all(AppTokens.spaceMd),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              label.toUpperCase(),
              style: typo.eyebrow.copyWith(color: colors.inkMuted),
            ),
            const SizedBox(height: AppTokens.spaceSmPlus),
            SizedBox(
              height: single ? 132 : 188,
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final geometry = _Geometry(constraints.biggest, widget.scene);
                  return Stack(
                    clipBehavior: Clip.none,
                    children: [
                      Positioned.fill(
                        child: RepaintBoundary(
                          child: CustomPaint(
                            painter: _PacketsPainter(
                              geometry: geometry,
                              colors: colors,
                              seconds: _seconds,
                              reduced: _reduced,
                            ),
                          ),
                        ),
                      ),
                      for (final (index, rect) in geometry.devices.indexed)
                        Positioned.fromRect(
                          rect: rect,
                          child: _Box(
                            icon: single
                                ? LucideIcons.smartphone
                                : const [
                                    LucideIcons.smartphone,
                                    LucideIcons.tablet,
                                    LucideIcons.laptop,
                                  ][index],
                            iconSize: geometry.iconSize,
                          ),
                        ),
                      Positioned.fromRect(
                        rect: geometry.server,
                        child: _Box(
                          icon: LucideIcons.server,
                          iconSize: geometry.iconSize,
                        ),
                      ),
                      if (single) ...[
                        Positioned(
                          left: geometry.lines[0].start.dx,
                          right:
                              constraints.maxWidth - geometry.lines[0].end.dx,
                          top: geometry.lines[0].start.dy - 24,
                          child: _LineLabel('push', typo, colors),
                        ),
                        Positioned(
                          left: geometry.lines[0].start.dx,
                          right:
                              constraints.maxWidth - geometry.lines[0].end.dx,
                          top: geometry.lines[1].start.dy + 8,
                          child: _LineLabel('pull', typo, colors),
                        ),
                      ],
                    ],
                  );
                },
              ),
            ),
            const SizedBox(height: AppTokens.spaceSmPlus),
            Wrap(
              spacing: AppTokens.spaceMd,
              runSpacing: AppTokens.spaceXs,
              children: [
                _LegendEntry(colors.accent, 'push: changes made here', typo),
                _LegendEntry(
                  colors.positive,
                  'pull: changes made elsewhere',
                  typo,
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _Box extends StatelessWidget {
  const _Box({required this.icon, required this.iconSize});

  final IconData icon;
  final double iconSize;

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    return DecoratedBox(
      decoration: AppDecorations.raised(
        colors,
        radius: AppTokens.radiusSm,
        depth: AppTokens.shadowSm,
      ),
      child: Center(
        child: Icon(icon, size: iconSize, color: colors.ink),
      ),
    );
  }
}

class _LineLabel extends StatelessWidget {
  const _LineLabel(this.text, this.typo, this.colors);

  final String text;
  final AppTypography typo;
  final AppColors colors;

  @override
  Widget build(BuildContext context) => Text(
    text.toUpperCase(),
    textAlign: TextAlign.center,
    style: typo.stamp.copyWith(color: colors.inkMuted, fontSize: 10.5),
  );
}

class _LegendEntry extends StatelessWidget {
  const _LegendEntry(this.fill, this.text, this.typo);

  final Color fill;
  final String text;
  final AppTypography typo;

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 10,
          height: 10,
          decoration: BoxDecoration(
            color: fill,
            border: Border.all(color: colors.stickerInk, width: 1.5),
          ),
        ),
        const SizedBox(width: 6),
        Flexible(
          child: Text(text, style: typo.data.copyWith(color: colors.inkMuted)),
        ),
      ],
    );
  }
}

/// A line a packet travels on, from [start] (the device) to [end] (the
/// server).
class _Line {
  const _Line(this.start, this.end);

  final Offset start;
  final Offset end;

  Offset at(double t) => Offset.lerp(start, end, t)!;
}

/// One packet: which line, which way, its cycle and its delay in seconds.
class _Packet {
  const _Packet(this.line, this.push, this.cycle, this.delay, this.still);

  final int line;
  final bool push;
  final double cycle;
  final double delay;

  /// Where it is parked when nothing may move, 0 to 1 along its way.
  final double still;
}

/// Where everything is, for a size and a scene.
class _Geometry {
  _Geometry(Size size, this.scene) {
    final width = size.width;
    final height = size.height;
    final compact = width < 340;
    iconSize = compact ? 18 : 22;
    const shadow = AppTokens.shadowSm;
    final serverSize = compact ? const Size(48, 60) : const Size(56, 68);
    server = Rect.fromLTWH(
      width - serverSize.width - shadow,
      (height - serverSize.height) / 2,
      serverSize.width,
      serverSize.height,
    );
    if (scene == AppSyncScene.single) {
      final side = compact ? 48.0 : 56.0;
      final device = Rect.fromLTWH(0, (height - side) / 2, side, side);
      devices = [device];
      final x1 = device.right + 12;
      final x2 = server.left - 12;
      final cy = height / 2;
      lines = [
        _Line(Offset(x1, cy - 12), Offset(x2, cy - 12)),
        _Line(Offset(x1, cy + 12), Offset(x2, cy + 12)),
      ];
      packets = const [
        _Packet(0, true, 3, 0, 0.3),
        _Packet(0, true, 3, 1, 0.56),
        _Packet(0, true, 3, 2, 0.82),
        _Packet(1, false, 3, 0.5, 0.3),
        _Packet(1, false, 3, 1.5, 0.56),
        _Packet(1, false, 3, 2.5, 0.82),
      ];
    } else {
      final side = compact ? 36.0 : 40.0;
      devices = [
        for (final f in const [0.18, 0.5, 0.82])
          Rect.fromLTWH(0, height * f - side / 2, side, side),
      ];
      lines = [
        for (final (index, device) in devices.indexed)
          _Line(
            Offset(device.right + 10, device.center.dy),
            Offset(server.left - 10, server.center.dy + (index - 1) * 14),
          ),
      ];
      packets = const [
        _Packet(0, true, 3.5, 0, 0.4),
        _Packet(0, false, 3.5, 0.8, 0.65),
        _Packet(1, true, 3, 0.4, 0.4),
        _Packet(1, false, 3, 1.2, 0.65),
        _Packet(2, true, 4, 0.9, 0.4),
        _Packet(2, false, 4, 2.0, 0.65),
      ];
    }
  }

  final AppSyncScene scene;
  late final double iconSize;
  late final Rect server;
  late final List<Rect> devices;
  late final List<_Line> lines;
  late final List<_Packet> packets;
}

class _PacketsPainter extends CustomPainter {
  _PacketsPainter({
    required this.geometry,
    required this.colors,
    required this.seconds,
    required this.reduced,
  }) : super(repaint: seconds);

  final _Geometry geometry;
  final AppColors colors;
  final ValueNotifier<double> seconds;
  final bool reduced;

  static const double _packet = 9;

  @override
  void paint(Canvas canvas, Size size) {
    final line = Paint()
      ..color = colors.ink.withValues(alpha: 0.35)
      ..strokeWidth = AppTokens.borderWidth
      ..strokeCap = StrokeCap.square;
    final single = geometry.scene == AppSyncScene.single;
    for (final (index, segment) in geometry.lines.indexed) {
      canvas.drawLine(segment.start, segment.end, line);
      if (single) {
        // The push line points at the server, the pull line at the device.
        final push = index == 0;
        _arrow(
          canvas,
          push ? segment.end : segment.start,
          push ? segment.end - segment.start : segment.start - segment.end,
          line,
        );
      }
    }

    final now = seconds.value;
    final outline = Paint()
      ..color = colors.stickerInk
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.5;
    for (final packet in geometry.packets) {
      final double progress;
      final double opacity;
      if (reduced) {
        progress = packet.still;
        opacity = 0.5;
      } else {
        if (now < packet.delay) continue;
        final t = ((now - packet.delay) % packet.cycle) / packet.cycle;
        progress = Curves.easeInOut.transform(t);
        opacity = t < 0.1
            ? 0.9 * t / 0.1
            : t < 0.8
            ? 0.9
            : 0.9 * (1 - t) / 0.2;
      }
      final segment = geometry.lines[packet.line];
      final center = segment.at(packet.push ? progress : 1 - progress);
      final rect = Rect.fromCenter(
        center: center,
        width: _packet,
        height: _packet,
      );
      final fill = packet.push ? colors.accent : colors.positive;
      canvas
        ..drawRect(
          rect,
          Paint()..color = fill.withValues(alpha: opacity.clamp(0.0, 1.0)),
        )
        ..drawRect(
          rect.deflate(0.75),
          outline
            ..color = colors.stickerInk.withValues(
              alpha: opacity.clamp(0.0, 1.0),
            ),
        );
    }
  }

  void _arrow(Canvas canvas, Offset tip, Offset direction, Paint paint) {
    final angle = math.atan2(direction.dy, direction.dx);
    const length = 7.0;
    for (final turn in const [2.5, -2.5]) {
      canvas.drawLine(
        tip,
        tip + Offset(math.cos(angle + turn), math.sin(angle + turn)) * length,
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(_PacketsPainter oldDelegate) =>
      oldDelegate.reduced != reduced ||
      oldDelegate.colors != colors ||
      oldDelegate.geometry.scene != geometry.scene ||
      oldDelegate.geometry.server != geometry.server;
}
