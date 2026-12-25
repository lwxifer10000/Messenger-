import 'dart:math' as math;
import 'package:material_ui/material_ui.dart';

/// Use the same artwork and short animation in every reaction preview.
/// The enclosing row or button owns the tap, including deselection.
Widget reactionIcon(String symbol, double size) => SizedBox.square(
  dimension: size,
  child: FittedBox(child: EmojiMotion(symbol, picker: true)),
);

/// The message remains Unicode. Tickers stop after a short performance and
/// a tap replays it without a network request or an attachment.
class EmojiMotion extends StatefulWidget {
  const EmojiMotion(this.symbol, {super.key, this.picker = false, this.phase});
  final String symbol;
  final bool picker;
  final int? phase;
  @override
  State<EmojiMotion> createState() => _EmojiMotionState();
}

class _EmojiMotionState extends State<EmojiMotion>
    with SingleTickerProviderStateMixin {
  late final clock = AnimationController(vsync: this);
  bool _enabled = false;

  int get cycles => widget.phase != null
      ? 3
      : widget.picker
      ? 1
      : 6;
  int get delay => (widget.phase ?? 0) * 34;

  void play() {
    if (!_enabled) return;
    final period = widget.picker
        ? (widget.phase == null ? 1550 : 1150)
        : switch (widget.symbol) {
            '😴' => 1600,
            '😂' || '🤣' || '👏' || '😡' => 930,
            '❤️' || '💕' || '🥰' || '😍' => 1240,
            _ => 1100,
          };
    clock.duration = Duration(milliseconds: cycles * period + delay);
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
      play();
    } else {
      clock.stop();
      clock.value = 0;
    }
  }

  @override
  void didUpdateWidget(EmojiMotion old) {
    super.didUpdateWidget(old);
    if (old.symbol != widget.symbol ||
        old.picker != widget.picker ||
        old.phase != widget.phase) {
      play();
    }
  }

  @override
  void dispose() {
    clock.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.symbol;
    final size = widget.picker ? 38.0 : 52.0;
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
                      // Older fonts may render one joined emoji as multiple
                      // glyphs. Keep every glyph inside the square canvas.
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Text(
                          s,
                          softWrap: false,
                          maxLines: 1,
                          textScaler: TextScaler.noScaling,
                          style: TextStyle(
                            fontSize: size * .68,
                            height: 1.04,
                            fontFamilyFallback: const ['Noto Color Emoji'],
                          ),
                        ),
                      ),
                    ),
              builder: (_, child) {
                final total = clock.duration?.inMilliseconds ?? 1;
                final timing = total > delay
                    ? ((clock.value * total - delay) / (total - delay)).clamp(
                        0.0,
                        1.0,
                      )
                    : 0.0;
                final p = timing * cycles % 1;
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
                  '💪',
                  '👌',
                  '🖕',
                  '🤌',
                  '👊',
                  '✊',
                  '🇷🇴',
                  '🦇',
                  '🥊',
                  '🎻',
                  '🪗',
                }.contains(s);
                final roll = const {'🌍', '🧭', '❄️', '🙃'}.contains(s);
                final flare = const {
                  '🔥',
                  '💋',
                  '💘',
                  '💞',
                  '🌹',
                  '💢',
                  '🥵',
                  '💌',
                  '💩',
                  '👿',
                  '🍷',
                  '🏰',
                  '🇷🇴',
                  '🌻',
                  '✨',
                  '🎉',
                  '💯',
                  '🎁',
                  '🥳',
                  '🌞',
                  '👏',
                }.contains(s);
                final jump = math.sin(p * math.pi);
                final bounce = jump * jump;
                final squash = .1 * beat * jump;
                final shake = const {
                  '🤬',
                  '😠',
                  '💢',
                  '👊',
                  '🤮',
                  '👿',
                  '🥊',
                }.contains(s);
                final float = const {
                  '💋',
                  '🫦',
                  '💞',
                  '🦇',
                  '🦋',
                  '🦅',
                  '👻',
                  '💌',
                }.contains(s);
                return CustomPaint(
                  foregroundPainter: flare ? _Expression(s, p) : null,
                  child: Transform.translate(
                    offset: Offset(
                      shake
                          ? size * .09 * math.sin(t * 5) * jump
                          : wave || roll
                          ? 0
                          : size * (float ? .105 : .055) * beat * jump,
                      -size *
                          (wave
                              ? .055 * rise
                              : float
                              ? .13 * jump
                              : .105 * bounce),
                    ),
                    child: Transform.rotate(
                      angle: roll ? t : beat * (wave ? .40 : .17),
                      alignment: wave
                          ? Alignment.bottomCenter
                          : Alignment.center,
                      child: Transform.scale(
                        scaleX: 1 + .12 * rise + squash,
                        scaleY: 1 + .12 * rise - squash,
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

Widget categoryFace(String symbol) =>
    CustomPaint(size: const Size.square(27), painter: _Expression(symbol, 0));

class _Expression extends CustomPainter {
  const _Expression(this.s, this.p);
  final String s;
  final double p;
  static const drawn = {
    '👍',
    '👎',
    '😮',
    '😀',
    '🤔',
    '🥳',
    '🤗',
    '🙃',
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
    '😎',
    '😡',
    '😱',
    '😇',
    '🥹',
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

    if (s == '👍' || s == '👎') {
      // Draw the same thumb, reversed around its centre for disapproval.
      c.translate(50, 50);
      if (s == '👎') c.rotate(math.pi);
      c.translate(0, -4 * lift);
      c.rotate(-.16 * wave);
      c.translate(-50, -50);
      final hand = Path()
        ..moveTo(23, 45)
        ..cubicTo(32, 45, 37, 37, 43, 29)
        ..cubicTo(48, 23, 47, 11, 51, 10)
        ..cubicTo(61, 7, 67, 19, 59, 38)
        ..lineTo(79, 38)
        ..cubicTo(92, 38, 92, 49, 85, 52)
        ..cubicTo(92, 55, 90, 63, 83, 65)
        ..cubicTo(89, 69, 86, 76, 80, 77)
        ..cubicTo(84, 83, 80, 89, 72, 89)
        ..lineTo(50, 89)
        ..cubicTo(36, 89, 34, 84, 23, 84)
        ..close();
      c.drawPath(
        hand,
        Paint()
          ..shader = const LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [Color(0xfffff590), Color(0xffffd239), Color(0xffff9a17)],
          ).createShader(const Rect.fromLTWH(25, 15, 62, 70)),
      );
      for (final (x, y) in [(85.0, 52.0), (83.0, 65.0), (80.0, 77.0)]) {
        curve(
          x,
          y,
          x - 6,
          y + 1,
          x - 16,
          y,
          width: 3,
          color: const Color(0xbbd57513),
        );
      }
      curve(59, 38, 57, 45, 51, 50, width: 3, color: const Color(0x99db7e09));
      curve(51, 16, 51, 27, 45, 32, width: 4, color: const Color(0xffffed8c));
      c.drawRRect(
        RRect.fromRectAndRadius(
          const Rect.fromLTWH(10, 44, 17, 42),
          const Radius.circular(6),
        ),
        fill(const Color(0xffffb925)),
      );
      curve(25, 48, 25, 66, 25, 82, width: 3, color: const Color(0xffed8b10));
      if (s == '👍') sparkle(77, 20, lift * 9);
      c.restore();
      return;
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
    final angry = s == '😡', shocked = s == '😱';
    final shake = math.sin(4 * t) * lift;
    c.translate(
      50 +
          (angry
                  ? 5
                  : laughing
                  ? 2
                  : 0) *
              shake,
      52 -
          (laughing || shocked
                  ? 8
                  : sleeping
                  ? 2
                  : 5) *
              lift,
    );
    c.rotate(
      s == '🤣'
          ? -.46 + .22 * beat
          : sleeping
          ? -.22 + wave * .08
          : .09 * wave,
    );
    if (s == '🙃') c.rotate(math.pi + wave * .24);
    final squash = (laughing ? .09 : .055) * beat;
    c.scale(1 + squash, 1 - squash);
    const ball = Rect.fromLTWH(-40, -40, 80, 80);
    c.drawOval(
      ball,
      Paint()
        ..shader = RadialGradient(
          center: const Alignment(-.28, -.43),
          radius: .79,
          colors: angry
              ? const [Color(0xffffc369), Color(0xffff7042), Color(0xffea3533)]
              : const [Color(0xfffff79b), Color(0xffffd332), Color(0xffff971c)],
          stops: const [0, .65, 1],
        ).createShader(ball),
    );
    if (s == '😇') {
      c.drawOval(
        Rect.fromCenter(
          center: Offset(0, -35 - 4 * wave),
          width: 52,
          height: 12,
        ),
        fill(const Color(0xff59c7ff))
          ..style = PaintingStyle.stroke
          ..strokeWidth = 5,
      );
    }
    if (s == '😎') curve(-31, -10, 0, -7, 31, -10);
    final blink = 1 - math.pow(math.sin(math.pi * p), 60).toDouble();
    for (final side in [-1.0, 1.0]) {
      final x = side * 15;
      oval(25 * side, 5, 16, 10, const Color(0x77ff6844));
      if (s == '😎') {
        c.drawRRect(
          RRect.fromRectAndRadius(
            Rect.fromCenter(center: Offset(x, -6), width: 26, height: 19),
            const Radius.circular(7),
          ),
          fill(const Color(0xff202336)),
        );
        final glint = x + 5 * wave;
        curve(glint - 3, -2, glint, -6, glint + 3, -10, width: 3, color: white);
      } else if (s == '🥹' || shocked) {
        oval(x, -8, 20, 20 + 3 * lift, white);
        oval(x, -8, shocked ? 8 : 17, shocked ? 10 : 18, ink);
        oval(x - 2, -11, 5, 5, white);
        if (!shocked) oval(x, -1, 15, 5 + 2 * wave, blue);
      } else if (s == '😍') {
        heart(x, -8, 12 + 2 * beat, side * .12);
      } else if (s == '🤩') {
        oval(x, -8, 19, 21, ink);
        sparkle(x, -8, 9 + beat);
      } else if (laughing ||
          s == '🤗' ||
          s == '🥳' ||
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
      if (angry) {
        curve(x - side * 8, -14 + 4 * lift, x, -17, x + side * 9, -23);
      } else if (sad) {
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
    if (s == '🤔') {
      curve(-24, -17, -17, -25, -7, -19 - 4 * lift, width: 3);
      curve(7, -15, 16, -14, 22, -18, width: 3);
      curve(-10, 14, 2, 10, 12, 11 + 3 * wave);
      c.save();
      c.translate(-7 + 3 * wave, 27 - 3 * lift);
      c.rotate(-.25);
      oval(0, 3, 33, 19, const Color(0xffed9825));
      curve(-14, -3, -5, -3, 19, -3, width: 10, color: const Color(0xffffd551));
      curve(-9, 5, -12, 1, -17, -10, width: 9, color: const Color(0xffffd551));
      c.restore();
    } else if (s == '🥳') {
      c.drawPath(
        Path()
          ..moveTo(-39, -17)
          ..lineTo(-33, -48)
          ..lineTo(-10, -31)
          ..close(),
        fill(red),
      );
      curve(-36, -32, -29, -35, -24, -39, width: 5, color: blue);
      sparkle(-32, -46, 6);
      oval(0, 13, 9, 10, ink);
      curve(3, 14, 20, 20, 34 + 7 * wave, 14, width: 7, color: red);
      curve(22, 16, 24, 17, 26, 17, width: 7, color: blue);
      sparkle(33, -24, 8 + beat);
      sparkle(44, 4, 5 + wave);
    } else if (s == '😮') {
      oval(0, 15, 15 + lift * 3, 16 + lift * 8, ink);
      oval(0, 20 + lift * 3, 9, 4, const Color(0xffbd5450));
      for (final x in [-15.0, 15.0]) {
        curve(x - 6, -20, x, -25 - 4 * lift, x + 6, -20, width: 3);
      }
    } else if (shocked) {
      oval(0, 16, 15, 16 + 10 * lift, ink);
      for (final side in [-1.0, 1.0]) {
        oval(side * 29, 21 - 8 * lift, 15, 29, const Color(0xffffe095));
      }
    } else if (angry) {
      curve(-12, 21, 0, 3 + 4 * beat, 12, 21);
    } else if (sleeping || s == '😭') {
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
    } else if (sad ||
        s == '😎' ||
        s == '🥹' ||
        s == '😊' ||
        s == '🥰' ||
        s == '😉') {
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
    if (s == '🤗') {
      for (final side in [-1.0, 1.0]) {
        c.save();
        c.translate(side * (24 - 6 * lift), 24 - 4 * lift);
        c.rotate(side * (-.4 - .2 * beat));
        oval(0, 0, 23, 20, const Color(0xffffb331));
        for (var i = -1; i <= 1; i++) {
          curve(
            i * 5.0,
            1,
            i * 5.0,
            -5,
            7.0 * i,
            -12.0 + i.abs() * 2,
            width: 5,
            color: const Color(0xffffde71),
          );
        }
        c.restore();
      }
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
