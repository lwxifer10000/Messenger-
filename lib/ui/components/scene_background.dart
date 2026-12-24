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
  lagoon('artOcean', 0xff2ae5e2, 0xff3541fa, 0),
  berry('artPop', 0xfffd634f, 0xffb03cff, 0),
  carbon('artCarbon', 0xff8a919c, 0xff364254, 0),
  slate('artSlate', 0xff7392a8, 0xff243457, 0),

  linen('artLinen', 0xffF6BF90, 0xff98586E, 0),
  jade('artJade', 0xff68EDCA, 0xff154762, 0),
  dune('artDune', 0xffFDB45B, 0xffA4416B, 0),
  indigo('artIndigo', 0xff9389FF, 0xff3F3589, 0),
  noir('artNoir', 0xff65CBE7, 0xff524397, 1),
  forest('artForest', 0xff72F9BD, 0xff10435F, 1),
  cloud('artCloud', 0xffFFACD9, 0xff6383F9, 1),
  sunset('artSunset', 0xffFFB469, 0xffC44578, 1),
  arcade('artArcade', 0xff32F6ED, 0xff9936FF, 2),
  orbit('artOrbit', 0xffF79F65, 0xff7459F4, 2),
  warp('artWarp', 0xff61C2FF, 0xff6840DF, 2),
  cinema('artCinema', 0xffFFCC8A, 0xffD74778, 2);

  const BackdropArt(this.label, this.a, this.b, [this.intensity = 1]);
  final int intensity;
  final String label;
  final int a, b;
  bool get animated => intensity > 0;
}

/// Recheck clipping when the enclosing page changes size without scrolling.
class SceneViewport extends StatelessWidget {
  const SceneViewport({super.key, required this.child});
  final Widget child;
  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (_, box) => _SceneBounds(bounds: box, child: child),
  );
}

class _SceneBounds extends InheritedWidget {
  const _SceneBounds({required this.bounds, required super.child});
  final BoxConstraints bounds;
  @override
  bool updateShouldNotify(_SceneBounds oldWidget) => bounds != oldWidget.bounds;
}

class SceneBackground extends StatefulWidget {
  const SceneBackground(
    this.art, {
    super.key,
    this.preview = false,
    this.vivid = false,
  });
  final BackdropArt art;
  final bool preview, vivid;
  @override
  State<SceneBackground> createState() => _SceneState();
}

class _SceneState extends State<SceneBackground>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  ScrollPosition? _scroll;
  bool _visible = true, _scheduled = false;
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) => sync();
  void _check() {
    if (_scheduled || _scroll == null) return;
    _scheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _scheduled = false;
      if (!mounted || _scroll == null) return;
      final box = context.findRenderObject();
      final viewport = _scroll!.context.notificationContext?.findRenderObject();
      _visible =
          box is RenderBox &&
          box.attached &&
          box.hasSize &&
          viewport is RenderBox &&
          viewport.attached &&
          viewport.hasSize &&
          (viewport.localToGlobal(Offset.zero) & viewport.size).overlaps(
            box.localToGlobal(Offset.zero) & box.size,
          );
      sync();
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  late final clock = AnimationController(
    vsync: this,
    duration: const Duration(seconds: 18),
  );
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (widget.vivid) {
      context.dependOnInheritedWidgetOfExactType<_SceneBounds>();
    }
    final scroll = Scrollable.maybeOf(context)?.position;
    if (scroll != _scroll) {
      _scroll?.removeListener(_check);
      _scroll = scroll;
      _visible = scroll == null;
      _scroll?.addListener(_check);
    }
    _check();
    sync();
  }

  @override
  void didUpdateWidget(SceneBackground old) {
    super.didUpdateWidget(old);
    _check();
    sync();
  }

  void sync() {
    final state = WidgetsBinding.instance.lifecycleState;
    final play =
        _visible &&
        (state == null || state == AppLifecycleState.resumed) &&
        widget.art.animated &&
        !widget.preview &&
        !MediaQuery.disableAnimationsOf(context) &&
        TickerMode.valuesOf(context).enabled;
    final period = Duration(seconds: widget.art.intensity == 2 ? 9 : 18);
    if (play && (!clock.isAnimating || clock.duration != period)) {
      clock.duration = period;
      clock.repeat();
    }
    if (!play && clock.isAnimating) {
      clock.stop();
    }
  }

  @override
  void dispose() {
    _scroll?.removeListener(_check);
    WidgetsBinding.instance.removeObserver(this);
    clock.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => IgnorePointer(
    child: RepaintBoundary(
      child: CustomPaint(
        painter: _Scene(widget.art, clock, widget.preview || widget.vivid),
      ),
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
    final p = clock.value;
    const white = Color(0xfffff8dd), ink = Color(0xff100f35);
    Paint fill(Color c, double alpha) => Paint()..color = tint(c, alpha);
    void line(
      double x,
      double y,
      double x2,
      double y2,
      Color c,
      double alpha, [
      double width = .5,
    ]) {
      canvas.drawLine(
        Offset(x, y),
        Offset(x2, y2),
        fill(c, alpha)
          ..strokeWidth = width
          ..strokeCap = StrokeCap.round,
      );
    }

    void disc(double x, double y, double r, Color c, double opacity) {
      canvas.drawCircle(Offset(x, y), r, fill(c, opacity));
    }

    switch (art) {
      case BackdropArt.linen:
        for (double x = 0; x < w + h; x += 5) {
          line(x, 0, x - h, h, white, .16, .3);
          line(w - x, 0, w - x + h, h, ink, .12, .3);
        }
      case BackdropArt.jade:
      case BackdropArt.indigo:
        final rings = art == BackdropArt.jade;
        for (var i = 1; i <= 12; i++) {
          final brush = fill(i.isEven ? a : b, .24)
            ..style = PaintingStyle.stroke
            ..strokeWidth = rings ? 2 : .6;
          final radius = i * size.longestSide / u / 10;
          final center = Offset(w * .87, h * .74);
          if (rings) {
            canvas.drawCircle(center, radius, brush);
          } else {
            canvas.drawRRect(
              RRect.fromRectAndRadius(
                Rect.fromCenter(
                  center: Offset(w * .5, h * .5),
                  width: radius * 1.6,
                  height: radius * 1.6,
                ),
                const Radius.circular(12),
              ),
              brush,
            );
          }
        }
      case BackdropArt.dune:
      case BackdropArt.sunset:
        final sky = art == BackdropArt.sunset;
        disc(w * .68, h * .32 + 3 * math.sin(t), 15, white, .76);
        for (var i = 0; i < 5; i++) {
          final y = h * (.48 + i * .11);
          canvas.drawPath(
            Path()
              ..moveTo(0, y)
              ..cubicTo(
                w * .44,
                y + (i.isEven ? -28 : 23),
                w * .7,
                y + (i.isEven ? 21 : -20),
                w,
                y - 7,
              )
              ..lineTo(w, h)
              ..lineTo(0, h)
              ..close(),
            fill(i.isEven ? b : a, .46),
          );
        }
        if (sky) {
          for (var i = 0; i < 5; i++) {
            final x = w * ((p + i * .07) % 1.2) - 12,
                y = h * .21 + 7 * math.sin(t + i);
            final wing = 2 * math.cos(6 * t + i);
            line(x - 3, y - wing, x, y, ink, .7, .9);
            line(x, y, x + 3, y - wing, ink, .7, .9);
          }
          for (final x in [w * .12, w * .90]) {
            line(x, h * .24, x, h, ink, .8, 2);
            line(x - 6, h * .29, x + 6, h * .29, ink, .8, 1);
          }
          canvas.drawPath(
            Path()
              ..moveTo(w * .12, h * .29)
              ..quadraticBezierTo(w * .52, h * .56, w * .9, h * .29),
            fill(ink, .7)
              ..style = PaintingStyle.stroke
              ..strokeWidth = .5,
          );
        }
      case BackdropArt.cloud:
        disc(w * .63, h * .29, 14, white, .78);
        for (var i = 0; i < 10; i++) {
          final x = ((i * .37 + p * (1 + i % 2)) % 1) * (w + 68) - 34,
              y = h * (.19 + i * .09);
          for (var j = -2; j <= 2; j++) {
            disc(x + j * 9, y + 3 * j.abs(), 12 - j.abs() * 2, white, .56);
          }
        }
      case BackdropArt.forest:
        for (var i = 0; i < 23; i++) {
          final x = (i * 37 % 100) * w / 100,
              y = (.26 + (i * 19 % 45) / 100) * h;
          for (var j = 0; j < 3; j++) {
            final top = y + j * h * .14;
            canvas.drawPath(
              Path()
                ..moveTo(x, top)
                ..lineTo(x + 13, top + h * .35)
                ..lineTo(x - 13, top + h * .35)
                ..close(),
              fill(i.isEven ? ink : b, .46),
            );
          }
        }
        for (var i = 0; i < 28; i++) {
          final x = (i * 17 % 100) * w / 100 + 5 * math.sin(t + i),
              y = (i * 37 % 100) * h / 100 + 7 * math.sin(t * 2 + i);
          disc(x, y, 2.1, a, .18);
          disc(x, y, .75, white, .6 + .36 * math.sin(t * 5 + i));
        }
      case BackdropArt.noir:
      case BackdropArt.cinema:
        if (art == BackdropArt.cinema) {
          for (var i = 0; i < 4; i++) {
            final x = w * (.12 + i * .25),
                target = x + .36 * w * math.sin(t * 2 + i);
            canvas.drawPath(
              Path()
                ..moveTo(x, h * .8)
                ..lineTo(target - 16, 0)
                ..lineTo(target + 16, 0)
                ..close(),
              fill(white, .36),
            );
          }
        } else {
          disc(w * .26, h * .25, 12, white, .75);
          for (var i = 0; i < 58; i++) {
            final x = (i * 41.0) % w,
                y = ((i * .37 + p * 4) % 1) * (h + 12) - 6;
            line(x, y, x - 2, y + 5, a, .58, .45);
          }
        }
        for (var i = 0; i < 16; i++) {
          final x = i * w / 16, y = h * (.43 + .32 * math.sin(i * 37).abs());
          canvas.drawRect(
            Rect.fromLTWH(x, y, w / 16 + .1, h - y),
            fill(ink, .78),
          );
          for (var j = 0; j < 5; j++) {
            line(
              x + 1.5,
              y + 3 + 5 * j,
              x + w / 16 - 1.5,
              y + 3 + 5 * j,
              a,
              .48 + .4 * math.cos(3 * t + i * j),
              1,
            );
          }
        }
      case BackdropArt.arcade:
        disc(w * .5, h * .38, 22, b, .98);
        for (var i = 0; i < 6; i++) {
          line(
            w * .5 - 21,
            h * .38 + i * 3,
            w * .5 + 21,
            h * .38 + i * 3,
            a,
            .65,
            1.3,
          );
        }
        canvas.drawRect(Rect.fromLTWH(0, h * .56, w, h * .44), fill(ink, .84));
        for (var i = -10; i <= 10; i++) {
          line(w * .5 + i * w * .05, h * .56, w * .5 + i * w * .28, h, a, .5);
        }
        for (var i = 0; i < 12; i++) {
          final f = (i + (p * 5) % 1) / 12;
          final y = h * (.56 + .44 * f * f);
          line(0, y, w, y, a, math.sin(math.pi * f) * .9);
        }
      case BackdropArt.orbit:
      case BackdropArt.warp:
        final orbit = art == BackdropArt.orbit;
        for (var i = 0; i < 90; i++) {
          final angle = i * 2.4;
          final f = (i * .217 + p * (1 + i % 3)) % 1;
          final r = orbit ? (i * .217) % 1 : f * f;
          final dx = w * .74 * math.cos(angle), dy = h * .74 * math.sin(angle);
          final x = w * .5 + r * dx, y = h * .5 + r * dy;
          if (orbit) {
            disc(x, y, .6, white, .6 + .35 * math.cos(t * 2 + i));
          } else {
            line(
              x,
              y,
              x + dx * r * .24,
              y + dy * r * .24,
              i.isEven ? white : a,
              math.sin(math.pi * f) * .9,
              .45 + f,
            );
          }
        }
        if (orbit) {
          canvas.save();
          canvas.translate(w * .5, h * .5 + 4 * math.sin(t));
          canvas.rotate(-.34);
          final ring = Rect.fromCenter(
            center: Offset.zero,
            width: 84,
            height: 21,
          );
          final brush = fill(white, .86)
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.8;
          canvas.drawArc(ring, math.pi, math.pi, false, brush);
          canvas.drawCircle(
            Offset.zero,
            22,
            Paint()
              ..shader = ui.Gradient.linear(
                const Offset(-12, -16),
                const Offset(8, 21),
                [tint(a, 1), tint(b, 1)],
              ),
          );
          canvas.drawArc(ring, 0, math.pi, false, brush);
          disc(42 * math.cos(t * 2), 10.5 * math.sin(t * 2), 3, white, .96);
          canvas.restore();
        }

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
