import 'dart:typed_data';
import 'dart:math' as math;
import 'package:image/image.dart' as img;
import 'radio_photo.dart' show originalMime;

const briarPartLimit = 32668;

Uint8List briarPhoto(Uint8List bytes) {
  if (bytes.length > 10 * 1024 * 1024) throw const FormatException('size');
  final jpeg = originalMime(bytes) == 'image/jpeg';
  final img.Decoder reader = jpeg ? img.JpegDecoder() : img.PngDecoder();
  final info = reader.startDecode(bytes);
  if (info == null ||
      info.width < 1 ||
      info.height < 1 ||
      info.width * info.height > (jpeg ? 50000000 : 12000000)) {
    throw const FormatException('dimensions');
  }
  final edge = math.max(info.width, info.height);
  final scale = [8, 4, 2, 1].firstWhere((s) => s == 1 || edge >= s * 800);
  final source = jpeg
      ? img.JpegDecoder(scale: scale).decode(bytes)
      : reader.decodeFrame(0);
  if (source == null) throw const FormatException('decode');
  final image = img.bakeOrientation(source);
  for (final size in [800, 600, 400, 256, 160]) {
    final ratio = math.min(1.0, size / math.max(image.width, image.height));
    final mini = img.copyResize(
      image,
      width: math.max(1, (image.width * ratio).round()),
      height: math.max(1, (image.height * ratio).round()),
    );
    // New RGB image, without EXIF, ICC or text metadata.
    final clean = img.Image(width: mini.width, height: mini.height);
    img.compositeImage(clean, mini);
    final encoded = img.encodeJpg(clean, quality: 78);
    if (encoded.length <= briarPartLimit) return encoded;
  }
  throw const FormatException('size');
}

bool briarPreviewAllowed(Uint8List bytes) {
  // Incoming BSP messages already had their variable-size descriptor checked.
  if (bytes.isEmpty || bytes.length > 32 * 1024) return false;
  try {
    final img.Decoder reader = originalMime(bytes) == 'image/jpeg'
        ? img.JpegDecoder()
        : img.PngDecoder();
    final info = reader.startDecode(bytes);
    return info != null &&
        info.width > 0 &&
        info.height > 0 &&
        info.width * info.height <= 4000000 &&
        info.numFrames <= 1;
  } on Exception {
    return false;
  } on RangeError {
    return false;
  }
}
