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
  for (final (tier, width, height, base) in [
    (2, 640, 360, 600),
    (3, 1280, 720, 1600),
    (4, 1920, 1080, 3000),
    (5, 2560, 1440, 5000),
    (6, 3840, 2160, 8500),
  ]) {
    for (final fps in [if (tier >= 4) 24, 30, 60]) {
      final kbps = fps == 60 ? base + (base ~/ 2).clamp(0, 1500) : base;
      final frames = fps * 2;
      test('H.264 round trip at ${width}x$height, $fps fps', () async {
        final dir = await Directory.systemTemp.createTemp('messenger-avc-');
        addTearDown(() => dir.delete(recursive: true));
        final encoded = await Process.run('ffmpeg', [
          '-loglevel',
          'error',
          '-f',
          'lavfi',
          '-i',
          'testsrc2=size=${width}x$height:rate=$fps',
          '-frames:v',
          '$frames',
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
          'aud=1:keyint=$fps:scenecut=0',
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
        expect(split.length, frames);
        split.add(stream.length);
        final key = importCallKey(random(32));
        final id = random(8);
        final out = BytesBuilder();
        final assembler = AvcAssembler();
        var seq = 0;
        for (var j = 0; j < frames; j++) {
          final turns = (j * 4 ~/ frames) % 4;
          final source = Uint8List.fromList([
            turns,
            j % fps == 0 ? 1 : 0,
            ...stream.sublist(split[j], split[j + 1]),
          ]);
          final data = <Uint8List>[];
          for (final part in avcParts(source, tier, j, fps: fps)) {
            final encrypted = await sealFrame(key, id, 2, seq++, part);
            expect(encrypted.length + 1, lessThanOrEqualTo(60030));
            data.add(encrypted);
          }
          expect(data, isNotEmpty);
          for (final packet in data.reversed) {
            final plain = await openFrame(key, id, 2, packet);
            final unit = assembler.accept(plain.seq, plain.plain);
            if (unit != null) {
              expect(unit.fps, fps);
              expect(unit.turns, turns);
              expect(unit.level, tier);
              out.add(unit.bytes);
            }
          }
        }
        final bytes = out.takeBytes();
        expect(listEquals(stream, bytes), isTrue);
        final file = await File(
          '${dir.path}/received.h264',
        ).writeAsBytes(bytes);
        // A raw Annex B stream has no container timestamps. Read the
        // progressive VUI timing directly (two clock ticks per frame).
        final trace = await Process.run('ffmpeg', [
          '-v',
          'info',
          '-i',
          file.path,
          '-c:v',
          'copy',
          '-bsf:v',
          'trace_headers',
          '-frames:v',
          '1',
          '-f',
          'null',
          '-',
        ]);
        expect(trace.exitCode, 0);
        int field(String name) => int.parse(
          RegExp(
            name + r'\s+[01]+ = (\d+)',
          ).firstMatch(trace.stderr.toString())!.group(1)!,
        );
        expect(field('frame_mbs_only_flag'), 1);
        expect(field('fixed_frame_rate_flag'), 1);
        expect(field('time_scale'), fps * 2 * field('num_units_in_tick'));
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
        expect(check.stdout.toString().trim(), 'h264,$width,$height,$frames');
      }, timeout: const Timeout(Duration(minutes: 2)));
    }
  }
}
