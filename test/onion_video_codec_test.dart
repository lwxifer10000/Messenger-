import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:ripplo/core/onion_video_codec.dart';
import 'package:ripplo/core/call_video.dart';

Uint8List packet({int codec = 1, bool key = true, int index = 0, int stream = 1,
    int width = 320, int height = 240}) {
  final b = Uint8List(19)
    ..[0] = onionCodecTag..[1] = 1..[2] = codec..[3] = key ? 1 : 0
    ..[4] = 1..[18] = 42;
  ByteData.sublistView(b)..setUint16(5, width)..setUint16(7, height)
    ..setUint32(9, stream)..setUint32(13, index);
  return b;
}

void main() {
  test('239 codec negotiation is mutual and keeps JPEG as fallback', () {
    expect(onionCodecOrder(7, 7), [1, 2, 4]);
    expect(onionCodecOrder(7, 6), [2, 4]);
    expect(onionCodecOrder(1, 2), isEmpty);
    expect(onionCodecOrder(7, 0), isEmpty);
    expect(onionCodecOrder(255, 7), isEmpty);
    expect(validatedCodecMask('7'), 0);
  });
  test('239 packet validates bounded geometry, config, codec and size', () {
    final f = OnionCodecFrame.parse(packet())!;
    expect(f.codec, 1);
    expect(f.key, isTrue);
    expect(f.width, 320);
    expect(f.height, 240);
    expect(f.payload, [42]);
    for (final invalid in [
      packet(codec: 3), packet(width: 1282), packet(height: 721),
      packet(width: 319), packet(stream: 0), packet(stream: 0x80000000),
      packet()..[1] = 2, packet()..[3] = 2, packet()..[4] = 4,
      packet()..[17] = 4, packet()..[17] = 1,
      Uint8List(60001), Uint8List(18),
    ]) {
      expect(OnionCodecFrame.parse(invalid), isNull);
    }
    final config = Uint8List(23)..setRange(0, 18, packet())
      ..[17] = 1..[18] = 0..[19] = 2..[20] = 7..[21] = 8..[22] = 9;
    expect(OnionCodecFrame.parse(config)!.config.single, [7, 8]);
    expect(OnionCodecFrame.parse(config..[3] = 0), isNull);
  });
  test('239 gaps, duplicate units and stream changes require a key', () {
    final sequence = OnionDecodeSequence();
    bool accept(int i, bool key, {int stream = 1}) =>
      sequence.accept(OnionCodecFrame.parse(packet(index: i, key: key, stream: stream))!);
    expect(accept(0, false), isFalse);
    expect(accept(0, true), isTrue);
    expect(accept(1, false), isTrue);
    expect(accept(1, true), isFalse);
    expect(accept(3, false), isFalse);
    expect(accept(4, false), isFalse);
    expect(accept(5, true), isTrue);
    sequence.dropped();
    expect(accept(6, false), isFalse);
    expect(accept(7, true), isTrue);
    expect(accept(0, false, stream: 2), isFalse);
    expect(accept(1, true, stream: 2), isTrue);
    sequence.reset();
    expect(accept(2, false, stream: 2), isFalse);
  });
  test('239 adaptive codec bitrate and FPS remain bounded', () {
    expect(onionCodecTarget(240, 0, 412), (kbps: 55, fps: 12));
    expect(onionCodecTarget(360, 140, 412), (kbps: 161, fps: 16));
    expect(onionCodecTarget(720, 100000, 900), (kbps: 800, fps: 6));
    expect(onionCodecTarget(144, 1, 700), (kbps: 32, fps: 6));
    expect(textureAspect(textureFrame(1, 2, 0, width: 320, height: 240)), 4 / 3);
    expect(textureAspect(textureFrame(1, 2, 0)), 16 / 9);
  });
}
