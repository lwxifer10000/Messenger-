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
      photo = row['photo'] == true,
      partial = row['partial'] == true;
  final String id, address, state, body, host;
  final int date, expires, sim, size;
  final bool photo, partial;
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
  Future<Uint8List?> mmsPhoto(String id) =>
      NativeSms.channel.invokeMethod<Uint8List>('mmsPhoto', {'id': id});
  Future<void> mmsDelete(String id) =>
      NativeSms.channel.invokeMethod<void>('mmsDelete', {'id': id});
  Future<void> mmsDownload(MmsRow item) => NativeSms.channel.invokeMethod<void>(
    'mmsDownload',
    {'id': item.id, 'sim': item.sim},
  );
  Future<void> mmsSend(String number, int sim, String body, Uint8List photo) =>
      NativeSms.channel.invokeMethod<void>('mmsSend', {
        'address': number,
        'sim': sim,
        'body': body,
        'photo': photo,
      });
}

/// Leave room for the UTF-8 caption and PDU headers. Native code also checks
/// the exact encoded size against a fresh carrier configuration before sending.
Uint8List prepareMmsPhoto(({Uint8List bytes, int limit}) input) {
  final bytes = input.bytes;
  final budget = input.limit.clamp(0, 1024 * 1024) - 4096;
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
