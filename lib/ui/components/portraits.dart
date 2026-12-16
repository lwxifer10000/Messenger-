import 'dart:ui' as ui;
import 'package:material_ui/material_ui.dart';
import '../../util/avatar_image_processing.dart';

/// Original portraits. Render the same vectors in the chooser and in the
/// JPEG sent to older contacts, without font or emoji dependencies.
class Portrait extends CustomPainter {
  const Portrait(this.id);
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
    dot(50, 50, 50, base);
    canvas.clipPath(Path()..addOval(const Rect.fromLTWH(0, 0, 100, 100)));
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
    box(21, 19, 58, 60, family == 4 ? 13 : 27, face);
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
      dot(x, 48, family == 4 ? 6 : 4, family == 4 ? cream : ink);
      dot(x + 1, 46, 1.3, family == 4 ? base : cream);
      if (n % 3 != 1 && family != 4) {
        dot(x < 50 ? 31 : 69, 56, 3, const Color(0x99ec7164));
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
        ..quadraticBezierTo(50, n.isEven ? 73 : 69, 57, 65),
      Paint()
        ..color = family == 0 && n.isEven ? cream : ink
        ..style = PaintingStyle.stroke
        ..strokeCap = StrokeCap.round
        ..strokeWidth = 2.6,
    );
    canvas.restore();
  }

  @override
  bool shouldRepaint(Portrait old) => id != old.id;
  Future<String> avatar() async {
    final recorder = ui.PictureRecorder();
    paint(Canvas(recorder), const Size.square(192));
    final picture = recorder.endRecording();
    final image = await picture.toImage(192, 192);
    picture.dispose();
    try {
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      return await makeAvatar(bytes!.buffer.asUint8List());
    } finally {
      image.dispose();
    }
  }
}
