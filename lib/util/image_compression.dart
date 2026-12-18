import 'package:flutter/foundation.dart';
import 'package:image/image.dart' as img;

const int maxImageSide = 1600;
const int imageQuality = 80;

typedef CompressedImage = ({Uint8List bytes, String type});

CompressedImage _compress(Uint8List bytes) {
  final decoded = img.decodeImage(bytes);
  if (decoded == null) throw const FormatException('Unsupported image');
  // Never reuse the source container. It may still carry EXIF, XMP or IPTC.
  if (decoded.numFrames > 1) {
    for (final frame in decoded.frames) {
      frame.exif = img.ExifData();
      frame.textData = null;
      frame.iccProfile = null;
    }
    return (bytes: img.encodeGif(decoded), type: 'image/gif');
  }
  var image = img.bakeOrientation(decoded);
  final longest = image.width > image.height ? image.width : image.height;
  if (longest > maxImageSide) {
    image = image.width >= image.height
        ? img.copyResize(
            image,
            width: maxImageSide,
            interpolation: img.Interpolation.average,
          )
        : img.copyResize(
            image,
            height: maxImageSide,
            interpolation: img.Interpolation.average,
          );
  }
  image.exif = img.ExifData();
  image.textData = null;
  image.iccProfile = null;
  if (image.hasAlpha) {
    return (bytes: img.encodePng(image), type: 'image/png');
  }
  return (
    bytes: img.encodeJpg(image, quality: imageQuality),
    type: 'image/jpeg',
  );
}

Future<CompressedImage> compressImage(Uint8List bytes, String type) =>
    compute(_compress, bytes);
