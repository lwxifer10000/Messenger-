import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;
import '../../util/byte_encoding.dart' show b64, unb64;
import 'package:material_ui/material_ui.dart';
import '../../util/avatar_image_processing.dart';

/// Original portraits. Render the same vectors in the chooser and in the
/// JPEG sent to older contacts, without font or emoji dependencies.
class Portrait extends CustomPainter {
  const Portrait(this.id, {this.phase = 0});
  final double phase;
  // A bounded identifier in a JPEG comment. Older clients simply display
  // the still. Never decode animation data or load assets from a contact.
  static const _tag = [0xff, 0xd8, 0xff, 0xfe, 0, 9, 77, 83, 71, 65, 86, 2];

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
    return id < count || (id >= groupStart && id < groupStart + groupCount)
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
  static const count = 48, groupStart = 64, groupCount = 12;
  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.scale(size.width / 100, size.height / 100);
    canvas.clipPath(Path()..addOval(const Rect.fromLTWH(0, 0, 100, 100)));
    final family = id ~/ 8, n = id % 8;
    const night = Color(0xff171430), snow = Color(0xfffff8ee);
    final hue = Color(palette[n]);
    final pale = Color.lerp(hue, snow, .52)!;
    final dark = Color.lerp(hue, night, .72)!;
    final coat = Color.lerp(hue, night, .48)!;
    final skin = Color(
      const [0xffffd6bd, 0xffbb7253, 0xfff0a671, 0xff894c41][n % 4],
    );
    final hair = Color(
      const [
        0xff332443,
        0xffffc66b,
        0xff25354c,
        0xffededfc,
        0xff4741ab,
        0xff9b2648,
        0xff413361,
        0xff316182,
      ][n],
    );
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
    void fill(Path p, Color c) => canvas.drawPath(p, Paint()..color = c);
    void line(Path p, Color c, double width) => canvas.drawPath(
      p,
      Paint()
        ..color = c
        ..style = PaintingStyle.stroke
        ..strokeWidth = width
        ..strokeCap = StrokeCap.round,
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
    canvas.drawPaint(
      Paint()
        ..shader = ui.Gradient.linear(
          const Offset(12, 0),
          const Offset(79, 98),
          [dark, hue, pale],
          const [0, .5, 1],
        ),
    );
    oval(56 + wave * 5, 41, 71, 71, pale.withValues(alpha: .28));
    for (var i = 0; i < 8; i++) {
      gem(
        (i * 37 + 9) % 100.0,
        (i * 17 + 100 - phase * 100) % 100,
        3 + math.sin(i + angle) * 1.5,
        snow,
      );
    }
    if (id >= groupStart) {
      final kind = (id - groupStart) ~/ 4;
      canvas.translate(50, 50);
      canvas.rotate(wave * .1);
      for (final direction in [-1, 1]) {
        canvas.save();
        canvas.rotate(direction * angle);
        canvas.drawArc(
          Rect.fromCircle(center: Offset.zero, radius: 36 + 5.0 * direction),
          direction * 1.7,
          3.8,
          false,
          Paint()
            ..color = snow.withValues(alpha: .68)
            ..strokeCap = StrokeCap.round
            ..strokeWidth = 1.8
            ..style = PaintingStyle.stroke,
        );
        gem(36 + 5.0 * direction, 0, 6, pale);
        canvas.restore();
      }
      canvas.scale(.96 + .065 * bounce);
      oval(0, 0, 64, 64, dark);
      if (kind == 0) {
        for (final sign in [-1, 1]) {
          final x = sign * 16.0;
          oval(x, -4 + sign * wave * 3, 13, 13, hue);
          oval(x, 10 + sign * wave * 3, 19, 14, hue);
        }
        oval(0, -9, 24, 24, dark);
        oval(0, -9, 18, 18, snow);
        oval(0, 13, 30, 22, dark);
        oval(0, 13, 25, 18, snow);
      } else if (kind == 1) {
        canvas.rotate(-.53 + .15 * wind);
        fill(
          Path()
            ..moveTo(-8, 8)
            ..lineTo(0, 22 + bounce * 6)
            ..lineTo(8, 8)
            ..close(),
          hue,
        );
        fill(
          Path()
            ..moveTo(-11, 1)
            ..lineTo(-18, 13)
            ..lineTo(18, 13)
            ..lineTo(11, 1)
            ..quadraticBezierTo(12, -16, 0, -25)
            ..quadraticBezierTo(-12, -16, -11, 1),
          snow,
        );
        oval(0, -5, 13, 13, dark);
        oval(0, -5, 8, 8, hue);
      } else {
        fill(
          Path()
            ..moveTo(-20, 10)
            ..lineTo(-24, -12)
            ..lineTo(-10, -3)
            ..lineTo(0, -20)
            ..lineTo(10, -3)
            ..lineTo(24, -12)
            ..lineTo(20, 10)
            ..close(),
          pale,
        );
        line(
          Path()
            ..moveTo(-17, 16)
            ..lineTo(17, 16),
          snow,
          4,
        );
        gem(0, 0, 7 + bounce * 2, hue);
      }
      canvas.restore();
      return;
    }
    canvas.translate(50 + wave * 2, 53 + bounce * 2);
    canvas.rotate(.075 * wave);
    canvas.translate(-50, -53);
    oval(50, 103, 74, 57, night);
    oval(50, 106, 65, 56, coat);
    fill(
      Path()
        ..moveTo(30, 77)
        ..lineTo(50, 97)
        ..lineTo(70, 77)
        ..close(),
      pale,
    );
    final animal = family >= 4;
    final pilot = family == 2, masked = family == 3;
    final face = animal ? (family == 4 ? pale : hue) : skin;
    if (family == 1) {
      for (final x in [23.0, 77.0]) {
        oval(x, 26 + wind * 3, 34, 36, hair);
        oval(x - 2, 20 + wind * 3, 17, 7, pale.withValues(alpha: .55));
      }
    }
    if (!animal) {
      oval(
        50,
        48,
        80,
        78,
        pilot
            ? snow
            : masked
            ? dark
            : hair,
      );
    }
    for (final side in [-1, 1]) {
      canvas.save();
      if (side == 1) {
        canvas.translate(100, 0);
        canvas.scale(-1, 1);
      }
      if (family == 4) {
        canvas.rotate(.035 * bounce);
        fill(
          Path()
            ..moveTo(14, 49)
            ..quadraticBezierTo(5, 2, 16, 10)
            ..lineTo(46, 27)
            ..close(),
          pale,
        );
        fill(
          Path()
            ..moveTo(18, 37)
            ..lineTo(15, 17)
            ..lineTo(34, 28)
            ..close(),
          hue,
        );
      } else if (family == 5) {
        oval(21, 29 + wind * 3, 36, 36, hue);
        oval(21, 29 + wind * 3, 22, 22, dark);
      } else if (pilot) {
        oval(14, 54, 17, 34, night);
        oval(13, 54, 10, 26, hue);
      } else if (!masked) {
        oval(18, 57, 15, 19, skin);
      }
      canvas.restore();
    }
    oval(50, 54, animal ? 82 : 67, animal ? 70 : 61, face);
    if (family < 2) {
      final fringe = Path()
        ..moveTo(13, 59)
        ..lineTo(9, 34)
        ..lineTo(18, 35);
      if (family == 0) {
        fringe
          ..lineTo(10 + wind * 4, 17)
          ..lineTo(32, 23)
          ..lineTo(30, 7)
          ..lineTo(48, 17)
          ..lineTo(65 + wind * 5, 3)
          ..lineTo(65, 18)
          ..lineTo(90, 14)
          ..lineTo(82, 31);
      } else {
        fringe.quadraticBezierTo(44, 0, 82, 28);
      }
      fringe
        ..lineTo(91, 33)
        ..lineTo(84, 58)
        ..lineTo(69, 32)
        ..quadraticBezierTo(60, 45, 46 + wind * 3, 46)
        ..lineTo(50, 33)
        ..quadraticBezierTo(41, 45, 27, 46)
        ..lineTo(32, 34)
        ..close();
      fill(fringe, hair);
      line(
        Path()
          ..moveTo(24, 30)
          ..quadraticBezierTo(36, 19, 47, 22),
        snow.withValues(alpha: .4),
        3,
      );
      if (family == 1) gem(76, 31, 9, snow);
    }
    if (pilot || masked) {
      oval(50, 52, 71, masked ? 41 : 58, night);
      if (masked) {
        fill(
          Path()
            ..moveTo(16, 60)
            ..quadraticBezierTo(50, 66, 84, 60)
            ..lineTo(72, 81)
            ..quadraticBezierTo(50, 94, 28, 81)
            ..close(),
          coat,
        );
        gem(50, 23, 9, pale);
      } else {
        line(
          Path()
            ..moveTo(23, 40)
            ..quadraticBezierTo(30, 29, 44, 29),
          snow.withValues(alpha: .55),
          3,
        );
      }
    }
    for (final side in [-1, 1]) {
      canvas.save();
      canvas.translate(50 + side * 15.0, 55);
      canvas.scale(side.toDouble(), blink);
      if (pilot || masked) {
        oval(0, 0, 11, 15, hue.withValues(alpha: .45));
        oval(0, 0, 6, 12, pale);
      } else {
        oval(0, 0, animal ? 13 : 18, 19, snow);
        oval(wave * 1.6, 0, 13, 19, night);
        oval(wave * 1.6, 3, 10, 11, coat);
        oval(wave * 1.6, 6, 8, 4, hue);
        oval(-3, -4, 5, 5, snow);
        oval(3, 2, 2, 2, snow);
        if (!animal) {
          line(
            Path()
              ..moveTo(-8, -6)
              ..quadraticBezierTo(0, -12, 11, -9 - bounce),
            night,
            2.4,
          );
        }
      }
      canvas.restore();
      if (!pilot && !masked) {
        oval(50 + side * 23.0, 66, 10, 4, const Color(0x88fa5376));
      }
    }
    if (animal) oval(50, 65, 8, 5, night);
    if (!masked) {
      line(
        Path()
          ..moveTo(44, 70)
          ..quadraticBezierTo(50, 75 + bounce * 3, 56, 70),
        pilot ? pale : night,
        2.4,
      );
    }
    gem(50, 94, 6 + wave * 2, hue);
    gem(85 + wave * 4, 72 + bounce * 3, 7 + wind * 3, snow);
    canvas.restore();
  }

  @override
  bool shouldRepaint(Portrait old) => id != old.id || phase != old.phase;
  Future<String> avatar() async {
    final recorder = ui.PictureRecorder();
    paint(Canvas(recorder), const Size.square(192));
    final picture = recorder.endRecording();
    final image = await picture.toImage(192, 192);
    picture.dispose();
    try {
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      final still = id >= groupStart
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

/// Keep motion brief in lists and continuous in the chooser and profile.
class CharacterAvatar extends StatefulWidget {
  const CharacterAvatar(
    this.id, {
    super.key,
    required this.size,
    this.gallery = false,
  });
  final int id;
  final double size;
  final bool gallery;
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
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final on =
        TickerMode.valuesOf(context).enabled &&
        !MediaQuery.disableAnimationsOf(context);
    if (_on == on) return;
    _on = on;
    _schedule();
  }

  @override
  void didUpdateWidget(CharacterAvatar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.id != widget.id ||
        oldWidget.gallery != widget.gallery ||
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
        if (widget.gallery ||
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
    _animation.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => RepaintBoundary(
    child: AnimatedBuilder(
      animation: _animation,
      builder: (context, _) => CustomPaint(
        size: Size.square(widget.size),
        painter: Portrait(widget.id, phase: _animation.value),
      ),
    ),
  );
}
