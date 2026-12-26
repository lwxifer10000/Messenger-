import 'dart:math' as math;
import 'package:material_ui/material_ui.dart';
import '../shared_widgets.dart';

/// The motion indicates an enabled transport, never individual message traffic.
class TransportIcon extends StatelessWidget {
  const TransportIcon(this.icon, {super.key, required this.active});
  final LucideData icon;
  final bool active;

  @override
  Widget build(BuildContext context) {
    if (!active ||
        MediaQuery.disableAnimationsOf(context) ||
        !TickerMode.valuesOf(context).enabled) {
      return RIconFrame(icon);
    }
    return _RunningIcon(
      icon,
      SettingsStyle.tint(context, icon),
      context.rc.light,
    );
  }
}

class _RunningIcon extends StatefulWidget {
  const _RunningIcon(this.icon, this.ink, this.light);
  final LucideData icon;
  final Color ink;
  final bool light;

  @override
  State<_RunningIcon> createState() => _RunningIconState();
}

class _RunningIconState extends State<_RunningIcon>
    with SingleTickerProviderStateMixin {
  late final clock = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 3200),
  )..repeat();
  @override
  void dispose() {
    clock.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => RepaintBoundary(
    child: CustomPaint(
      size: const Size.square(kIconFrameSize),
      painter: _TransportPainter(clock, widget.icon, widget.ink, widget.light),
    ),
  );
}

class _TransportPainter extends CustomPainter {
  _TransportPainter(this.clock, this.icon, this.ink, this.light)
    : super(repaint: clock);
  final Animation<double> clock;
  final LucideData icon;
  final Color ink;
  final bool light;

  @override
  bool shouldRepaint(_TransportPainter old) =>
      old.icon != icon ||
      old.ink != ink ||
      old.light != light ||
      old.clock != clock;

  @override
  void paint(Canvas canvas, Size size) {
    const center = Offset(12, 12);
    const turn = math.pi * 2;
    final t = clock.value;
    final angle = turn * t;
    final pulse = .5 - .5 * math.cos(angle * 2);
    final hot = Color.lerp(
      ink,
      light ? const Color(0xff061635) : const Color(0xffffffff),
      .86,
    )!;
    final rect = Offset.zero & size;
    final tile = RRect.fromRectAndRadius(
      rect.deflate(.6),
      const Radius.circular(kIconFrameRadius),
    );
    canvas.drawRRect(
      tile,
      Paint()
        ..shader = RadialGradient(
          radius: .76,
          colors: [
            ink.withValues(alpha: (light ? .12 : .21) + .09 * pulse),
            ink.withValues(alpha: .06),
          ],
        ).createShader(rect),
    );
    canvas.drawRRect(
      tile,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.1
        ..shader = SweepGradient(
          transform: GradientRotation(angle),
          colors: [
            ink.withValues(alpha: .18),
            ink,
            hot,
            ink.withValues(alpha: .18),
            ink.withValues(alpha: .18),
            ink,
            ink.withValues(alpha: .18),
          ],
          stops: const [0, .17, .21, .25, .5, .7, 1],
        ).createShader(rect),
    );
    canvas.save();
    canvas.translate(size.width / 2, size.height / 2);
    final scale = kIconFrameGlyph / 24;
    canvas.scale(scale);
    canvas.translate(-12, -12);
    final glyph = LucidePainter.pathOf(icon);
    final stroke = Paint()
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    if (!light) {
      canvas.drawPath(
        glyph,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 3
          ..color = ink.withValues(alpha: .22 + .18 * pulse)
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 2.1),
      );
    }
    canvas.drawPath(
      glyph,
      stroke
        ..strokeWidth = kIconStroke
        ..shader = SweepGradient(
          transform: GradientRotation(angle * 2),
          colors: [ink, hot, ink, ink],
          stops: const [0, .14, .28, 1],
        ).createShader(const Rect.fromLTWH(0, 0, 24, 24)),
    );
    stroke.shader = null;

    void spark(Offset pos, double r) {
      canvas.drawCircle(
        pos,
        r * 2.35,
        Paint()..color = ink.withValues(alpha: .24),
      );
      canvas.drawCircle(pos, r, Paint()..color = hot);
    }

    if (icon == LucideIcons.simplexChat) {
      // A packet traces the bubble, then the X lights up.
      final trace = _bubble;
      spark(trace.getTangentForOffset(trace.length * t)!.position, 1.55);
      final radius = 3.1 + 1.4 * pulse;
      for (final sign in [-1, 1]) {
        final d = Offset(radius, sign * radius);
        const mid = Offset(12, 11.5);
        canvas.drawLine(
          mid - d,
          mid + d,
          stroke
            ..color = Color.lerp(ink, hot, pulse)!
            ..strokeWidth = 2,
        );
      }
    } else if (icon == LucideIcons.nostrRelays) {
      for (var i = 0; i < 4; i++) {
        final travel = (t * 2 + i * .25) % 1;
        final dir = Offset.fromDirection(i * turn / 4);
        spark(center + dir * (8 * math.sin(math.pi * travel)), 1.6);
      }
    } else if (icon == LucideIcons.bramblePeers) {
      // Alternating pulses between handsets.
      final x = 12 - 6.5 * math.cos(angle * 2);
      for (final y in [10.0, 13.0, 16.0]) {
        spark(Offset(x, y), y == 13 ? 1.55 : .85);
      }
    } else if (icon == LucideIcons.torLayers) {
      for (var i = 0; i < 3; i++) {
        final phase = (t + i / 3) % 1;
        canvas.drawCircle(
          const Offset(12, 14),
          2 + 12 * phase,
          stroke
            ..strokeWidth = 1.35
            ..color = ink.withValues(alpha: .85 * (1 - phase)),
        );
      }
      spark(const Offset(12, 13.5), 1.2 + pulse);
    }
    canvas.restore();
  }

  static final _bubble = LucidePainter.pathOf(
    LucideIcons.simplexChat,
  ).computeMetrics().first;
}
