part of 'portraits.dart';

// Coordinates are in the same 100-unit circle as the JPEG and zoom renderer.
void _paintStudio(Canvas c, int n, double phase) {
  const ink = Color(0xff201934),
      white = Color(0xfffffaf0),
      gold = Color(0xffffd15b),
      pink = Color(0xffff6581),
      mint = Color(0xff65fff1);
  final tone = Color(
    const [
      0xff44c7ff,
      0xffff854d,
      0xffb18aff,
      0xffff4878,
      0xffeba759,
      0xffb673ff,
      0xff3adbc4,
      0xfffa6388,
      0xff537eff,
      0xfff279ac,
      0xffff933c,
      0xff8e64ef,
      0xff45e5fe,
      0xff84e34f,
      0xff719fff,
      0xfff45a37,
      0xff47cfb6,
      0xfff59b4f,
      0xff65c7ff,
      0xffed81c9,
      0xffe89c41,
      0xff29bedf,
      0xffb978ff,
      0xff51489e,
      0xffff684f,
      0xff2dc8bf,
      0xff63a8fa,
      0xfffc3875,
      0xffffa96d,
      0xff3cd7ab,
      0xff76a7ef,
      0xffff77b9,
      0xff88a4ae,
      0xffd376f9,
      0xffec8e33,
      0xff6682eb,
      0xff508ae6,
      0xffee475a,
      0xfffa93cc,
      0xff46e6bf,
      0xff8c75e8,
      0xff40b8fc,
      0xfffe8531,
      0xffb15de5,
      0xff654dfa,
      0xff42afa2,
      0xfff253bc,
      0xff7e78f3,
      0xff44d0ff,
      0xffffb729,
      0xffd42d56,
      0xff76b15e,
      0xff81bbfc,
      0xfff38038,
      0xff61d3b5,
      0xfff56599,
      0xffe3a976,
      0xffe95448,
      0xfffcd549,
      0xff91d455,
    ][n],
  );
  final face = Color(
    const [
      0xffaa6146,
      0xffe99461,
      0xff72f1cf,
      0xffff8345,
      0xfffaba89,
      0xffd5b2de,
      0xff93513d,
      0xffbf704e,
      0xfff2ae79,
      0xffffeddd,
      0xffab6044,
      0xfff5bcac,
      0xff27234d,
      0xff91fa83,
      0xff333056,
      0xfffe6c65,
      0xfffff5df,
      0xff9aec63,
      0xffffb3cc,
      0xffffce4d,
      0xffbd7040,
      0xff78edd8,
      0xff9e84ff,
      0xff46344e,
      0xffad593d,
      0xff4095ab,
      0xffffc195,
      0xfff1a457,
      0xff994832,
      0xffdba276,
      0xffffc28d,
      0xff9b523a,
      0xfff3b688,
      0xff884834,
      0xffdc8354,
      0xffeeb995,
      0xffedab7c,
      0xff9f563d,
      0xfffbc6aa,
      0xffc9744b,
      0xffe8efff,
      0xffa45b40,
      0xffffb580,
      0xffefa58a,
      0xff3c3062,
      0xff687787,
      0xff64ffef,
      0xffffbb8e,
      0xffffd2aa,
      0xff8c4cab,
      0xff29234a,
      0xffa9e764,
      0xffffe1ea,
      0xffffb936,
      0xff76cad6,
      0xffb29bc9,
      0xffe4a570,
      0xffed5950,
      0xffffc457,
      0xffb4f883,
    ][n],
  );
  final t = phase * math.pi * 2;
  final sway = math.sin(t), hop = math.sin(2 * t), flutter = math.sin(4 * t);
  final dark = Color.lerp(tone, ink, .68)!;
  final light = Color.lerp(tone, white, .60)!;
  void oval(double x, double y, double w, double h, Color color) => c.drawOval(
    Rect.fromCenter(center: Offset(x, y), width: w, height: h),
    Paint()..color = color,
  );
  void dot(double x, double y, double r, Color color) =>
      oval(x, y, r * 2, r * 2, color);
  void pill(double x, double y, double w, double h, double r, Color color) =>
      c.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromCenter(center: Offset(x, y), width: w, height: h),
          Radius.circular(r),
        ),
        Paint()..color = color,
      );
  void shape(Path path, Color color) =>
      c.drawPath(path, Paint()..color = color);
  void stroke(Path path, double width, Color color) => c.drawPath(
    path,
    Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeWidth = width,
  );
  void arc(double x, double y, double dx, double dy, double w, Color color) =>
      stroke(
        Path()
          ..moveTo(x - dx, y)
          ..quadraticBezierTo(x, y + dy, x + dx, y),
        w,
        color,
      );
  void star(double x, double y, double r, Color color) {
    final path = Path()..moveTo(x, y - r);
    for (int i = 1; i < 8; i++) {
      final a = math.pi * i / 4, len = i.isEven ? r : r * .35;
      path.lineTo(x + len * math.sin(a), y - len * math.cos(a));
    }
    shape(path..close(), color);
  }

  void sides(void Function(double s) draw) {
    for (final s in [-1.0, 1.0]) {
      c.save();
      c.scale(s, 1);
      draw(s);
      c.restore();
    }
  }

  c.drawPaint(
    Paint()
      ..shader = ui.Gradient.linear(
        const Offset(20, 0),
        const Offset(75, 94),
        [light, tone, dark],
        const [0, .5, 1],
      ),
  );
  c.translate(50, 50);
  // Every collection has a different motion motif. All phases loop seamlessly.
  final genre = Portrait.studioCategory(n + Portrait.studioStart);
  for (var i = 0; i < 9; i++) {
    final a = i * math.pi * 2 / 9 + .26 * sway;
    final beat = math.sin(i + t * 2);
    final r = 41 + 3 * beat;
    final x = r * math.cos(a), y = r * math.sin(a);
    switch (genre) {
      case 0:
        star(x, y, 3.6 + 1.6 * math.cos(i + t * 3), white);
      case 1:
        final glow = white.withValues(alpha: .28 + .14 * beat);
        dot(x, y, 5 + 2 * beat, glow);
        dot(x - 2, y - 2, 1.3, white);
      case 2:
        final d = Offset(math.cos(a), math.sin(a));
        final base = Offset(-d.dy, d.dx) * 2.1;
        final outer = d * 52;
        final tip = d * (29 + beat * 8);
        shape(
          Path()
            ..moveTo(tip.dx, tip.dy)
            ..lineTo(outer.dx + base.dx, outer.dy + base.dy)
            ..lineTo(outer.dx - base.dx, outer.dy - base.dy),
          white.withValues(alpha: .76),
        );
      case 3:
        final side = 4 + beat * 2;
        pill(x, y, side, side, .6, i.isEven ? white : mint);
        if (i.isEven) {
          pill(x - side, y + side, side * .6, side * .6, .5, light);
        }
      case 4:
        final radius = 4 + beat * 2;
        c.drawCircle(
          Offset(x, y),
          radius,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.1
            ..color = white.withValues(alpha: .72),
        );
        dot(x - radius * .4, y - radius * .4, 1.2, white);
    }
  }
  // Body, head and accessories move on separate beats.
  oval(0, 49 + hop, 71, 40, dark);
  arc(0, 32, 18, 16, 6, n.isEven ? gold : light);
  final nod = math.pow((1 - math.cos(t)) / 2, 6).toDouble();
  final (shift, lift, tilt) = switch (genre) {
    0 => (sway * 2, hop * 2.7, .095 * math.sin(t + n)),
    1 => (sway * 3, hop * 1.6, .15 * sway),
    2 => (sway * 2, hop * 1.8 - 4 * nod, .13 * hop),
    3 => (sway * 2, hop * 3.2, .08 * math.sin(3 * t)),
    _ => (sway * 3, hop * 3.5, .16 * sway),
  };
  c.translate(shift, 3 + lift);
  c.rotate(tilt);
  final tech = n == 12 || n == 14 || n == 44 || n == 50;
  final animal = genre == 4 || n == 9 || n == 40;
  // Silhouettes behind the head.
  const cocoa = Color(0xff6d3440), copper = Color(0xffcf6431);
  void spike(
    double x,
    double y,
    double width,
    double tipX,
    double tipY,
    Color color,
  ) {
    shape(
      Path()
        ..moveTo(x - width, y)
        ..lineTo(tipX, tipY)
        ..lineTo(x + width, y)
        ..close(),
      color,
    );
  }

  void mane(Color color) {
    pill(0, 0, 74, 72, 29, color);
    sides((s) => oval(31 + s * 2 * sway, 10, 14, 54, color));
  }

  switch (n) {
    case 20:
    case 34:
      mane(cocoa);
    case 21:
    case 31:
    case 43:
      mane(dark);
    case 22:
      oval(0, -12, 69, 67, face);
      sides((s) => oval(32, 2, 11, 29, mint));
    case 23:
      oval(0, 0, 84, 86, ink);
      oval(0, 0, 76, 80, dark);
    case 24:
    case 39:
    case 42:
      sides((s) {
        for (int j = 0; j < 3; j++) {
          spike(
            20 + j * 4,
            -12 + j * 4,
            11,
            26 + j * 7.0,
            -39 + j * 11 + hop * 3,
            n == 39 ? mint : gold,
          );
        }
      });
    case 25:
      oval(0, 0, 86, 83, ink);
      oval(0, 0, 80, 78, gold);
      oval(0, 0, 73, 71, dark);
    case 26:
      oval(0, -37, 52, 15, white);
      oval(0, -37, 43, 9, tone);
      sides((s) {
        for (var j = 0; j < 3; j++) {
          oval(33 + j * 3, -1 + j * 6 + hop * 3, 11, 24 - j * 3, white);
        }
      });
    case 27:
    case 29:
    case 41:
      arc(0, 0, 36, -76, 8, ink);
      sides((s) {
        pill(34, 0, 14, 30, 6, dark);
        pill(37, 0, 6, 16 + flutter * 6, 3, n == 27 ? gold : mint);
      });
    case 30:
    case 35:
    case 37:
    case 38:
    case 47:
      mane(n == 38 ? pink : ink);
    case 32:
      for (int i = 0; i < 8; i++) {
        dot(i * 8 - 28, -21 + hop * 2, 11, white);
      }
    case 33:
      for (int i = 0; i < 9; i++) {
        dot(i * 8 - 32, -18 + 3 * math.sin(i + t), 12, ink);
      }
    case 36:
    case 46:
      for (int i = -4; i <= 4; i++) {
        spike(
          i * 7,
          -10,
          11,
          i * 9 + sway * 5,
          -43 + 3 * i.abs() + 4 * math.sin(i + t),
          n == 36 ? white : ink,
        );
      }
    case 40:
      for (int i = 0; i < 10; i++) {
        dot(
          29 * math.cos(i * math.pi / 5),
          28 * math.sin(i * math.pi / 5),
          12 + 2 * math.cos(i + t),
          white,
        );
      }
    case 45:
    case 48:
      pill(0, 0, 77, 69, n == 48 ? 6 : 20, dark);
    case 49:
      sides((s) => spike(20, -4, 12, 43, -17 + hop * 7, face));
    case 51:
      sides((s) => oval(17, -32 + s * hop * 4, 21, 24, face));
    case 52:
      sides((s) {
        c.translate(16, -17);
        c.rotate(.22 + .2 * sway * s);
        oval(0, -11, 19, 39, face);
        oval(0, -11, 10, 28, pink);
      });
    case 53:
      sides((s) {
        dot(24, -20, 13, face);
        dot(24, -20, 8, copper);
      });
    case 54:
      spike(0, -16, 15, 8 * sway, -43, face);
      sides((s) => spike(29, 14, 9, 47, -2 + 6 * hop, face));
    case 55:
      sides((s) {
        dot(28, -6 + 3 * hop, 19, face);
        dot(28, -6 + 3 * hop, 13, pink);
      });
    case 56:
      sides((s) {
        oval(31, -3 + s * hop * 5, 20, 45, cocoa);
      });
    case 57:
      sides((s) {
        stroke(
          Path()
            ..moveTo(11, -15)
            ..lineTo(17, -36 + 3 * s * hop),
          3,
          ink,
        );
        dot(17, -36 + 3 * s * hop, 5, ink);
      });
    case 58:
      sides((s) => spike(19, -12, 14, 28, -38 + s * hop * 4, face));
    case 59:
      sides((s) {
        c.translate(0, -21);
        c.rotate(.7 + s * .16 * sway);
        oval(0, -11, 16, 30, s > 0 ? mint : dark);
      });
  }
  if (n == 0 || tech) {
    pill(0, -2, 79, 72, 30, ink);
    pill(0, -3, 75, 68, 29, n == 14 ? tone : white);
    if (n == 12) {
      stroke(
        Path()
          ..moveTo(0, -32)
          ..lineTo(6 * sway, -43),
        3,
        ink,
      );
      dot(6 * sway, -43, 4 + hop, gold);
    }
    sides((s) => pill(38, 1, 9, 24, 4, dark));
  }
  if (n == 5 || n == 7 || n == 11 || n == 4) {
    pill(0, 0, 74, 78, 32, n == 7 ? gold : ink);
  }
  if (n == 1 || n == 8 || n == 10) {
    for (var i = 0; i < 9; i++) {
      final x = -32 + i * 8.0;
      shape(
        Path()
          ..moveTo(x - 9, -10)
          ..lineTo(x + 8 * sway, -34 - 8 * math.cos(i * 2))
          ..lineTo(x + 12, -9),
        n == 10 ? gold : ink,
      );
    }
  }
  sides((s) {
    switch (n) {
      case 2:
      case 19:
        stroke(
          Path()
            ..moveTo(14, -20)
            ..quadraticBezierTo(15, -38, 26 + 4 * hop, -36 + 3 * sway),
          3,
          ink,
        );
        dot(26 + 4 * hop, -36 + 3 * sway, 5, n == 2 ? mint : ink);
      case 3:
      case 18:
        for (var i = 0; i < 3; i++) {
          final y = -13 + i * 12.0;
          stroke(
            Path()
              ..moveTo(26, y)
              ..quadraticBezierTo(
                38,
                y + 3,
                41 - i * 1.5,
                y - 11 + flutter * 3,
              ),
            8,
            n == 3 ? gold : pink,
          );
        }
      case 9:
      case 15:
        shape(
          Path()
            ..moveTo(6, -20)
            ..quadraticBezierTo(22, -39, 33, -40 + s * hop * 4)
            ..lineTo(32, -3)
            ..close(),
          n == 9 ? tone : ink,
        );
        shape(
          Path()
            ..moveTo(15, -20)
            ..lineTo(29, -33 + s * hop * 4)
            ..lineTo(27, -11),
          n == 9 ? white : gold,
        );
      case 16:
      case 17:
        dot(23, -22 + hop * s * 2, 14, n == 16 ? ink : face);
        if (n == 16) {
          dot(23, -22 + hop * s * 2, 8, dark);
        }
      default:
        break;
    }
  });
  if (n == 13) {
    c.scale(1 - .065 * hop, 1 + .09 * hop);
  }
  final w = animal
      ? 71.0
      : tech
      ? 66.0
      : 63.0;
  final bounds = Rect.fromCenter(
    center: const Offset(0, 2),
    width: w,
    height: tech
        ? 47
        : animal
        ? 54
        : 61,
  );
  c.drawRRect(
    RRect.fromRectAndRadius(bounds, Radius.circular(tech ? 19 : 29)),
    Paint()
      ..shader = ui.Gradient.linear(
        bounds.topLeft,
        bounds.bottomRight,
        [Color.lerp(face, white, .12)!, face, Color.lerp(face, ink, .24)!],
        const [0, .5, 1],
      ),
  );
  switch (n) {
    case 0:
      arc(0, -16, 26, -18, 6, ink);
      arc(0, -32, 13, -5, 3, tone);
      sides((s) => pill(33, 2, 7, 17, 3, tone));
    case 1:
      pill(0, -19, 67, 16, 7, pink);
      shape(
        Path()
          ..moveTo(-38, -24)
          ..quadraticBezierTo(0, -59, 38, -24)
          ..close(),
        ink,
      );
      star(0, -28, 7, gold);
      stroke(
        Path()
          ..moveTo(28, -16)
          ..lineTo(2, 8),
        3,
        ink,
      );
    case 2:
      for (var i = -1; i <= 1; i++) {
        dot(i * 8.0, -17 + i.abs() * 3, 3 + hop * .8, dark);
      }
    case 3:
    case 10:
      for (var i = -1; i <= 1; i++) {
        shape(
          Path()
            ..moveTo(i * 10.0 - 8, -20)
            ..quadraticBezierTo(
              i * 10.0 - 12,
              -28,
              i * 13.0 + 6 * sway,
              -43 + i.abs() * 8,
            )
            ..lineTo(i * 10.0 + 8, -20),
          n == 3 ? pink : gold,
        );
      }
    case 4:
      pill(-2, -28, 53, 25, 11, dark);
      pill(-2, -23, 54, 6, 2, gold);
      pill(0, -17, 76, 7, 3, ink);
    case 5:
    case 7:
    case 11:
      sides(
        (s) => shape(
          Path()
            ..moveTo(0, -28)
            ..quadraticBezierTo(10, -6, 32, 2 + 4 * sway * s)
            ..lineTo(35, -21)
            ..quadraticBezierTo(28, -35, 0, -28),
          n == 7 ? gold : ink,
        ),
      );
      if (n == 7) {
        shape(
          Path()
            ..moveTo(-20, -23)
            ..lineTo(-23, -38)
            ..lineTo(-10, -31)
            ..lineTo(0, -45)
            ..lineTo(10, -31)
            ..lineTo(23, -38)
            ..lineTo(20, -23),
          gold,
        );
        star(0, -30, 6 + hop, pink);
      } else if (n == 11) {
        shape(
          Path()
            ..moveTo(-29, -21)
            ..quadraticBezierTo(-19, -46, 19 + 7 * sway, -44)
            ..lineTo(27, -21),
          dark,
        );
        pill(0, -20, 79, 7, 4, ink);
        dot(0, -29, 7, gold);
        dot(3, -31, 6, dark);
      } else {
        star(23, -14, 7 + hop, light);
      }
    case 6:
      for (int i = -3; i <= 3; i++) {
        dot(i * 9.0, -24 - 5 * math.cos(t + i), 10, white);
      }
    case 8:
      pill(0, -19, 64, 11, 4, dark);
      star(0, -19, 7 + hop, mint);
    case 9:
    case 15:
      star(0, -15, 6 + hop, n == 9 ? pink : gold);
    case 12:
      pill(0, -30, 22, 4, 2, ink);
      pill(7 * sway, -30, 7, 3, 2, pink);
    case 13:
      oval(-14, -16, 14, 7, white);
      dot(-3, -20, 2, white);
      for (int i = 0; i < 3; i++) {
        dot(16 + i * 6.0, -24 - 6 * math.sin(t + i), 3 + i * 1.0, face);
      }
    case 14:
      shape(
        Path()
          ..moveTo(-32, -26)
          ..lineTo(0, -39)
          ..lineTo(32, -26)
          ..lineTo(0, -11),
        gold,
      );
      star(0, -25, 7 + hop, dark);
    case 19:
      for (int i = -1; i <= 1; i++) {
        pill(i * 10.0, -18, 5, 14, 3, ink);
      }
    case 20: // explorer
      pill(0, -28, 49, 21, 8, copper);
      pill(0, -24, 49, 6, 1, cocoa);
      pill(0, -18, 77, 6, 3, copper);
      arc(0, 23, 10, -10, 4, cocoa);
    case 21: // tide princess
      sides((s) {
        oval(26, -15 + 3 * s * hop, 14, 27, dark);
        dot(30, 18 + 3 * sway * s, 5, white);
      });
      for (int i = -2; i <= 2; i++) {
        oval(
          i * 8,
          -23.0 + 2 * i.abs(),
          9,
          26.0 - 4 * i.abs(),
          i.isEven ? gold : white,
        );
      }
      dot(0, -15, 6, pink);
    case 22: // third eye
      oval(0, -20, 25, 16, white);
      dot(sway * 5, -20, 7, ink);
      dot(sway * 5 - 2, -22, 2, mint);
    case 23:
      arc(0, -19, 27, 19, 6, ink);
      star(0, -18, 8 + hop, pink);
      sides((s) => arc(22, 9, 7, 8, 3, mint));
    case 24:
      pill(0, -20, 61, 13, 6, gold);
      spike(0, -28, 14, 0, -12, dark);
      star(0, -22, 6, white);
    case 25:
      for (int i = 0; i < 8; i++) {
        dot(
          38 * math.cos(i * math.pi / 4),
          36 * math.sin(i * math.pi / 4),
          2,
          ink,
        );
      }
      arc(0, -18, 17, -16, 3, white);
    case 26:
      for (int i = -2; i <= 2; i++) {
        dot(i * 10, -22 + 3 * math.cos(t + i), 9, gold);
      }
      sides((s) => star(24, 12, 5, white));
    case 27:
      pill(0, -21, 56, 19, 8, ink);
      sides((s) {
        pill(13, -21, 21, 12, 5, mint);
        stroke(
          Path()
            ..moveTo(9, -17)
            ..lineTo(15, -25),
          3,
          white,
        );
      });
    case 28:
      for (int i = -1; i <= 1; i++) {
        dot(i * 15, -31, 12, white);
      }
      pill(0, -19, 53, 13, 4, white);
      pill(0, -16, 51, 4, 1, pink);
      sides((s) => arc(8, 15, 7, -6, 5, cocoa));
    case 29:
      pill(0, -23, 60, 25, 11, ink);
      pill(0, -15, 64, 7, 3, tone);
      star(0, -25, 7, white);
    case 30:
      pill(0, -27, 52, 19, 8, white);
      pill(0, -20, 61, 8, 3, dark);
      oval(0, -25, 9, 13, gold);
      arc(0, -22, 7, 9, 2, ink);
    case 31:
      sides((s) {
        oval(22, -21, 22, 25, dark);
        star(32, 14 + 4 * s * hop, 7, gold);
      });
      arc(0, -23, 20, 16, 4, pink);
    case 32:
      pill(0, -20, 52, 9, 4, ink);
      pill(0, -20, 31, 5, 2, mint);
      sides((s) => arc(11, 18, 8, -9, 7, white));
    case 33:
      pill(0, -17, 68, 6, 3, gold);
      dot(0, -17, 5, pink);
      sides((s) => dot(31, 13 + hop * s * 2, 5, gold));
    case 34:
      pill(0, -29, 41, 20, 8, copper);
      arc(0, -23, 37, 18, 9, cocoa);
      star(0, -26, 7, gold);
    case 35:
      pill(0, -23, 62, 20, 9, dark);
      pill(0, -15, 63, 6, 3, ink);
      dot(22, -25, 11 + hop, gold);
    case 36:
      spike(0, -28, 14, 7 * sway, -8, white);
      sides((s) => spike(23, -22, 8, 27, 0, white));
    case 37:
      sides((s) {
        dot(24, -25, 12, ink);
        pill(23, -22, 22, 5, 2, pink);
        star(26, -16, 6 + hop, gold);
      });
      spike(0, -30, 18, 8 * sway, -10, ink);
    case 38:
      sides((s) {
        oval(22, -19, 20, 23, pink);
      });
      for (int i = 0; i < 5; i++) {
        dot(
          19 + 7 * math.cos(1.257 * i + t),
          -20 + 7 * math.sin(1.257 * i + t),
          5,
          white,
        );
      }
      dot(19, -20, 5, gold);
    case 39:
      pill(0, -21, 58, 11, 4, ink);
      for (int i = -1; i <= 1; i++) {
        dot(i * 11, -21, 3 + math.sin(t + i), mint);
      }
    case 40:
      arc(0, -8, 24, -19, 5, tone);
      star(0, -16, 6, gold);
    case 41:
      pill(0, -21, 55, 18, 6, white);
      for (int i = -2; i <= 2; i++) {
        pill(i * 8, -21, 4, 9 + 4 * math.sin(i + 3 * t), 2, dark);
      }
    case 42:
      sides((s) {
        spike(15, -20, 8, 20 + 3 * s * hop, -42, copper);
        arc(21, 12, 6, 7, 3, copper);
      });
      spike(0, -27, 11, 0, -9, gold);
    case 43:
      oval(0, -29, 79, 14, gold);
      spike(0, -29, 38, 5 * sway, -44, gold);
      sides((s) => pill(28, -13, 6, 34, 3, dark));
    case 44:
      sides((s) {
        pill(24, -25, 8, 24, 3, ink);
        dot(24, -36, 5 + hop, pink);
      });
      star(0, -28, 7, mint);
    case 45:
      pill(0, -22, 68, 19, 6, dark);
      pill(0, -20, 51, 7, 2, ink);
      pill(sway * 18, -20, 12, 5, 1, gold);
      sides((s) => pill(30, 12, 11, 21, 4, dark));
    case 46:
      pill(-8, -20, 39, 6, 0, pink);
      pill(13, -13, 31, 5, 0, ink);
      pill(24 + sway * 3, 14, 16, 4, 0, white);
    case 47:
      spike(0, -29, 32, 0, -8, dark);
      star(0, -22, 9 + hop, mint);
      sides((s) => dot(31, 13 + s * hop * 4, 5, mint));
    case 48:
      pill(0, -22, 66, 16, 1, tone);
      pill(-17, -31, 28, 8, 0, tone);
      pill(7, -22, 15, 6, 0, white);
      pill(7, -22, 5, 13, 0, white);
    case 49:
      oval(0, -28, 47, 14, gold);
      sides((s) {
        dot(16, -24, 11, ink);
        dot(16, -24, 8, mint);
        dot(14, -27, 3, white);
      });
    case 50:
      pill(0, -22, 72, 13, 5, ink);
      pill(0, -23, 58, 5, 2, pink);
      sides((s) => pill(33, 8, 11, 26, 4, tone));
    case 51:
      for (int i = -3; i <= 3; i++) {
        dot(i * 9, -19 + 3 * math.sin(i + t), 8, dark);
      }
      oval(0, -29, 22, 16, copper);
      dot(-4, -31, 3, white);
      dot(5, -28, 2, white);
    case 52:
      sides((s) {
        oval(22, -20, 18, 12, pink);
      });
      dot(14, -19, 6, gold);
    case 53:
      for (int i = -1; i <= 1; i++) {
        spike(i * 10, -23, 6, i * 11, -13, copper);
      }
      sides((s) => pill(29, 6, 8, 4, 2, copper));
    case 54:
      arc(0, -15, 13, -8, 4, white);
      sides((s) => arc(25, 11, 4, 5, 2, dark));

    case 56:
      oval(-14, 2, 27, 31, cocoa);
      dot(9, -15, 4, copper);
    case 57:
      sides((s) {
        dot(17, -15, 5, ink);
        dot(28, 11, 4, ink);
      });
    case 58:
      for (int i = -1; i <= 1; i++) {
        dot(i * 11, -15, 3, cocoa);
      }
      sides((s) => arc(28, 12, 9, 3, 2, ink));
    case 59:
      pill(0, -19, 59, 9, 4, dark);
      star(0, -19, 7 + hop, white);
    default:
      break;
  }
  final blink = 1 - .96 * (1 - (phase - .58).abs() * 23).clamp(0.0, 1.0);
  final smile = (1 + hop) / 2;
  final anime = genre == 2;
  sides((s) {
    oval(21, 12, 10 + smile * 2, 5, pink.withValues(alpha: .56));
    if (n == 17) {
      c.translate(23, -22 + hop * s * 2);
      c.scale(1, blink);
      dot(0, 0, 9, white);
      dot(s * sway * 2, 0, 6, ink);
      dot(s * sway * 2 - 2, -2, 2, white);
      return;
    }
    c.translate(14, 3);
    if (n == 1 && s > 0) {
      dot(0, 0, 10, ink);
      star(0, 0, 5, gold);
      return;
    }
    if (n == 16) {
      oval(0, 0, 22, 25, ink);
    }
    if (n == 4 || n == 6 || n == 32 || n == 35 || n == 51) {
      dot(0, 0, 13, ink);
      dot(0, 0, 11, n == 4 ? white : mint);
      arc(0, -6, 6, -5, 1.7, white);
    }
    final wink = n % 3 == 0 && s < 0
        ? (1 - (phase - .24).abs() * 12).clamp(0.0, 1.0)
        : 0.0;
    c.scale(1, blink * (1 - .96 * wink));
    if (tech) {
      pill(0, 0, n == 12 ? 10 : 15, n == 12 ? 18 : 7, 5, mint);
      dot(s * sway * 2, -2, 2, white);
    } else {
      oval(0, 0, anime ? 19 : 16, anime ? 24 : 19, white);
      final x = s * sway * 2.7;
      oval(x, 0, anime ? 15 : 13, anime ? 22 : 17, ink);
      oval(x, 4, 10, 7, dark);
      oval(x, 6, 7, 3, tone);
      dot(x - 2 * s, -4, 3.2, white);
      dot(x + 3 * s, 3, 1.4, white);
      if (anime || n == 5) {
        stroke(
          Path()
            ..moveTo(-9, -7)
            ..quadraticBezierTo(1, -15, 12, -11 - 2 * hop),
          3,
          ink,
        );
      } else if (!animal && n != 4 && n != 6) {
        arc(0, -12 - 2 * hop, 6, -4, 2.4, ink);
      }
    }
  });
  if (n == 55) {
    stroke(
      Path()
        ..moveTo(0, 12)
        ..quadraticBezierTo(2, 36, 14 + 5 * hop, 25),
      11,
      face,
    );
    oval(14 + 5 * hop, 24, 7, 5, dark);
  } else if (n == 3) {
    shape(
      Path()
        ..moveTo(-10, 12)
        ..quadraticBezierTo(0, 5, 10, 12)
        ..lineTo(0, 22 + 3 * hop),
      gold,
    );
  } else if (n == 8) {
    shape(
      Path()
        ..moveTo(-31, 11)
        ..quadraticBezierTo(0, 5, 31, 11)
        ..quadraticBezierTo(0, 59, -31, 11),
      dark,
    );
    arc(0, 18, 12, 6, 2, mint);
  } else if (n == 9 || n == 16 || n == 52 || n == 53 || n == 56 || n == 58) {
    oval(0, 16, 24, 17, white);
    oval(0, 12, 9, 6, ink);
    sides((s) => arc(5, 16, 5, 5 + 2 * hop, 2, ink));
  } else if (tech) {
    for (int i = -2; i <= 2; i++) {
      pill(i * 4.0, 16, 2, 4 + 3 * math.sin(4 * t + i), 1, mint);
    }
  } else {
    final y = n == 17 ? 4.0 : 15.0;
    final r = n == 17 ? 19.0 : 9 + smile * 2;
    shape(
      Path()
        ..moveTo(-r, y)
        ..quadraticBezierTo(0, y + 3, r, y)
        ..quadraticBezierTo(0, y + 10 + 10 * smile, -r, y),
      ink,
    );
    oval(0, y + 4 + smile * 3, 8, 2 + smile * 2, pink);
    if (n == 15) {
      sides(
        (s) => shape(
          Path()
            ..moveTo(3, y + 1)
            ..lineTo(8, y)
            ..lineTo(6, y + 6),
          white,
        ),
      );
    }
  }
}
