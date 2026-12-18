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
  static const _tag = [0xff, 0xd8, 0xff, 0xfe, 0, 9, 77, 83, 71, 65, 86, 1];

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
    return id >= 0 && id < count ? id : null;
  }

  final int id;
  static const count = 48;
  static const palette = [
    0xff4277c9,
    0xff198e83,
    0xffde7951,
    0xff875db7,
    0xffab4969,
    0xff407590,
    0xff7270c6,
    0xff329a69,
  ];
  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.scale(size.width / 100, size.height / 100);
    final family = id ~/ 8, n = id % 8;
    const ink = Color(0xff242138), cream = Color(0xfffff1d8);
    final base = Color(palette[n]);
    final accent = Color(palette[(n + 3) % 8]);
    final hair = Color(
      const [
        0xff3d2932,
        0xff883838,
        0xff201c2b,
        0xffe39744,
        0xff463147,
        0xff703921,
        0xffefe0cd,
        0xff352e51,
      ][n],
    );
    final skin = Color(
      const [0xffffce9e, 0xffac6246, 0xffe09865, 0xff75422f][n % 4],
    );
    final face = family == 4
        ? const Color(0xffc7e9ed)
        : family == 3
        ? Color(const [0xffed9243, 0xff9990a3, 0xffe5b181, 0xff878593][n % 4])
        : skin;
    void dot(double x, double y, double r, Color color) =>
        canvas.drawCircle(Offset(x, y), r, Paint()..color = color);
    void box(double x, double y, double w, double h, double r, Color color) =>
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            Rect.fromLTWH(x, y, w, h),
            Radius.circular(r),
          ),
          Paint()..color = color,
        );
    final lift = math.pow(math.sin(phase * math.pi), 2).toDouble();
    final blink = (1 - (phase - .46).abs() * 12).clamp(0.0, 1.0);
    canvas.drawCircle(
      const Offset(50, 50),
      50,
      Paint()
        ..shader = ui.Gradient.linear(
          const Offset(10, 4),
          const Offset(85, 92),
          [Color.lerp(base, cream, .32)!, base, Color.lerp(base, ink, .18)!],
          const [0, .62, 1],
        ),
    );

    canvas.clipPath(Path()..addOval(const Rect.fromLTWH(0, 0, 100, 100)));
    for (final (x, y, r) in [
      (12.0, 46.0, 3.8),
      (87.0, 34.0, 5.6),
      (81.0, 75.0, 3.0),
    ]) {
      canvas.save();
      canvas.translate(x, y);
      canvas.scale(1 + lift * .35);
      canvas.drawPath(
        Path()
          ..moveTo(0, -r)
          ..quadraticBezierTo(1, -1, r, 0)
          ..quadraticBezierTo(1, 1, 0, r)
          ..quadraticBezierTo(-1, 1, -r, 0)
          ..quadraticBezierTo(-1, -1, 0, -r),
        Paint()..color = cream.withValues(alpha: .77),
      );
      canvas.restore();
    }
    canvas.translate(50, 50 - 3 * lift);
    canvas.rotate((n.isEven ? 1 : -1) * .12 * math.sin(phase * 2 * math.pi));
    canvas.translate(-50, -50);
    if (family == 1) box(14, 12, 72, 81, 33, hair);
    dot(50, 112, 38, accent);
    box(42, 68, 16, 19, 6, face);
    for (final x in [22.0, 78.0]) {
      dot(x, 53, 7, face);
      if (family == 3) {
        if (n.isEven) {
          canvas.drawPath(
            Path()
              ..moveTo(x - 12, 36)
              ..lineTo(x, 7)
              ..lineTo(x + 13, 36)
              ..close(),
            Paint()..color = face,
          );
        } else {
          dot(x, 26, 13, face);
          dot(x, 26, 8, cream);
        }
      }
      if (family == 2) {
        for (var j = 0; j < 4; j++) {
          dot(x, 23 + j * 7.0, 13, accent);
        }
      }
    }
    box(18, 19, 64, 63, family == 4 ? 16 : 30, Color.lerp(face, ink, .2)!);
    box(18, 17, 64, 63, family == 4 ? 16 : 30, face);
    if (family == 3 && n.isEven) {
      for (final x in [22.0, 78.0]) {
        canvas.drawPath(
          Path()
            ..moveTo(x - 6, 29)
            ..lineTo(x, 14)
            ..lineTo(x + 7, 27),
          Paint()..color = const Color(0xffef9d93),
        );
      }
    }
    if (family < 3) {
      for (var i = 0; i < 5; i++) {
        dot(
          29 + i * 10.0,
          26 - (i % 3) * 3.0,
          11 + (n % 3).toDouble(),
          family == 2 ? accent : hair,
        );
      }
      if (family == 1) dot(71, 17, 13, hair);
      if (family == 0 && n.isEven) box(31, 62, 38, 18, 9, hair);
    }
    if (family == 4) {
      box(47, 9, 6, 14, 2, ink);
      dot(50, 9, 6, accent);
      box(25, 34, 50, 28, 12, ink);
    }
    if (family == 5) {
      box(21, 12, 58, 25, 11, accent);
      box(10, 30, 80, 7, 3, cream);
      box(31, 75, 38, 9, 4, cream);
    }
    for (final x in [38.0, 62.0]) {
      if (n % 3 == 1 && family != 4) {
        dot(x, 48, 11, ink);
        dot(x, 48, 9, cream);
      }
      final wink = x < 50 || id % 3 != 0 ? blink : 0.0;
      final eye = family == 4 ? cream : ink;
      canvas.save();
      canvas.translate(x + lift * (n.isEven ? 1 : -1), 48);
      canvas.scale(1.0, 1.0 - wink * .86);
      dot(0, 0, 5.6, eye);
      if (wink < .7) {
        dot(-1.6, -2, 1.9, family == 4 ? base : cream);
        dot(2.2, 1.7, .85, family == 4 ? accent : cream);
      }
      canvas.restore();
      if (family != 4) {
        box(
          x < 50 ? 24 : 65,
          n % 3 == 1 ? 60 : 56,
          11,
          5,
          3,
          const Color(0x96ff737b),
        );
      }
      if (family == 3 && n.isOdd) {
        dot(x < 50 ? 29 : 71, 61, 1.1, ink);
        dot(x < 50 ? 32 : 68, 63, 1.1, ink);
      }
    }
    if (family == 3) {
      dot(50, 63, 12, cream);
      box(45, 55, 10, 7, 4, ink);
    }
    if (family == 2) dot(50, 57, 7, const Color(0xffdb4157));
    canvas.drawPath(
      Path()
        ..moveTo(43, 65)
        ..quadraticBezierTo(50, (n.isEven ? 73 : 70) + 4 * lift, 57, 65),
      Paint()
        ..color = family == 0 && n.isEven ? cream : ink
        ..style = PaintingStyle.stroke
        ..strokeCap = StrokeCap.round
        ..strokeWidth = 2.6,
    );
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
      final still = await makeAvatar(bytes!.buffer.asUint8List());
      final jpeg = unb64(still);
      if (jpeg.length + _tag.length - 1 > maxAvatar) return still;
      return b64([..._tag, id, ...jpeg.skip(2)]);
    } finally {
      image.dispose();
    }
  }
}

/// A short greeting on entry. Stagger the gallery instead of animating
/// every character on every frame. Respect Android's reduced motion.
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
    if (oldWidget.id != widget.id || oldWidget.gallery != widget.gallery) {
      _schedule();
    }
  }

  void _schedule() {
    _delay?.cancel();
    _animation.reset();
    if (!_on) return;
    _delay = Timer(
      Duration(
        milliseconds: widget.gallery ? widget.id * 105 : (widget.id % 5) * 90,
      ),
      () {
        if (mounted && _on) _animation.forward();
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
