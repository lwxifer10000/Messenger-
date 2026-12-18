import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import '../../translations.dart';
import '../shared_widgets.dart';

typedef Bearing = ({double meters, double degrees});
typedef DialPin = ({String id, String label, String? avatar, Bearing bearing});

Offset _polar(double degrees, double radius) =>
    Offset.fromDirection((degrees - 90) * math.pi / 180, radius);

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
  });
  final bool radar;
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
    duration: const Duration(seconds: 6),
  );
  void _sync() {
    final active =
        widget.radar &&
        widget.pins.isNotEmpty &&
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
          (MediaQuery.sizeOf(context).height * .355).clamp(230.0, 332.0),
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
                  final north = heading ?? 0;
                  return Stack(
                    alignment: Alignment.center,
                    children: [
                      Positioned.fill(
                        child: RepaintBoundary(
                          child: CustomPaint(
                            painter: _Face(
                              c,
                              north,
                              radar,
                              arrow,
                              _sweep,
                              locale.value == 'ro',
                            ),
                          ),
                        ),
                      ),
                      if (radar)
                        Avatar(
                          name: widget.me,
                          photo: widget.myPhoto,
                          size: 34,
                        ),
                      for (final pin in widget.pins)
                        if (radar || (pin == target && arrow != null))
                          Transform.translate(
                            offset: _polar(
                              pin.bearing.degrees - north,
                              side *
                                  (radar
                                      ? .385 * pin.bearing.meters / range
                                      : .334),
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
  _Face(this.c, this.heading, this.radar, this.bearing, this.sweep, this.ro)
    : super(repaint: radar ? sweep : null);
  final RipploColors c;
  final double heading;
  final bool radar, ro;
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
      canvas.restore();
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
    if (radar) return;
    if (bearing != null) {
      canvas.save();
      canvas.rotate((bearing! - heading) * math.pi / 180);
      final diamond = Path()
        ..moveTo(0, -r * .61)
        ..lineTo(r * .125, 0)
        ..lineTo(-r * .125, 0)
        ..close();
      canvas.drawShadow(diamond, const Color(0x70000000), 5, false);
      canvas.drawPath(diamond, Paint()..color = c.action);
      canvas.drawPath(
        Path()
          ..moveTo(0, 0)
          ..lineTo(r * .125, 0)
          ..lineTo(0, -r * .61)
          ..close(),
        Paint()..color = const Color(0x24000000),
      );
      canvas.rotate(math.pi);
      canvas.drawPath(diamond, Paint()..color = c.text2.withValues(alpha: .44));
      canvas.restore();
    }
    canvas.drawCircle(Offset.zero, r * .085, Paint()..color = c.surface);
    canvas.drawCircle(Offset.zero, r * .052, Paint()..color = c.action);
  }

  @override
  bool shouldRepaint(_Face old) =>
      c != old.c ||
      heading != old.heading ||
      bearing != old.bearing ||
      radar != old.radar ||
      ro != old.ro;
}
