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
  for (var i = 0; i < 9; i++) {
    final a = i * math.pi * 2 / 9 + .26 * sway,
        r = 41 + 3 * math.sin(i + t * 2);
    star(
      r * math.cos(a),
      r * math.sin(a),
      3.6 + 1.6 * math.cos(i + t * 3),
      white,
    );
  }
  // Body, head and accessories move on separate beats.
  oval(0, 49 + hop, 71, 40, dark);
  arc(0, 32, 18, 16, 6, n.isEven ? gold : light);
  c.translate(sway * 2, 3 + hop * 2.7);
  c.rotate(.095 * math.sin(t + n));
  final tech = n == 12 || n == 14;
  final animal = n >= 16 || n == 9;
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
    default:
      break;
  }
  final blink = 1 - .96 * (1 - (phase - .58).abs() * 23).clamp(0.0, 1.0);
  final smile = (1 + hop) / 2;
  final anime = n >= 8 && n < 12;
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
    if (n == 4 || n == 6) {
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
  if (n == 3) {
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
  } else if (n == 9 || n == 16) {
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
