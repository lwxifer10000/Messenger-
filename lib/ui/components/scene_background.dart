import 'dart:math' as math;
import 'dart:ui' as ui;
import 'package:material_ui/material_ui.dart';

enum BackdropArt {
  aurora('artSky', 0xff13d7ab, 0xff8069fa),
  pulse('artNeon', 0xffff5693, 0xff6a69ff),
  sakura('artSakura', 0xffff91ba, 0xff8857de),
  peaks('artMoon', 0xffffb664, 0xff5559ce),
  love('artLove', 0xffff7097, 0xffce507b),
  candy('artCandy', 0xff63eced, 0xfffd83dd),
  lagoon('artOcean', 0xff2ae5e2, 0xff3541fa),
  berry('artPop', 0xfffd634f, 0xffb03cff),
  carbon('artCarbon', 0xff8a919c, 0xff364254),
  slate('artSlate', 0xff7392a8, 0xff243457);

  const BackdropArt(this.label, this.a, this.b);
  final String label;
  final int a, b;
  bool get animated => index < 6;
}

class SceneBackground extends StatefulWidget {
  const SceneBackground(this.art, {super.key, this.preview = false});
  final BackdropArt art;
  final bool preview;
  @override
  State<SceneBackground> createState() => _SceneState();
}

class _SceneState extends State<SceneBackground>
    with SingleTickerProviderStateMixin {
  late final clock = AnimationController(
    vsync: this,
    duration: const Duration(seconds: 18),
  );
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    sync();
  }

  @override
  void didUpdateWidget(SceneBackground old) {
    super.didUpdateWidget(old);
    sync();
  }

  void sync() {
    final play =
        widget.art.animated &&
        !widget.preview &&
        !MediaQuery.disableAnimationsOf(context) &&
        TickerMode.valuesOf(context).enabled;
    if (play && !clock.isAnimating) {
      clock.repeat();
    }
    if (!play && clock.isAnimating) {
      clock.stop();
    }
  }

  @override
  void dispose() {
    clock.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => IgnorePointer(
    child: RepaintBoundary(
      child: CustomPaint(painter: _Scene(widget.art, clock, widget.preview)),
    ),
  );
}

class _Scene extends CustomPainter {
  _Scene(this.art, this.clock, this.preview) : super(repaint: clock);
  final BackdropArt art;
  final Animation<double> clock;
  final bool preview;
  @override
  bool shouldRepaint(_Scene old) => old.art != art || old.preview != preview;
  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    canvas.save();
    canvas.clipRect(Offset.zero & size);
    final u = size.shortestSide / 100;
    canvas.scale(u);
    final w = size.width / u, h = size.height / u;
    final a = Color(art.a), b = Color(art.b);
    final t = clock.value * math.pi * 2;
    Color tint(Color c, double k) =>
        c.withValues(alpha: k * (preview ? 1 : .32));
    final bg = Paint()
      ..shader = ui.Gradient.linear(
        Offset.zero,
        Offset(w, h),
        [tint(a, .60), tint(b, .38), tint(b, .09)],
        const [0, .5, 1],
      );
    canvas.drawRect(Rect.fromLTWH(0, 0, w, h), bg);
    switch (art) {
      case BackdropArt.aurora:
      case BackdropArt.pulse:
        for (var i = 0; i < 4; i++) {
          final y = h * (.18 + i * .105);
          final path = Path()
            ..moveTo(-5, y)
            ..cubicTo(
              w * .25,
              y + 30 * math.sin(t + i),
              w * .68,
              y - 38 * math.cos(t + i),
              w + 5,
              y - 7,
            )
            ..lineTo(w + 5, y + 55)
            ..lineTo(-5, y + 55)
            ..close();
          final c = i.isEven ? a : b;
          canvas.drawPath(
            path,
            Paint()
              ..shader = ui.Gradient.linear(
                Offset(0, y - 16),
                Offset(0, y + 35),
                [tint(c, .73), tint(c, 0)],
              ),
          );
        }
      case BackdropArt.peaks:
      case BackdropArt.sakura:
        canvas.drawCircle(
          Offset(.73 * w, h * .27 + 3 * math.sin(t)),
          17,
          Paint()..color = tint(const Color(0xffffebbd), .9),
        );
        for (var i = 0; i < 3; i++) {
          final y = h * (.45 + .16 * i);
          final ridge = Path()..moveTo(0, h);
          for (var j = 0; j <= 12; j++) {
            ridge.lineTo(w * j / 12, y + 14 * math.sin(j * 1.07 + i * 4));
          }
          canvas.drawPath(
            ridge
              ..lineTo(w, h)
              ..close(),
            Paint()..color = tint(b, .34 + i * .19),
          );
        }
        for (var i = 0; i < 27; i++) {
          final petal = art == BackdropArt.sakura;
          final x = (i * 37.0 + 5 * math.sin(t + i)) % w,
              y = (i * 53.0 + (petal ? clock.value * h : 0)) % h;
          canvas.drawOval(
            Rect.fromCenter(
              center: Offset(x, y),
              width: petal ? 3 : .8,
              height: petal ? 1.6 : .8,
            ),
            Paint()
              ..color = tint(
                petal ? a : const Color(0xffffffff),
                .75 + .22 * math.sin(t + i),
              ),
          );
        }
      case BackdropArt.love:
      case BackdropArt.candy:
        for (var i = 0; i < 24; i++) {
          canvas.save();
          canvas.translate((i * 37.0) % w, (i * 49.0 - clock.value * h) % h);
          canvas.rotate(.45 * math.sin(i + t));
          canvas.scale(.4 + (i % 4) * .26);
          final paint = Paint()..color = tint(i.isEven ? a : b, .58);
          if (art == BackdropArt.love) {
            canvas.drawPath(
              Path()
                ..moveTo(0, 5)
                ..cubicTo(-12, -3, -4, -8, 0, -3)
                ..cubicTo(4, -8, 12, -3, 0, 5),
              paint,
            );
          } else {
            canvas.drawRRect(
              RRect.fromLTRBR(-6, -2, 6, 2, const Radius.circular(2)),
              paint,
            );
          }
          canvas.restore();
        }
      case BackdropArt.lagoon:
      case BackdropArt.berry:
        for (final (x, y, c) in [(.15, .16, b), (.9, .52, a), (.3, .9, b)]) {
          final center = Offset(x * w, y * h);
          canvas.drawCircle(
            center,
            78,
            Paint()
              ..shader = ui.Gradient.radial(center, 78, [
                tint(c, .95),
                tint(c, 0),
              ]),
          );
        }
      case BackdropArt.carbon:
      case BackdropArt.slate:
        for (double x = -h; x < w; x += art == BackdropArt.carbon ? 5 : 28) {
          canvas.drawLine(
            Offset(x, 0),
            Offset(x + h, h),
            Paint()
              ..strokeWidth = (art == BackdropArt.carbon ? .35 : 12.0)
              ..color = tint(a, .23),
          );
        }
    }
    canvas.restore();
  }
}
