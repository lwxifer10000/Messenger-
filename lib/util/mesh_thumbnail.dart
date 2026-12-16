import 'dart:convert';
import 'dart:typed_data';
import 'package:image/image.dart' as img;

/// M32: a 16-colour RGB palette followed by two pixels per byte.
/// Fixed dimensions bound memory even for untrusted incoming messages.
const _tag = 'm32:';
const _palette = 48;
const _length = _palette + 512;

String encodeMeshThumbnail(Uint8List bytes) {
  final decoded = img.decodeImage(bytes, frame: 0);
  if (decoded == null) throw const FormatException('image');
  final source = img.bakeOrientation(decoded);
  final square = img.copyResizeCropSquare(
    source,
    size: 32,
    interpolation: img.Interpolation.average,
  );
  final small = img.quantize(
    square,
    numberOfColors: 16,
    method: img.QuantizeMethod.octree,
  );
  final data = Uint8List(_length);
  final colors = <int, int>{};
  for (final pixel in small) {
    final rgb =
        (pixel.r.toInt() << 16) | (pixel.g.toInt() << 8) | pixel.b.toInt();
    final index = colors.putIfAbsent(rgb, () => colors.length);
    if (index >= 16) throw const FormatException('palette');
    data[index * 3] = rgb >> 16;
    data[index * 3 + 1] = rgb >> 8;
    data[index * 3 + 2] = rgb;
    final n = pixel.y * 32 + pixel.x;
    data[_palette + n ~/ 2] |= index << ((n % 2) * 4);
  }
  return '$_tag${base64Url.encode(data)}';
}

Uint8List? meshPixels(String? text) {
  if (text == null || text.length != 752 || !text.startsWith(_tag)) return null;
  try {
    final data = base64Url.decode(text.substring(_tag.length));
    return data.length == _length ? data : null;
  } on FormatException {
    return null;
  }
}

Uint8List thumbnailPng(Uint8List data) {
  final result = img.Image(width: 32, height: 32);
  for (var n = 0; n < 1024; n++) {
    final i = ((data[_palette + n ~/ 2] >> ((n % 2) * 4)) & 15) * 3;
    result.setPixelRgb(n % 32, n ~/ 32, data[i], data[i + 1], data[i + 2]);
  }
  return img.encodePng(result, level: 0);
}
