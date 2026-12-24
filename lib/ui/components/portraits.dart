import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;
import '../../util/byte_encoding.dart' show b64, unb64;
import 'package:material_ui/material_ui.dart';
import '../../util/avatar_image_processing.dart';

part 'studio_portraits.dart';

/// Original portraits. Render the same vectors in the chooser and in the
/// JPEG sent to older contacts, without font or emoji dependencies.
class Portrait extends CustomPainter {
  const Portrait(this.id, {double phase = 0}) : _phase = phase, _clock = null;
  Portrait._animated(this.id, Animation<double> clock)
    : _phase = 0,
      _clock = clock,
      super(repaint: clock);

  final double _phase;
  final Animation<double>? _clock;
  double get phase => _clock?.value ?? _phase;
  // A bounded identifier in a JPEG comment. Older clients simply display
  // the still. Never decode animation data or load assets from a contact.
  static const _tag = [0xff, 0xd8, 0xff, 0xfe, 0, 9, 77, 83, 71, 65, 86, 3];

  static int? selectedStudioId(String? photo) {
    if (photo == null ||
        photo.isEmpty ||
        photo.length > (maxAvatar * 4 / 3).ceil() + 4) {
      return null;
    }
    try {
      final id = character(unb64(photo));
      return id != null && isStudio(id) ? id : null;
    } on FormatException {
      return null;
    }
  }

  static int? character(List<int> bytes) {
    if (bytes.length <= _tag.length + 2 ||
        bytes.length > maxAvatar ||
        bytes[_tag.length + 1] != 0xff ||
        bytes[bytes.length - 2] != 0xff ||
        bytes.last != 0xd9) {
      return null;
    }
    for (var i = 0; i < _tag.length; i++) {
      if (_tag[i] != bytes[i]) return null;
    }
    final id = bytes[_tag.length];
    return id < count ||
            isStudio(id) ||
            (id >= groupStart && id < groupStart + groupCount)
        ? id
        : null;
  }

  final int id;
  static const palette = [
    0xff8f72ff,
    0xffff6484,
    0xff38cec3,
    0xffff9a43,
    0xff598aff,
    0xffed65cc,
    0xff89cf69,
    0xff62c9ff,
  ];
  static const groups = [
    'Family',
    'Friends',
    'Travel',
    'Football',
    'Gaming',
    'Music',
    'Work',
    'Coffee',
    'School',
    'Pets',
    'Hiking',
    'Cinema',
  ];
  static const groupsRo = [
    'Familie',
    'Prieteni',
    'Călătorii',
    'Fotbal',
    'Jocuri',
    'Muzică',
    'Serviciu',
    'Cafea',
    'Școală',
    'Animale',
    'Drumeții',
    'Film',
  ];
  // Leave older personal and group JPEG identifiers intact.
  static const studioStart = 80;
  static const studio = [
    (
      'castCinema',
      [
        'Nova',
        'Rook',
        'Zumi',
        'Sol',
        'Flint',
        'Pearl',
        'Echo',
        'Dusk',
        'Atlas',
        'Reef',
        'Halo',
        'Blaze',
      ],
    ),
    (
      'castSeries',
      [
        'Iris',
        'Onyx',
        'Pip',
        'Regina',
        'Chef',
        'Kit',
        'Finn',
        'Lyra',
        'Otto',
        'Jazz',
        'Tex',
        'Vale',
      ],
    ),
    (
      'castAnime',
      [
        'Rai',
        'Kiko',
        'Aki',
        'Yuna',
        'Sora',
        'Rin',
        'Hana',
        'Zen',
        'Kumo',
        'Iko',
        'Ryu',
        'Mei',
      ],
    ),
    (
      'castGames',
      [
        'Bit',
        'Jelly',
        'Cobalt',
        'Ember',
        'Hex',
        'Tank',
        'Glitch',
        'Rune',
        'Pixel',
        'Boomer',
        'Giga',
        'Moss',
      ],
    ),
    (
      'castToons',
      [
        'Mochi',
        'Pogo',
        'Boba',
        'Zig',
        'Taffy',
        'Mango',
        'Nori',
        'Lulu',
        'Biscuit',
        'Dot',
        'Waffle',
        'Sprout',
      ],
    ),
  ];
  static const castSize = 12;
  // The original four in each collection already have stable IDs 80–99.
  static int studioId(int category, int slot) =>
      studioStart +
      (slot < 4 ? category * 4 + slot : 20 + category * 8 + slot - 4);
  static int studioCategory(int id) => id < studioStart + 20
      ? (id - studioStart) ~/ 4
      : (id - studioStart - 20) ~/ 8;
  static bool isStudio(int id) =>
      id >= studioStart && id < studioStart + studio.length * castSize;
  static const count = 48, groupStart = 64, groupCount = 12;
  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.scale(size.width / 100, size.height / 100);
    canvas.clipPath(Path()..addOval(const Rect.fromLTWH(0, 0, 100, 100)));
    // Artwork is rendered locally. Only an allowlisted ID and a JPEG travel.
    if (isStudio(id)) {
      _paintStudio(canvas, id - studioStart, phase);
      canvas.restore();
      return;
    }
    final group = id >= groupStart;
    final n = group ? id - groupStart : id % 12;
    const night = Color(0xff171430),
        snow = Color(0xfffff8ee),
        gold = Color(0xffffcf55),
        coral = Color(0xffff5470);
    final hue = Color(
      const [
        0xffff735c,
        0xff9261ed,
        0xff399dfa,
        0xff0fbaa3,
        0xff5964ed,
        0xffea509e,
        0xff1a81b8,
        0xffed9544,
        0xff9980eb,
        0xffe95367,
        0xff52bb70,
        0xff4c78c7,
      ][n],
    );
    final pale = Color.lerp(hue, snow, .52)!;
    final dark = Color.lerp(hue, night, .72)!;
    final angle = phase * math.pi * 2;
    final wave = math.sin(angle),
        bounce = math.sin(angle * 2),
        wind = math.sin(angle + id);
    final blink = 1 - .96 * (1 - (phase - .52).abs() * 24).clamp(0.0, 1.0);
    void oval(double x, double y, double w, double h, Color c) =>
        canvas.drawOval(
          Rect.fromCenter(center: Offset(x, y), width: w, height: h),
          Paint()..color = c,
        );
    void box(double x, double y, double w, double h, double r, Color c) =>
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            Rect.fromLTWH(x, y, w, h),
            Radius.circular(r),
          ),
          Paint()..color = c,
        );
    void fill(Path p, Color c) => canvas.drawPath(p, Paint()..color = c);
    void line(Path p, Color c, double width) => canvas.drawPath(
      p,
      Paint()
        ..color = c
        ..style = PaintingStyle.stroke
        ..strokeWidth = width
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round,
    );
    void gem(double x, double y, double r, Color c) => fill(
      Path()
        ..moveTo(x, y - r)
        ..lineTo(x + r * .36, y)
        ..lineTo(x, y + r)
        ..lineTo(x - r * .36, y)
        ..close(),
      c,
    );
    void heart(double x, double y, double s, Color c) {
      canvas.save();
      canvas.translate(x, y);
      canvas.scale(s);
      fill(
        Path()
          ..moveTo(0, 10)
          ..cubicTo(-22, -5, -7, -15, 0, -6)
          ..cubicTo(7, -15, 22, -5, 0, 10),
        c,
      );
      canvas.restore();
    }

    canvas.drawPaint(
      Paint()
        ..shader = ui.Gradient.linear(
          const Offset(15, 4),
          const Offset(79, 98),
          [pale, hue, dark],
          const [0, .45, 1],
        ),
    );
    for (var i = 0; i < 8; i++) {
      gem(
        (i * 37 + 9) % 100.0,
        (i * 17 + 100 - phase * 100) % 100,
        3 + math.sin(i + angle) * 1.5,
        snow,
      );
    }
    if (group) {
      canvas.translate(50, 50 + 2 * bounce);
      canvas.rotate(wave * .065);
      switch (n) {
        case 0: // Home
          box(-24, -6, 48, 34, 6, snow);
          line(
            Path()
              ..moveTo(-32, -2)
              ..lineTo(0, -29)
              ..lineTo(32, -2),
            dark,
            9,
          );
          heart(0, 9, 1 + .12 * bounce, coral);
        case 1: // Friends
          for (final i in [-1, 1, 0]) {
            final x = 21.0 * i,
                y = (i == 0 ? -9.0 : 0.0) + 4 * math.sin(angle + i * 2);
            final c = i == 0
                ? snow
                : i == 1
                ? gold
                : pale;
            oval(x, y + 15, 29, 25, dark);
            oval(x, y + 15, 25, 21, c);
            oval(x, y - 4, 24, 24, dark);
            oval(x, y - 4, 20, 20, c);
            for (final sign in [-1, 1]) {
              oval(x + sign * 4, y - 4, 3, 5 * blink, night);
            }
          }
        case 2: // Travel
          canvas.rotate(-.8 + wave * .22);
          fill(
            Path()
              ..moveTo(0, -36)
              ..quadraticBezierTo(7, -35, 6, -12)
              ..lineTo(32, 5)
              ..lineTo(32, 12)
              ..lineTo(5, 5)
              ..lineTo(3, 23)
              ..lineTo(13, 30)
              ..lineTo(13, 34)
              ..lineTo(0, 31)
              ..lineTo(-13, 34)
              ..lineTo(-13, 30)
              ..lineTo(-3, 23)
              ..lineTo(-5, 5)
              ..lineTo(-32, 12)
              ..lineTo(-32, 5)
              ..lineTo(-6, -12)
              ..quadraticBezierTo(-7, -35, 0, -36),
            snow,
          );
          box(-4, -21, 8, 6, 3, dark);
          for (final x in [-19.0, 19.0]) {
            box(x, 16 + wave * 4, 2, 12, 1, pale);
          }
        case 3: // Football
          canvas.rotate(angle);
          oval(0, 0, 62, 62, snow);
          final pentagon = Path();
          for (var i = 0; i < 5; i++) {
            final a = i * math.pi * 2 / 5;
            final x = math.sin(a), y = math.cos(a);
            if (i == 0) {
              pentagon.moveTo(12 * x, 12 * y);
            } else {
              pentagon.lineTo(12 * x, 12 * y);
            }
            line(
              Path()
                ..moveTo(11 * x, 11 * y)
                ..lineTo(24 * x, 24 * y),
              night,
              2,
            );
            oval(26 * x, 26 * y, 11, 11, night);
          }
          fill(pentagon..close(), night);
        case 4: // Gaming
          line(
            Path()
              ..moveTo(0, -12)
              ..quadraticBezierTo(0, -31, 17 + wave * 5, -28),
            night,
            4,
          );
          fill(
            Path()
              ..moveTo(-17, -18)
              ..lineTo(17, -18)
              ..quadraticBezierTo(30, -18, 34, 16)
              ..quadraticBezierTo(32, 34, 14, 13)
              ..lineTo(-14, 13)
              ..quadraticBezierTo(-32, 34, -34, 16)
              ..quadraticBezierTo(-30, -18, -17, -18),
            snow,
          );
          box(-24, -5, 19, 6, 2, dark);
          box(-18, -11, 6, 19, 2, dark);
          oval(12, 2, 9 + bounce, 9 + bounce, coral);
          oval(21, -6, 9 - bounce, 9 - bounce, Color(0xff00a389));
        case 5: // Music
          for (var i = -3; i <= 3; i++) {
            final h = 31 + 18 * math.sin(angle * 2 + i);
            box(i * 10.0 - 3, -h / 2, 6, h, 3, pale.withValues(alpha: .5));
          }
          line(
            Path()
              ..moveTo(-12, 13)
              ..lineTo(-12, -19)
              ..lineTo(18, -26)
              ..lineTo(18, 6),
            snow,
            6,
          );
          for (final x in [-18.0, 12.0]) {
            oval(x, x < 0 ? 16 : 9, 20, 16, snow);
          }
        case 6: // Work
          box(-14, -26, 28, 18, 6, dark);
          box(-9, -21, 18, 12, 3, hue);
          box(-31, -15, 62, 43, 7, dark);
          box(-31, -16, 62, 23, 7, snow);
          box(-6, 1 + bounce * 2, 12, 13, 3, gold);
        case 7: // Coffee
          line(
            Path()
              ..moveTo(18, -6)
              ..cubicTo(42, -12, 37, 15, 18, 13),
            snow,
            6,
          );
          box(-26, -11, 49, 37, 13, snow);
          oval(-1, -9, 45, 11, dark);
          for (final x in [-11.0, 1.0, 13.0]) {
            line(
              Path()
                ..moveTo(x, -19)
                ..quadraticBezierTo(x + 7 * wind, -24, x, -32 + bounce * 2),
              snow,
              3,
            );
          }
          heart(-1, 9, .65, coral);
        case 8: // School
          line(
            Path()
              ..moveTo(28, -3)
              ..lineTo(29 + wind * 5, 17),
            gold,
            3,
          );
          oval(29 + wind * 5, 19, 7, 10, gold);
          box(-21, -7, 42, 30, 7, dark);
          fill(
            Path()
              ..moveTo(-37, -6)
              ..lineTo(0, -26)
              ..lineTo(37, -6)
              ..lineTo(0, 11)
              ..close(),
            snow,
          );
          oval(0, -7, 10, 7, hue);
        case 9: // Pets
          for (var i = 0; i < 4; i++) {
            final y =
                (i == 0 || i == 3 ? -8.0 : -20.0) + 3 * math.sin(angle + i);
            oval(i * 16.0 - 24, y, 13, 17, snow);
          }
          oval(0, 13, 43, 32, snow);
          heart(0, 13, .83, coral);
        case 10: // Hiking
          oval(13 + wave * 8, -16, 27, 27, gold);
          fill(
            Path()
              ..moveTo(-38, 24)
              ..lineTo(-8, -27)
              ..lineTo(9, 1)
              ..lineTo(19, -13)
              ..lineTo(37, 24)
              ..close(),
            dark,
          );
          fill(
            Path()
              ..moveTo(-22, -3)
              ..lineTo(-8, -27)
              ..lineTo(6, -4)
              ..lineTo(-5, -10)
              ..lineTo(-12, -4)
              ..lineTo(-14, -9)
              ..close(),
            snow,
          );
        case 11: // Film
          box(-28, -10, 56, 39, 5, night);
          fill(
            Path()
              ..moveTo(-6, -2)
              ..lineTo(12, 9)
              ..lineTo(-6, 20)
              ..close(),
            snow,
          );
          canvas.translate(-28, -11);
          canvas.rotate(-.24 * (1 + math.cos(angle)));
          box(0, -11, 56, 12, 2, snow);
          for (var i = 0; i < 4; i++) {
            line(
              Path()
                ..moveTo(4 + i * 13, -2)
                ..lineTo(10 + i * 13, -9),
              night,
              4,
            );
          }
      }
      canvas.restore();
      return;
    }
    // Twelve public-domain literary characters, each with four expressions.
    final expression = id ~/ 12;
    const pearl = Color(0xffe6f4ff), brown = Color(0xff6d3428);
    final skin = Color(
      const [
        0xffffd6b1,
        0xffdb9c69,
        0xffd5daf8,
        0xfff9cd8d,
        0xffe18a33,
        0xffb46738,
        0xffe7b079,
        0xfffffefe,
        0xffdd9354,
        0xffd3ecf7,
        0xffbb733b,
        0xffdda579,
      ][n],
    );
    final hair = Color(
      const [
        0xff86401e,
        0xff421e22,
        0xff1a1529,
        0xffb86628,
        0xff963912,
        0xff312235,
        0xff47241e,
        0xfff7f0ff,
        0xff753822,
        0xfff9fcff,
        0xff9a3e18,
        0xff402636,
      ][n],
    );
    if (expression == 2) heart(79, 24 + wave * 4, 1.3, coral);
    canvas.translate(50 + wave * 2, 53 + bounce * 2);
    canvas.rotate((expression == 3 ? .16 : .085) * wave);
    canvas.translate(-50, -53);
    oval(50, 101, 79, 49, dark);
    if (n == 2) {
      fill(
        Path()
          ..moveTo(28, 92)
          ..lineTo(4, 51)
          ..lineTo(50, 67)
          ..lineTo(96, 51)
          ..lineTo(73, 92)
          ..close(),
        coral,
      );
    }
    if (n == 0 || n == 9) oval(50, 57, 79, 83, hair);
    if (n == 4 || n == 8) {
      for (final x in [21.0, 79.0]) {
        fill(
          Path()
            ..moveTo(x - 13, 43)
            ..lineTo(x, 7 + wind * 3)
            ..lineTo(x + 14, 38)
            ..close(),
          skin,
        );
      }
    }
    if (n == 7) {
      for (final x in [35.0, 65.0]) {
        oval(x, 26 + wave * 4, 19, 51, snow);
        oval(x, 23 + wave * 4, 9, 36, coral);
      }
    }
    for (final x in [17.0, 83.0]) {
      oval(x, 55, n == 5 ? 24 : 13, n == 5 ? 28 : 17, skin);
    }
    oval(50, 51, 70, 71, n == 5 ? hair : skin);
    if (n == 5) {
      oval(36, 51, 36, 39, skin);
      oval(64, 51, 36, 39, skin);
      oval(50, 67, 48, 35, skin);
    }
    if (n == 11 || n == 6) oval(50, 72, 60, 44, hair);
    if (![4, 5, 7, 8].contains(n)) {
      fill(
        Path()
          ..moveTo(15, 54)
          ..cubicTo(2, 0, 94, -4, 85, 54)
          ..quadraticBezierTo(75, 48, 69, 32)
          ..lineTo(50, n == 2 ? 48 : 30)
          ..quadraticBezierTo(40, 43, 27, 42)
          ..close(),
        hair,
      );
    }
    switch (n) {
      case 0: // Alice
        line(
          Path()
            ..moveTo(19, 38)
            ..quadraticBezierTo(45, 0, 80, 34),
          pale,
          5,
        );
        for (final sign in [-1, 1]) {
          oval(62 + sign * 10, 20 + sign * wave * 2, 22, 18, coral);
        }
        oval(62, 20, 10, 12, snow);
      case 1: // Holmes
        oval(49, 29, 67, 43, brown);
        for (final x in [27.0, 41.0, 55.0, 69.0]) {
          line(
            Path()
              ..moveTo(x, 16)
              ..lineTo(x, 35),
            gold.withValues(alpha: .5),
            2,
          );
        }
        box(14, 24, 71, 5, 2, night);
        oval(54, 34, 81, 12, brown);
      case 2: // Dracula
        for (final sign in [-1, 1]) {
          line(
            Path()
              ..moveTo(50 + sign * 10, 49)
              ..lineTo(50 + sign * 24, 43),
            hair,
            4,
          );
        }
      case 3: // Pinocchio
        fill(
          Path()
            ..moveTo(18, 33)
            ..lineTo(59, 4)
            ..lineTo(78, 33)
            ..close(),
          gold,
        );
        box(12, 27, 75, 8, 4, coral);
        oval(74 + wind * 2, 16, 10, 25, snow);
      case 4: // Puss in Boots
        oval(46, 27, 56, 39, night);
        box(19, 21, 54, 9, 4, coral);
        oval(49, 33, 90, 12, night);
        line(
          Path()
            ..moveTo(67, 28)
            ..quadraticBezierTo(80, 5, 92 + wave * 4, 12),
          snow,
          6,
        );
      case 5: // Sun Wukong
        line(
          Path()
            ..moveTo(15, 37)
            ..quadraticBezierTo(24, 22, 49, 32)
            ..quadraticBezierTo(70, 21, 85, 37),
          gold,
          6,
        );
        for (final x in [44.0, 56.0]) {
          oval(x, 34, 13, 12, gold);
        }
        gem(50, 30, 8, coral);
      case 6: // Captain Nemo
        oval(50, 23, 74, 32, pearl);
        box(18, 26, 64, 11, 4, night);
        oval(50, 37, 56, 10, dark);
        gem(50, 23, 10, gold);
      case 7: // White Rabbit
        for (final sign in [-1, 1]) {
          oval(50 + sign * 11, 91, 23, 17, coral);
        }
        oval(50, 90, 12, 12, gold);
      case 8: // Cheshire Cat
        for (final x in [37.0, 50.0, 63.0]) {
          fill(
            Path()
              ..moveTo(x - 5, 21)
              ..lineTo(x, 38)
              ..lineTo(x + 5, 21)
              ..close(),
            hair,
          );
        }
      case 9: // Snow Queen
        fill(
          Path()
            ..moveTo(26, 32)
            ..lineTo(17, 11)
            ..lineTo(40, 22)
            ..lineTo(50, 1)
            ..lineTo(60, 22)
            ..lineTo(83, 11)
            ..lineTo(74, 32)
            ..close(),
          const Color(0xff558dda),
        );
        gem(50, 24, 13 + wave * 3, snow);
      case 10: // Robin Hood
        fill(
          Path()
            ..moveTo(11, 35)
            ..quadraticBezierTo(39, -4, 89, 13)
            ..lineTo(73, 34)
            ..close(),
          dark,
        );
        line(
          Path()
            ..moveTo(16, 32)
            ..lineTo(78, 30),
          hue,
          8,
        );
        line(
          Path()
            ..moveTo(67, 29)
            ..lineTo(87 + wave * 4, 9),
          coral,
          7,
        );
      case 11: // D'Artagnan
        box(19, 7, 58, 27, 9, night);
        box(19, 23, 58, 8, 2, gold);
        oval(48, 34, 90, 12, night);
        line(
          Path()
            ..moveTo(68, 31)
            ..quadraticBezierTo(76, 8, 94, 12 + wave * 4),
          pearl,
          6,
        );
    }
    for (final side in [-1, 1]) {
      final x = 50 + side * 15.0;
      if (n == 7 || n == 1 && side == 1) oval(x, 55, 28, 28, gold);
      if (expression == 1 && side == 1 || expression == 3) {
        line(
          Path()
            ..moveTo(x - 8, 56)
            ..quadraticBezierTo(x, 47 - bounce * 3, x + 8, 56),
          night,
          3.8,
        );
      } else if (expression == 2) {
        heart(x, 55, .91 + .08 * bounce, coral);
      } else {
        canvas.save();
        canvas.translate(x, 55);
        canvas.scale(1, blink);
        oval(0, 0, 22, 21, snow);
        oval(wave * 3, 0, 14, 19, n == 2 ? coral : dark);
        oval(wave * 3, 0, 9, 14, night);
        oval(-3, -4, 5, 5, snow);
        oval(3, 3, 2, 2, snow);
        canvas.restore();
      }
      if ([4, 7, 8].contains(n)) {
        for (final y in [65.0, 70.0]) {
          line(
            Path()
              ..moveTo(50 + side * 17, y)
              ..lineTo(50 + side * 40, y + (y - 67) * 2 + wind * 3),
            night,
            1.7,
          );
        }
      }
    }
    final grin = n == 8 || expression == 3;
    if (grin) {
      fill(
        Path()
          ..moveTo(31, 68)
          ..quadraticBezierTo(50, 73, 69, 68)
          ..quadraticBezierTo(50, 97 + bounce * 4, 31, 68),
        night,
      );
      oval(50, 78, 15, 5, coral);
      line(
        Path()
          ..moveTo(37, 71)
          ..quadraticBezierTo(50, 75, 63, 71),
        snow,
        3,
      );
    } else {
      line(
        Path()
          ..moveTo(41, 72)
          ..quadraticBezierTo(50, 80 + bounce * 4, 59, 72),
        n == 6 || n == 11 ? snow : night,
        3,
      );
    }
    if (n == 2) {
      for (final x in [43.0, 57.0]) {
        fill(
          Path()
            ..moveTo(x - 3, 72)
            ..lineTo(x, 81)
            ..lineTo(x + 3, 72)
            ..close(),
          snow,
        );
      }
    }
    if (n == 3) box(47, 62, 21 + wave * 10, 7, 4, const Color(0xffbd5e32));
    if (n == 6 || n == 11) {
      for (final s in [-1, 1]) {
        line(
          Path()
            ..moveTo(50, 66)
            ..quadraticBezierTo(50 + s * 14, 75, 50 + s * 22, 64 + wave * 3),
          brown,
          6,
        );
      }
    }
    if ([4, 7, 8].contains(n)) oval(50, 65, 10, 7, night);
    if (n == 1) {
      final x = 66 + 5 * wave;
      line(
        Path()
          ..moveTo(x + 8, 66)
          ..lineTo(x + 25, 88),
        brown,
        7,
      );
      oval(x, 55, 32, 32, pearl.withValues(alpha: .36));
      canvas.drawCircle(
        Offset(x, 55),
        16,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 3
          ..color = gold,
      );
    }
    gem(83, 36 + wave * 8, 6 + bounce * 3, snow);
    canvas.restore();
  }

  @override
  bool shouldRepaint(Portrait old) =>
      id != old.id || _clock != old._clock || _phase != old._phase;
  Future<String> avatar() async {
    final recorder = ui.PictureRecorder();
    paint(Canvas(recorder), const Size.square(192));
    final picture = recorder.endRecording();
    final image = await picture.toImage(192, 192);
    picture.dispose();
    try {
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      final still = id >= groupStart && id < groupStart + groupCount
          ? await makeGroupAvatar(bytes!.buffer.asUint8List())
          : await makeAvatar(bytes!.buffer.asUint8List());
      final jpeg = unb64(still);
      if (jpeg.length + _tag.length - 1 > maxAvatar) return still;
      return b64([..._tag, id, ...jpeg.skip(2)]);
    } finally {
      image.dispose();
    }
  }
}

/// Loop visible profile artwork and suspend it outside the viewport.
class CharacterAvatar extends StatefulWidget {
  const CharacterAvatar(
    this.id, {
    super.key,
    required this.size,
    this.gallery = false,
    this.loop = false,
  });
  final int id;
  final double size;
  final bool gallery, loop;
  @override
  State<CharacterAvatar> createState() => _CharacterAvatarState();
}

class _CharacterAvatarState extends State<CharacterAvatar>
    with SingleTickerProviderStateMixin {
  late final _animation = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1150),
  );
  bool _on = false;
  Timer? _delay;
  late final AppLifecycleListener _lifecycle;
  ScrollPosition? _scroll;
  bool _enabled = false, _pending = false;
  Size _screen = Size.zero;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(onStateChange: (_) => _check());
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _enabled =
        TickerMode.valuesOf(context).enabled &&
        !MediaQuery.disableAnimationsOf(context) &&
        ModalRoute.isCurrentOf(context) != false;
    _screen = MediaQuery.sizeOf(context);
    final position = Scrollable.maybeOf(context)?.position;
    if (position != _scroll) {
      _scroll?.removeListener(_check);
      _scroll = position;
      _scroll?.addListener(_check);
    }
    _check();
  }

  void _check() {
    final state = WidgetsBinding.instance.lifecycleState;
    if (!_enabled || (state != null && state != AppLifecycleState.resumed)) {
      _setPlaying(false);
      return;
    }
    if (_scroll == null) {
      _setPlaying(true);
      return;
    }
    if (_pending) return;
    _pending = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _pending = false;
      if (!mounted || !_enabled || _scroll == null) return;
      final current = WidgetsBinding.instance.lifecycleState;
      if (current != null && current != AppLifecycleState.resumed) return;
      final box = context.findRenderObject();
      final viewport = _scroll!.context.notificationContext?.findRenderObject();
      if (box is! RenderBox ||
          !box.attached ||
          !box.hasSize ||
          viewport is! RenderBox ||
          !viewport.attached ||
          !viewport.hasSize) {
        _setPlaying(false);
        return;
      }
      // A settings sheet can clip rows while they are still within the screen.
      final visible = (Offset.zero & _screen).intersect(
        viewport.localToGlobal(Offset.zero) & viewport.size,
      );
      _setPlaying(
        !visible.isEmpty &&
            visible.overlaps(box.localToGlobal(Offset.zero) & box.size),
      );
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  void _setPlaying(bool on) {
    if (_on == on) return;
    _on = on;
    _schedule();
  }

  @override
  void didUpdateWidget(CharacterAvatar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.id != widget.id ||
        oldWidget.gallery != widget.gallery ||
        oldWidget.loop != widget.loop ||
        oldWidget.size != widget.size) {
      _schedule();
    }
  }

  void _schedule() {
    _delay?.cancel();
    _animation.reset();
    if (!_on) return;
    _delay = Timer(
      Duration(
        milliseconds: widget.gallery
            ? (widget.id % Portrait.groupStart) * 24
            : (widget.id % 5) * 90,
      ),
      () {
        if (!mounted || !_on) return;
        if (widget.loop ||
            widget.gallery ||
            widget.size >= 76 ||
            widget.id >= Portrait.groupStart) {
          _animation.repeat(period: const Duration(milliseconds: 3200));
        } else {
          _animation.forward();
        }
      },
    );
  }

  @override
  void dispose() {
    _delay?.cancel();
    _scroll?.removeListener(_check);
    _lifecycle.dispose();
    _animation.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => RepaintBoundary(
    // Let the render object repaint directly without rebuilding every frame.
    child: CustomPaint(
      size: Size.square(widget.size),
      painter: Portrait._animated(widget.id, _animation),
    ),
  );
}
