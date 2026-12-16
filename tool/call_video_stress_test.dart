import 'dart:typed_data';

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter_test/flutter_test.dart';
import 'package:ripplo/core/call_video.dart';
import 'package:ripplo/crypto/call_frame_encryption.dart';

void main() {
  test(
    'simultaneous voice and maximum-size video packets in both directions',
    () async {
      // Synthetic payloads exercise the authenticated packet boundary, not the
      // JPEG decoder. Test keys never leave this process.
      final id = Uint8List.fromList(List.generate(8, (i) => i));
      final key = importCallKey(
        Uint8List.fromList(List.generate(32, (i) => i)),
      );
      final voice = packFrames([Uint8List(48), Uint8List(64), Uint8List(62)]);
      final video = Uint8List(60000)
        ..[1] = 255
        ..[2] = 216
        ..[59998] = 255
        ..[59999] = 217;
      for (var seq = 0; seq < 150; seq++) {
        video[0] = seq % 4;
        video[3] = seq;
        expect(isVideoImage(video), isTrue);
        final packets = await Future.wait([
          for (var role = 0; role < 4; role++)
            sealFrame(key, id, role, seq, role < 2 ? voice : video),
        ]);
        for (var role = 0; role < 4; role++) {
          final packet = packets[role];
          if (role >= 2) {
            expect(packet.length + 1, 60030);
            expect(packet.length + 1 + 36, lessThanOrEqualTo(65536));
          }
          final opened = await openFrame(key, id, role, packet);
          expect(opened.seq, seq);
          expect(listEquals(opened.plain, role < 2 ? voice : video), isTrue);
        }
        if (seq % 30 == 0) {
          await expectLater(
            openFrame(key, id, 1, packets[3]),
            throwsA(anything),
          );
          await expectLater(
            openFrame(key, id, 2, packets[3]),
            throwsA(anything),
          );
          packets[2][4096] ^= 1;
          await expectLater(
            openFrame(key, id, 2, packets[2]),
            throwsA(anything),
          );
        }
      }
      expect(isVideoImage(Uint8List.fromList([...video, 217])), isFalse);
    },
  );
}
