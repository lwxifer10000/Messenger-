import 'package:flutter/foundation.dart';
import 'package:image/image.dart' as img;
import 'native_sms.dart';
import '../util/radio_photo.dart' show originalMime;

class MmsRow {
  MmsRow(Map row)
    : id = row['id'] as String,
      address = row['address'] as String,
      state = row['state'] as String,
      body = row['body'] as String? ?? '',
      host = row['host'] as String? ?? '',
      date = row['date'] as int,
      expires = row['expires'] as int? ?? 0,
      sim = row['sim'] as int,
      size = row['size'] as int,
      photos = (row['photos'] as int? ?? 0).clamp(0, 32),
      partial = row['partial'] == true;
  final String id, address, state, body, host;
  final int date, expires, sim, size;
  final int photos;
  final bool partial;
  bool get pending => state == 'downloading' || state == 'sending';
  bool get available => state == 'waiting' || state == 'retry';
  String get label => switch (state) {
    'waiting' => 'mmsWaiting',
    'retry' => 'mmsRetry',
    'received' => 'smsIncoming',
    'expired' => 'mmsExpired',
    'downloading' => 'mmsDownloading',
    'sending' => 'mmsSending',
    'submitted' => 'mmsSubmitted',
    'accepted' => 'mmsAccepted',
    _ => 'mmsUnknown',
  };
}

extension MmsChannel on NativeSms {
  Future<List<MmsRow>> mmsList(int count) async {
    final values = await NativeSms.channel.invokeListMethod<Object?>(
      'mmsList',
      {'count': count},
    );
    return (values ?? []).whereType<Map>().map(MmsRow.new).toList();
  }

  Future<int> mmsLimit(int sim) async =>
      await NativeSms.channel.invokeMethod<int>('mmsLimit', {'sim': sim}) ?? 0;
  Future<Uint8List?> mmsPhoto(String id, int index) => NativeSms.channel
      .invokeMethod<Uint8List>('mmsPhoto', {'id': id, 'index': index});
  Future<void> mmsDelete(String id) =>
      NativeSms.channel.invokeMethod<void>('mmsDelete', {'id': id});
  Future<void> mmsDownload(MmsRow item) => NativeSms.channel.invokeMethod<void>(
    'mmsDownload',
    {'id': item.id, 'sim': item.sim},
  );
  Future<void> mmsSend(
    String number,
    int sim,
    String body,
    List<Uint8List> photos,
  ) => NativeSms.channel.invokeMethod<void>('mmsSend', {
    'address': number,
    'sim': sim,
    'body': body,
    'photos': photos,
  });
}

const maxMmsPhotos = 5;
const mmsReserve = 4096;

int albumBytes(List<Uint8List> photos) =>
    photos.fold(0, (total, photo) => total + photo.length);

/// Keep small photos untouched and divide the remaining space among the
/// larger ones. Always start from the original, metadata-free selections.
List<Uint8List> fitMmsPhotos(({List<Uint8List> photos, int limit}) input) {
  final photos = input.photos;
  var remaining = input.limit.clamp(0, 1024 * 1024) - mmsReserve;
  if (photos.length > maxMmsPhotos || remaining <= 0) {
    throw const FormatException();
  }
  final result = [...photos];
  final order = List.generate(photos.length, (i) => i)
    ..sort((i, j) => photos[i].length.compareTo(photos[j].length));
  for (var n = 0; n < order.length; n++) {
    final index = order[n];
    final budget = remaining ~/ (order.length - n);
    if (photos[index].length > budget) {
      result[index] = prepareMmsPhoto((
        bytes: photos[index],
        limit: budget + mmsReserve,
      ));
    }
    remaining -= result[index].length;
  }
  return result;
}

/// Leave room for the UTF-8 caption and PDU headers. Native code also checks
/// the exact encoded size against a fresh carrier configuration before sending.
Uint8List prepareMmsPhoto(({Uint8List bytes, int limit}) input) {
  final bytes = input.bytes;
  final budget = input.limit.clamp(0, 1024 * 1024) - mmsReserve;
  if (budget <= 0 || bytes.length > 12 * 1024 * 1024) {
    throw const FormatException();
  }
  final img.Decoder decoder = originalMime(bytes) == 'image/jpeg'
      ? img.JpegDecoder()
      : img.PngDecoder();
  final info = decoder.startDecode(bytes);
  if (info == null ||
      info.width * info.height > 8000000 ||
      info.width < 1 ||
      info.height < 1) {
    throw const FormatException();
  }
  final decoded = decoder.decodeFrame(0);
  if (decoded == null) throw const FormatException();
  var image = img.bakeOrientation(decoded)
    ..exif = img.ExifData()
    ..iccProfile = null;
  for (final edge in [1600, 1280, 960, 720, 480, 320, 160]) {
    final wide = image.width >= image.height;
    if ((wide ? image.width : image.height) > edge) {
      image = img.copyResize(
        image,
        width: wide ? edge : null,
        height: wide ? null : edge,
        interpolation: img.Interpolation.average,
      );
    }
    final encoded = img.encodeJpg(image, quality: edge >= 960 ? 86 : 76);
    if (encoded.length <= budget) return encoded;
  }
  throw const FormatException();
}
