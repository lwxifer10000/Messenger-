// Run with flutter test tool/verify_call_avc_test.dart on a machine with
// ffmpeg, libx264 and ffprobe. No fixture files or network required.
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter_test/flutter_test.dart';
import 'package:ripplo/core/call_avc.dart';
import 'package:ripplo/crypto/call_frame_encryption.dart';
import 'package:ripplo/util/byte_encoding.dart' show random;

void main() {
  for (final (tier, width, height, kbps) in [
    (4, 1920, 1080, 3000),
    (5, 2560, 1440, 5000),
    (6, 3840, 2160, 8500),
  ]) {
    test('H.264 round trip at ${width}x$height', () async {
      final dir = await Directory.systemTemp.createTemp('messenger-avc-');
      addTearDown(() => dir.delete(recursive: true));
      final encoded = await Process.run('ffmpeg', [
        '-loglevel',
        'error',
        '-f',
        'lavfi',
        '-i',
        'testsrc2=size=${width}x$height:rate=24',
        '-frames:v',
        '48',
        '-an',
        '-c:v',
        'libx264',
        '-threads',
        '3',
        '-pix_fmt',
        'yuv420p',
        '-preset',
        'veryfast',
        '-tune',
        'zerolatency',
        '-b:v',
        '${kbps}k',
        '-maxrate',
        '${kbps}k',
        '-bufsize',
        '${kbps}k',
        '-x264-params',
        'aud=1:keyint=24:scenecut=0',
        '-f',
        'h264',
        'pipe:1',
      ], stdoutEncoding: null);
      expect(encoded.exitCode, 0, reason: encoded.stderr.toString());
      final stream = encoded.stdout as Uint8List;
      final split = <int>[];
      // x264 places an access unit delimiter before each picture.
      for (int i = 0; i < stream.length - 5; i++) {
        if (stream[i] == 0 &&
            stream[i + 1] == 0 &&
            stream[i + 2] == 0 &&
            stream[i + 3] == 1 &&
            stream[i + 4] == 9) {
          split.add(i);
        }
      }
      expect(split.length, 48);
      split.add(stream.length);
      final key = importCallKey(random(32));
      final id = random(8);
      final out = BytesBuilder();
      final assembler = AvcAssembler();
      var seq = 0;
      for (var j = 0; j < 48; j++) {
        final source = Uint8List.fromList([
          1,
          j % 24 == 0 ? 1 : 0,
          ...stream.sublist(split[j], split[j + 1]),
        ]);
        final data = <Uint8List>[];
        for (final part in avcParts(source, tier, j)) {
          final encrypted = await sealFrame(key, id, 2, seq++, part);
          expect(encrypted.length + 1, lessThanOrEqualTo(60030));
          data.add(encrypted);
        }
        expect(data, isNotEmpty);
        for (final packet in data.reversed) {
          final plain = await openFrame(key, id, 2, packet);
          final unit = assembler.accept(plain.seq, plain.plain);
          if (unit != null) out.add(unit.bytes);
        }
      }
      final bytes = out.takeBytes();
      expect(listEquals(stream, bytes), isTrue);
      final file = await File('${dir.path}/received.h264').writeAsBytes(bytes);
      final check = await Process.run('ffprobe', [
        '-v',
        'error',
        '-count_frames',
        '-select_streams',
        'v:0',
        '-show_entries',
        'stream=codec_name,width,height,nb_read_frames',
        '-of',
        'csv=p=0',
        file.path,
      ]);
      expect(check.exitCode, 0);
      expect(check.stderr, isEmpty);
      expect(check.stdout.toString().trim(), 'h264,$width,$height,48');
    }, timeout: const Timeout(Duration(minutes: 2)));
  }
}
