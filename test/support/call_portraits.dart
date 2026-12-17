// Render two local sample frames for the call UI tests and previews.
import 'dart:typed_data';
import 'dart:ui' as ui;
import 'package:material_ui/material_ui.dart';
import 'package:ripplo/ui/components/portraits.dart';

Future<Uint8List> picture(int n) async {
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder)
    ..translate(0, 720)
    ..rotate(-1.57079632679);
  final primary = Color(Portrait.palette[n % 8]);
  const area = Rect.fromLTWH(0, 0, 720, 1280);
  canvas.drawRect(
    area,
    Paint()
      ..shader = ui.Gradient.linear(Offset.zero, const Offset(720, 1280), [
        primary,
        const Color(0xff141e33),
      ]),
  );
  for (final (center, radius) in [
    (const Offset(35, 430), 220.0),
    (const Offset(636, 897), 330.0),
  ]) {
    canvas.drawCircle(center, radius, Paint()..color = const Color(0x12ffffff));
  }
  canvas.translate(106, 360);
  Portrait(n).paint(canvas, const Size(508, 508));
  final pic = recorder.endRecording();
  final image = await pic.toImage(1280, 720);
  final pixels = await image.toByteData(format: ui.ImageByteFormat.png);
  image.dispose();
  pic.dispose();
  return Uint8List.fromList([1, ...pixels!.buffer.asUint8List()]);
}
