import 'dart:math' as math;
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:image/image.dart' as img;
import 'byte_encoding.dart';

const radioBody = 192;
int photoFragments(int bytes) => (bytes + radioBody - 1) ~/ radioBody;
String originalHash(Uint8List bytes) => sha256.convert(bytes).toString();

String originalMime(Uint8List bytes) {
  if (bytes.length >= 3 &&
      bytes[0] == 255 &&
      bytes[1] == 216 &&
      bytes[2] == 255) {
    return 'image/jpeg';
  }
  if (bytes.length >= 8 && hex(bytes.take(8).toList()) == '89504e470d0a1a0a') {
    return 'image/png';
  }
  throw const FormatException('photo type');
}

typedef PhotoPreview = ({String original, Uint8List pixels});

/// MP1 contains only width, height, 16 RGB triples and two indexes per byte.
/// The original file digest is kept locally to check a later re-selection.
PhotoPreview preparePhoto(({Uint8List bytes, int edge}) input) {
  final bytes = input.bytes;
  final jpeg = originalMime(bytes) == 'image/jpeg';
  final img.Decoder reader = jpeg ? img.JpegDecoder() : img.PngDecoder();
  final info = reader.startDecode(bytes);
  if (info == null ||
      info.width < 2 ||
      info.height < 2 ||
      info.width * info.height > (jpeg ? 50000000 : 16000000)) {
    throw const FormatException('photo bounds');
  }
  final extent = math.max(info.width, info.height);
  final scale = [8, 4, 2, 1].firstWhere((s) => s == 1 || extent >= s * 160);
  final decoded = jpeg
      ? img.JpegDecoder(scale: scale).decode(bytes)
      : reader.decodeFrame(0);
  if (decoded == null) throw const FormatException('photo');
  final src = img.bakeOrientation(decoded);
  final factor = math.min(
    1.0,
    math.min(
      input.edge.clamp(2, 80) / math.max(src.width, src.height),
      math.sqrt(4800 / (src.width * src.height)),
    ),
  );
  int size(int side) => ((side * factor / 2).floor() * 2).clamp(2, 80);
  final w = size(src.width), h = size(src.height);
  final small = img.copyResize(
    src,
    width: w,
    height: h,
    interpolation: img.Interpolation.average,
  );
  final result = img.quantize(
    small.convert(format: img.Format.uint8, numChannels: 3),
    numberOfColors: 16,
    method: img.QuantizeMethod.octree,
  );
  final data = Uint8List(50 + w * h ~/ 2)
    ..[0] = w
    ..[1] = h;
  final colors = <int, int>{};
  for (final p in result) {
    final rgb = (p.r.toInt() << 16) | (p.g.toInt() << 8) | p.b.toInt();
    final index = colors.putIfAbsent(rgb, () => colors.length);
    if (index >= 16) throw const FormatException('palette');
    data[2 + index * 3] = rgb >> 16;
    data[3 + index * 3] = rgb >> 8;
    data[4 + index * 3] = rgb;
    final n = p.y * w + p.x;
    data[50 + n ~/ 2] |= index << ((n % 2) * 4);
  }
  return (original: originalHash(bytes), pixels: data);
}

/// Never run a general-purpose image decoder on remote radio bytes.
Uint8List previewPng(Uint8List data) {
  if (data.length < 52 || data.length > 2450) {
    throw const FormatException('size');
  }
  final w = data[0], h = data[1];
  if (w < 2 ||
      h < 2 ||
      w > 80 ||
      h > 80 ||
      w.isOdd ||
      h.isOdd ||
      data.length != 50 + w * h ~/ 2) {
    throw const FormatException('dimensions');
  }
  final image = img.Image(width: w, height: h);
  for (var n = 0; n < w * h; n++) {
    final i = 2 + ((data[50 + n ~/ 2] >> ((n % 2) * 4)) & 15) * 3;
    image.setPixelRgb(n % w, n ~/ w, data[i], data[i + 1], data[i + 2]);
  }
  return img.encodePng(image, level: 0);
}
