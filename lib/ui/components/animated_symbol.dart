import 'dart:math' as math;
import 'package:material_ui/material_ui.dart';

/// The message remains Unicode. Tickers stop after a short performance and
/// a tap replays it without a network request or an attachment.
class EmojiMotion extends StatefulWidget {
  const EmojiMotion(this.symbol, {super.key, this.picker = false});
  final String symbol;
  final bool picker;
  @override
  State<EmojiMotion> createState() => _EmojiMotionState();
}

class _EmojiMotionState extends State<EmojiMotion>
    with SingleTickerProviderStateMixin {
  late final clock = AnimationController(vsync: this);
  bool _enabled = false;

  void play() {
    if (!_enabled) return;
    clock.forward(from: 0);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final on =
        !MediaQuery.disableAnimationsOf(context) &&
        TickerMode.valuesOf(context).enabled;
    if (_enabled == on) return;
    _enabled = on;
    if (on) {
      clock.duration = Duration(milliseconds: widget.picker ? 1550 : 4650);
      play();
    } else {
      clock.stop();
      clock.value = 0;
    }
  }

  @override
  void didUpdateWidget(EmojiMotion old) {
    super.didUpdateWidget(old);
    if (old.symbol != widget.symbol) play();
  }

  @override
  void dispose() {
    clock.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.symbol;
    final size = widget.picker ? 38.0 : 84.0;
    final drawn = _Expression.drawn.contains(s);
    return Semantics(
      label: s,
      button: !widget.picker && _enabled,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.picker || !_enabled ? null : play,
        child: RepaintBoundary(
          child: SizedBox.square(
            dimension: size,
            child: AnimatedBuilder(
              animation: clock,
              child: drawn
                  ? null
                  : ExcludeSemantics(
                      child: Center(
                        child: Text(
                          s,
                          textScaler: TextScaler.noScaling,
                          style: TextStyle(fontSize: size * .68, height: 1.04),
                        ),
                      ),
                    ),
              builder: (_, child) {
                final p = clock.value * (widget.picker ? 1 : 3) % 1;
                final t = p * math.pi * 2;
                final beat = math.sin(t * 2);
                final rise = math.sin(t).abs();
                if (drawn) return CustomPaint(painter: _Expression(s, p));
                final wave = const {
                  '👋',
                  '👏',
                  '🙌',
                  '✌️',
                  '🤞',
                  '👍',
                  '👎',
                  '💪',
                  '👌',
                }.contains(s);
                final roll = const {'🌍', '🧭', '❄️', '🙃'}.contains(s);
                final flare = const {
                  '🔥',
                  '✨',
                  '🎉',
                  '💯',
                  '🎁',
                  '🥳',
                  '🌞',
                  '👏',
                  '👍',
                }.contains(s);
                return CustomPaint(
                  foregroundPainter: flare ? _Expression(s, p) : null,
                  child: Transform.translate(
                    offset: Offset(0, -size * .09 * rise),
                    child: Transform.rotate(
                      angle: roll ? t : beat * (wave ? .32 : .13),
                      alignment: wave
                          ? Alignment.bottomCenter
                          : Alignment.center,
                      child: Transform.scale(
                        scale: 1 + .12 * rise,
                        child: child,
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
        ),
      ),
    );
  }
}

class _Expression extends CustomPainter {
  const _Expression(this.s, this.p);
  final String s;
  final double p;
  static const drawn = {
    '😀',
    '😄',
    '😂',
    '🤣',
    '🥰',
    '😊',
    '😍',
    '😘',
    '😴',
    '😢',
    '😭',
    '😅',
    '😉',
    '🤩',
    '😋',
    '❤️',
    '💕',
  };
  static const ink = Color(0xff57242b),
      red = Color(0xfffa325d),
      white = Color(0xfffffff8),
      blue = Color(0xff2eabff);
  static const tau = math.pi * 2;
  @override
  bool shouldRepaint(_Expression old) => old.s != s || old.p != p;

  @override
  void paint(Canvas c, Size size) {
    c.save();
    c.scale(size.width / 100);
    final t = p * tau,
        wave = math.sin(t),
        beat = math.sin(2 * t),
        lift = wave.abs();
    Paint fill(Color color) => Paint()
      ..color = color
      ..isAntiAlias = true;
    void oval(double x, double y, double w, double h, Color color) =>
        c.drawOval(
          Rect.fromCenter(center: Offset(x, y), width: w, height: h),
          fill(color),
        );
    void curve(
      double x,
      double y,
      double a,
      double b,
      double u,
      double v, {
      double width = 4,
      Color color = ink,
    }) => c.drawPath(
      Path()
        ..moveTo(x, y)
        ..quadraticBezierTo(a, b, u, v),
      fill(color)
        ..style = PaintingStyle.stroke
        ..strokeCap = StrokeCap.round
        ..strokeWidth = width,
    );
    void heart(double x, double y, double r, double angle) {
      c.save();
      c.translate(x, y);
      c.rotate(angle);
      c.scale(r);
      final path = Path()
        ..moveTo(0, .92)
        ..cubicTo(-.25, .7, -1, .19, -1, -.34)
        ..cubicTo(-1, -.95, -.31, -1.06, 0, -.55)
        ..cubicTo(.31, -1.06, 1, -.95, 1, -.34)
        ..cubicTo(1, .19, .25, .7, 0, .92);
      c.drawPath(
        path,
        Paint()
          ..shader = const LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [Color(0xffff7187), red, Color(0xffc80e49)],
          ).createShader(const Rect.fromLTWH(-1, -1, 2, 2)),
      );
      oval(-.57, -.52, .32, .18, white);
      c.restore();
    }

    void sparkle(double x, double y, double r) {
      c.save();
      c.translate(x, y);
      c.rotate(t);
      final path = Path();
      for (var i = 0; i < 8; i++) {
        final a = i * tau / 8, h = i.isEven ? r : r * .3;
        if (i == 0) {
          path.moveTo(h, 0);
        } else {
          path.lineTo(h * math.cos(a), h * math.sin(a));
        }
      }
      c.drawPath(path..close(), fill(const Color(0xffffcc39)));
      c.restore();
    }

    if (!drawn.contains(s) || s == '❤️' || s == '💕') {
      if (s == '❤️') heart(50, 53, 33 + 7 * lift, wave * .12);
      if (s == '💕') {
        heart(36 + 7 * wave, 62 - 6 * beat, 24 + 4 * lift, -.22);
        heart(69 - 7 * wave, 30 + 6 * beat, 17 + 4 * lift, .28);
      }
      for (var i = 0; i < 6; i++) {
        final a = i * tau / 6 + .18 * wave;
        sparkle(
          50 + 42 * math.cos(a),
          50 + 42 * math.sin(a),
          6 * math.sin(t + i).abs(),
        );
      }
      c.restore();
      return;
    }
    final laughing = s == '😂' || s == '🤣' || s == '😄' || s == '😅';
    final sad = s == '😢' || s == '😭',
        sleeping = s == '😴',
        love = s == '😍' || s == '🥰';
    c.translate(50, 52 - (laughing ? 7 : 3) * lift);
    c.rotate(
      s == '🤣'
          ? -.46 + .22 * beat
          : sleeping
          ? -.22 + wave * .08
          : .09 * wave,
    );
    c.scale(1 + .035 * beat, 1 - .045 * beat);
    const ball = Rect.fromLTWH(-40, -40, 80, 80);
    c.drawOval(
      ball,
      Paint()
        ..shader = const RadialGradient(
          center: Alignment(-.28, -.43),
          radius: .79,
          colors: [Color(0xfffff79b), Color(0xffffd332), Color(0xffff971c)],
          stops: [0, .65, 1],
        ).createShader(ball),
    );
    final blink = 1 - math.pow(math.sin(math.pi * p), 60).toDouble();
    for (final side in [-1.0, 1.0]) {
      final x = side * 15;
      oval(25 * side, 5, 16, 10, const Color(0x77ff6844));
      if (s == '😍') {
        heart(x, -8, 12 + 2 * beat, side * .12);
      } else if (s == '🤩') {
        oval(x, -8, 19, 21, ink);
        sparkle(x, -8, 9 + beat);
      } else if (laughing ||
          s == '😊' ||
          s == '🥰' ||
          s == '😭' ||
          sleeping ||
          ((s == '😉' || s == '😘') && side > 0)) {
        curve(x - 7, -5, x, sleeping ? 1 : -18 - 3 * lift, x + 7, -5);
      } else {
        oval(x, -7, 8, 2 + 14 * blink, ink);
        oval(x - 1, -10, 3, 3 * blink, white);
      }
      if (sad) {
        curve(x - 7, -20 + side * 3, x, -19, x + 7, -20 - side * 3, width: 3);
      }
      if (s == '😂' ||
          s == '🤣' ||
          s == '😭' ||
          (s == '😢' && side > 0) ||
          (s == '😅' && side < 0)) {
        final a = (p * 2 + (side > 0 ? .5 : 0)) % 1;
        final r = math.sin(a * math.pi);
        final dx = side * (21 + (laughing ? 19 : 5) * a), dy = 1 + 25 * a;
        oval(dx, dy, 11 * r, 18 * r, blue);
        oval(dx - 1, dy - 3, 4 * r, 5 * r, white);
      }
    }
    if (sleeping || s == '😭') {
      oval(0, 16, sleeping ? 10 : 17, 14 + 5 * wave, ink);
      if (sleeping) {
        for (var i = 0; i < 2; i++) {
          final a = (p + i * .5) % 1;
          c.save();
          c.translate(27 + 10 * a, -20 - 16 * a);
          c.scale(math.sin(a * math.pi));
          c.drawPath(
            Path()
              ..moveTo(-5, -6)
              ..lineTo(5, -6)
              ..lineTo(-5, 6)
              ..lineTo(5, 6),
            fill(const Color(0xff5a76ed))
              ..strokeWidth = 3
              ..style = PaintingStyle.stroke,
          );
          c.restore();
        }
      }
    } else if (s == '😘') {
      curve(-4, 7, 10, 9, 0, 13);
      curve(0, 13, 10, 17, -4, 20);
      heart(17 + 15 * p, 16 - 20 * p, 13 * math.sin(p * math.pi), .12);
    } else if (sad || s == '😊' || s == '🥰' || s == '😉') {
      curve(-12, sad ? 20 : 11, 0, sad ? 7 : 24 + 4 * beat, 12, sad ? 20 : 11);
    } else {
      final w = laughing ? 23.0 : 19.0;
      final mouth = Path()
        ..moveTo(-w, 7)
        ..quadraticBezierTo(0, 12, w, 7)
        ..cubicTo(w - 3, 32 + 6 * beat, -w + 3, 32 + 6 * beat, -w, 7);
      c.drawPath(mouth, fill(ink));
      c.save();
      c.clipPath(mouth);
      oval(0, 8, 2 * w - 4, 10, white);
      oval(0, 28 + 3 * beat, 28, 15, red);
      c.restore();
      if (s == '😋') oval(6, 23 + 3 * beat, 16, 16, red);
    }
    if (s == '🥰') {
      heart(-30, -27, 10 + beat, -.3);
      heart(33, -16, 11 - beat, .3);
      heart(23, 29, 9 + beat, .2);
    }
    if (love || s == '🤩') sparkle(20, -32, 6 * lift);
    c.restore();
  }
}
