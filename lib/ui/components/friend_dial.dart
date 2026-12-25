import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import '../../translations.dart';
import '../shared_widgets.dart';

typedef Bearing = ({double meters, double degrees});
typedef DialPin = ({String id, String label, String? avatar, Bearing bearing});

Offset _polar(double degrees, double radius) =>
    Offset.fromDirection((degrees - 90) * math.pi / 180, radius);

/// Unwrap north so 359° to 1° travels two degrees.
double nextHeading(double current, double target) =>
    current + relativeTurn(current, target);

double relativeTurn(double heading, double bearing) =>
    (bearing - heading + 180) % 360 - 180;

/// Show a turn only for a trusted heading and a resolvable destination.
/// A Bluetooth or radio signal alone cannot determine a bearing.
class TurnHint extends StatelessWidget {
  const TurnHint(this.heading, this.bearing, {super.key});
  final ValueNotifier<double?> heading;
  final double? bearing;
  @override
  Widget build(BuildContext context) => ValueListenableBuilder<double?>(
    valueListenable: heading,
    builder: (context, h, _) {
      if (h == null) return const SizedBox.shrink();
      final turn = bearing == null ? null : relativeTurn(h, bearing!).round();
      final label = turn == null
          ? '${h.round() % 360}° · ${t("needleNorth")}'
          : turn.abs() <= 5
          ? t('needleAhead')
          : t(turn < 0 ? 'needleLeft' : 'needleRight', {'angle': turn.abs()});
      return Text(
        label,
        textAlign: TextAlign.center,
        style: rs(context, RipploText.rowLabel, context.rc.actionText),
      );
    },
  );
}

/// Distances in radar mode share one scale. In compass mode the selected
/// avatar sits on the rim, regardless of distance.
class FriendDial extends StatefulWidget {
  const FriendDial({
    super.key,
    required this.radar,
    required this.heading,
    required this.pins,
    required this.selected,
    required this.onPin,
    required this.me,
    required this.myPhoto,
    required this.uncertainty,
    this.live = false,
    this.compact = false,
    this.magnetic = false,
    this.active = true,
    this.proximity,
  });
  final bool live, radar, compact, magnetic, active;
  final double? proximity;
  final ValueNotifier<double?> heading;
  final List<DialPin> pins;
  final String? selected;
  final ValueChanged<String> onPin;
  final String me;
  final String? myPhoto;
  final double uncertainty;
  @override
  State<FriendDial> createState() => _FriendDialState();
}

class _FriendDialState extends State<FriendDial>
    with SingleTickerProviderStateMixin {
  late final _sweep = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 3900),
  );
  double? _angle;
  void _sync() {
    final active =
        widget.active &&
        !MediaQuery.disableAnimationsOf(context) &&
        TickerMode.valuesOf(context).enabled;
    if (active && !_sweep.isAnimating) _sweep.repeat();
    if (!active && _sweep.isAnimating) _sweep.stop();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _sync();
  }

  @override
  void didUpdateWidget(FriendDial oldWidget) {
    super.didUpdateWidget(oldWidget);
    _sync();
  }

  @override
  void dispose() {
    _sweep.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.rc;
    final target = widget.pins
        .where((p) => p.id == widget.selected)
        .firstOrNull;
    final range = widget.pins.fold<double>(
      100,
      (r, p) => math.max(r, p.bearing.meters),
    );
    final arrow = target != null && target.bearing.meters > widget.uncertainty
        ? target.bearing.degrees
        : null;
    final radar = widget.radar;
    return LayoutBuilder(
      builder: (context, box) {
        final side = math.min(
          box.maxWidth,
          widget.compact
              ? 232.0
              : (MediaQuery.sizeOf(context).height * .355).clamp(230.0, 332.0),
        );
        return Center(
          child: RepaintBoundary(
            child: Container(
              width: side,
              height: side,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: c.surface,
                border: c.outline,
                boxShadow: [
                  BoxShadow(
                    color: c.action.withValues(alpha: .09),
                    blurRadius: 26,
                    spreadRadius: 1,
                  ),
                ],
              ),
              child: ValueListenableBuilder<double?>(
                valueListenable: widget.heading,
                builder: (context, heading, _) {
                  final reduced = MediaQuery.disableAnimationsOf(context);
                  final previous = _angle;
                  _angle = heading == null
                      ? null
                      : nextHeading(previous ?? heading, heading);
                  final distance = widget.proximity;
                  final radius = distance == null
                      ? 0.0
                      : (.17 + math.log(1 + distance.clamp(0, 30)) * .175);
                  return TweenAnimationBuilder<double>(
                    tween: Tween(end: _angle ?? 0),
                    duration: Duration(
                      milliseconds:
                          reduced || previous == null || heading == null
                          ? 0
                          : 140,
                    ),
                    builder: (_, north, _) => Stack(
                      alignment: Alignment.center,
                      children: [
                        Positioned.fill(
                          child: RepaintBoundary(
                            child: TweenAnimationBuilder<double>(
                              tween: Tween(end: radius),
                              duration: Duration(
                                milliseconds: reduced || radius == 0 ? 0 : 550,
                              ),
                              curve: Curves.easeOutCubic,
                              builder: (_, ring, _) => CustomPaint(
                                painter: _Face(
                                  c,
                                  north,
                                  radar,
                                  heading != null,
                                  widget.magnetic ? null : arrow,
                                  ring,
                                  _sweep,
                                  locale.value == 'ro',
                                ),
                              ),
                            ),
                          ),
                        ),
                        if (radar && !widget.compact)
                          Avatar(
                            name: widget.me,
                            photo: widget.myPhoto,
                            size: 34,
                          ),
                        for (final pin in widget.pins)
                          if (radar || (pin == target && arrow != null))
                            TweenAnimationBuilder<Offset>(
                              key: ValueKey(pin.id),
                              duration: Duration(
                                milliseconds: widget.live && !reduced ? 350 : 0,
                              ),
                              curve: Curves.easeOutCubic,
                              tween: Tween<Offset>(
                                end: _polar(
                                  pin.bearing.degrees,
                                  side *
                                      (radar
                                          ? .385 * pin.bearing.meters / range
                                          : .32 - 13 / side),
                                ),
                              ),
                              builder: (_, delta, child) => Transform.translate(
                                offset: Offset.fromDirection(
                                  delta.direction - north * math.pi / 180,
                                  delta.distance,
                                ),
                                child: widget.live && !reduced && pin == target
                                    ? AnimatedBuilder(
                                        animation: _sweep,
                                        builder: (_, marker) => Transform.scale(
                                          scale:
                                              1 +
                                              .07 *
                                                  math.sin(
                                                    6 * math.pi * _sweep.value,
                                                  ),
                                          child: marker,
                                        ),
                                        child: child,
                                      )
                                    : child,
                              ),
                              child: Semantics(
                                label: pin.label,
                                button: true,
                                selected: pin == target,
                                child: GestureDetector(
                                  behavior: HitTestBehavior.opaque,
                                  onTap: () => widget.onPin(pin.id),
                                  child: SizedBox.square(
                                    dimension: 48,
                                    child: Center(
                                      child: DecoratedBox(
                                        decoration: BoxDecoration(
                                          shape: BoxShape.circle,
                                          color: pin == target
                                              ? c.action
                                              : c.surface2,
                                          boxShadow: const [
                                            BoxShadow(
                                              color: Color(0x39000000),
                                              blurRadius: 6,
                                              offset: Offset(0, 2),
                                            ),
                                          ],
                                        ),
                                        child: Padding(
                                          padding: const EdgeInsets.all(2.5),
                                          child: Avatar(
                                            name: pin.label,
                                            photo: pin.avatar,
                                            size: pin == target ? 34 : 26,
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                      ],
                    ),
                  );
                },
              ),
            ),
          ),
        );
      },
    );
  }
}

class _Face extends CustomPainter {
  _Face(
    this.c,
    this.heading,
    this.radar,
    this.oriented,
    this.bearing,
    this.ring,
    this.sweep,
    this.ro,
  ) : super(repaint: sweep);
  final RipploColors c;
  final double heading, ring;
  final bool radar, ro, oriented;
  final double? bearing;
  final Animation<double> sweep;
  @override
  void paint(Canvas canvas, Size size) {
    final r = size.shortestSide / 2;
    canvas.translate(size.width / 2, size.height / 2);
    final paint = Paint()..isAntiAlias = true;
    final bounds = Rect.fromCircle(center: Offset.zero, radius: r);
    final tint = c.actionText;
    paint.shader = RadialGradient(
      colors: [tint.withValues(alpha: .23), tint.withValues(alpha: .06)],
    ).createShader(bounds);
    canvas.drawCircle(Offset.zero, r * (radar ? .8 : .66), paint);
    paint.shader = null;
    paint.style = PaintingStyle.stroke;
    for (final ring in radar ? [.2, .4, .6, .8] : [.69, .96]) {
      paint.color = tint.withValues(alpha: .32);
      paint.strokeWidth = .9;
      canvas.drawCircle(Offset.zero, r * ring, paint);
    }
    if (radar) {
      final phase = sweep.value * 2 * math.pi;
      final edge = Rect.fromCircle(center: Offset.zero, radius: r * .83);
      paint
        ..strokeCap = StrokeCap.round
        ..strokeWidth = 2;
      for (var i = 0; i < 4; i++) {
        paint.color = (i.isEven ? c.ok : tint).withValues(alpha: .68);
        canvas.drawArc(
          edge,
          -phase + i * math.pi / 2,
          math.pi * .22,
          false,
          paint,
        );
      }
      for (var i = 0; i < 2; i++) {
        final progress = (sweep.value * 2 + i * .5) % 1;
        paint
          ..color = tint.withValues(alpha: .42 * (1 - progress))
          ..strokeWidth = 1.6;
        canvas.drawCircle(Offset.zero, r * (.13 + .66 * progress), paint);
      }
      canvas.save();
      canvas.rotate((sweep.value + .15) * 2 * math.pi);
      canvas.drawCircle(
        Offset.zero,
        r * .8,
        Paint()
          ..shader = SweepGradient(
            colors: [tint.withValues(alpha: 0), tint.withValues(alpha: .38)],
            stops: const [.8, 1],
          ).createShader(bounds),
      );
      canvas.drawLine(
        Offset.zero,
        Offset(r * .8, 0),
        Paint()
          ..color = tint
          ..strokeWidth = 1.5,
      );
      canvas.drawCircle(Offset(r * .8, 0), 3, Paint()..color = c.ok);
      canvas.drawCircle(
        Offset(r * .8, 0),
        6,
        Paint()..color = c.ok.withValues(alpha: .24),
      );
      canvas.restore();
    }
    // RSSI gives a range, never an azimuth. Highlight the whole ring.
    final wave = (sweep.value * 2) % 1;
    if (ring > 0) {
      final fraction = ring * (radar ? 1 : .83);
      paint
        ..style = PaintingStyle.stroke
        ..strokeWidth = r * .08
        ..color = tint.withValues(alpha: .17);
      canvas.drawCircle(Offset.zero, r * fraction, paint);
      paint
        ..strokeWidth = 2
        ..color = tint;
      canvas.drawCircle(Offset.zero, r * fraction, paint);
      paint
        ..strokeWidth = 1.5
        ..color = tint.withValues(alpha: (1 - wave) * .65);
      canvas.drawCircle(Offset.zero, r * (fraction + .065 * wave), paint);
    }
    for (var i = 0; i < 60; i++) {
      final angle = i * 6 - heading;
      final major = i % 5 == 0;
      paint
        ..strokeCap = StrokeCap.round
        ..strokeWidth = major ? 2 : 1
        ..color = (i == 0
            ? c.danger
            : major
            ? tint
            : c.text2.withValues(alpha: .36));
      canvas.drawLine(
        _polar(angle, r * (major ? .884 : .926)),
        _polar(angle, r * .957),
        paint,
      );
      if (i % 15 == 0) {
        final letter = TextPainter(
          text: TextSpan(
            text: (ro ? 'NESV' : 'NESW')[i ~/ 15],
            style: TextStyle(
              color: i == 0 ? c.danger : c.text,
              fontFamily: debugFontFamily ?? 'sans-serif',
              fontSize: r * .091,
              fontWeight: FontWeight.w600,
            ),
          ),
          textDirection: TextDirection.ltr,
        )..layout();
        letter.paint(
          canvas,
          _polar(angle, r * .793) - letter.size.center(Offset.zero),
        );
        letter.dispose();
      }
    }
    if (radar && !oriented) return;
    // The white index stays fixed to the top of the handset. The red
    // needle follows north, independently of the selected destination.
    canvas.drawPath(
      Path()
        ..moveTo(-.04 * r, -.99 * r)
        ..lineTo(.04 * r, -.99 * r)
        ..lineTo(0, -.92 * r)
        ..close(),
      Paint()..color = c.text,
    );
    if (oriented) {
      void needle(
        double degrees,
        double length,
        double width,
        Color color, {
        bool tail = false,
      }) {
        canvas.save();
        canvas.rotate(relativeTurn(heading, degrees) * math.pi / 180);
        final diamond = Path()
          ..moveTo(0, -r * length)
          ..lineTo(r * width, 0)
          ..lineTo(-r * width, 0)
          ..close();
        canvas.drawShadow(diamond, const Color(0x70000000), 4, false);
        canvas.drawPath(diamond, Paint()..color = color);
        canvas.drawPath(
          Path()
            ..moveTo(0, 0)
            ..lineTo(r * width, 0)
            ..lineTo(0, -r * length)
            ..close(),
          Paint()..color = const Color(0x30000000),
        );
        if (tail) {
          canvas.rotate(math.pi);
          canvas.drawPath(
            diamond,
            Paint()..color = c.text2.withValues(alpha: .52),
          );
        }
        canvas.restore();
      }

      needle(
        0,
        .70,
        radar ? .035 : (bearing == null ? .105 : .048),
        c.danger,
        tail: !radar,
      );
      if (bearing != null) {
        needle(bearing!, radar ? .61 : .55, radar ? .065 : .108, c.action);
      }
    }
    if (radar) return;
    canvas.drawCircle(
      Offset.zero,
      r * (.09 + wave * .19),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2
        ..color = tint.withValues(alpha: (1 - wave) * .6),
    );
    canvas.drawCircle(Offset.zero, r * .085, Paint()..color = c.surface);
    canvas.drawCircle(Offset.zero, r * .052, Paint()..color = c.action);
  }

  @override
  bool shouldRepaint(_Face old) =>
      c != old.c ||
      heading != old.heading ||
      oriented != old.oriented ||
      bearing != old.bearing ||
      ring != old.ring ||
      radar != old.radar ||
      ro != old.ro;
}
