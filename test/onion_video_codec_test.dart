import 'dart:async';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter/services.dart' show MethodChannel, PlatformException;

import 'package:flutter_test/flutter_test.dart';
import 'package:ripplo/core/onion_video_codec.dart';
import 'package:ripplo/core/call_video.dart';

Uint8List packet({int codec = 1, bool key = true, int index = 0, int stream = 1,
    int width = 320, int height = 240, int turns = 1}) {
  final b = Uint8List(19)
    ..[0] = onionCodecTag..[1] = 1..[2] = codec..[3] = key ? 1 : 0
    ..[4] = turns..[18] = 42;
  ByteData.sublistView(b)..setUint16(5, width)..setUint16(7, height)
    ..setUint32(9, stream)..setUint32(13, index);
  return b;
}

class _Granted implements CallCamera {
  @override
  Future<bool> permission() async => true;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('messenger/callVideo');
  final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  test('239 hardware start failure tries mutual codecs then intact JPEG', () async {
    final starts = <int>[];
    final jpeg = Uint8List.fromList([0, 255, 216, 255, 217]);
    final sent = Completer<Uint8List>();
    messenger.setMockMethodCallHandler(channel, (call) async {
      switch (call.method) {
        case 'codecStart':
          starts.add((call.arguments as Map)['codec'] as int);
          return null;
        case 'codecStop':
        case 'reserveStop':
          return null;
        case 'reserveStart':
          return true;
        case 'reserveNext':
          return {'bytes': jpeg, 'width': 320, 'height': 240, 'jpegQuality': 64};
      }
      throw PlatformException(code: 'unexpected');
    });
    final video = CallVideo(ReserveCamera(_Granted(), () => 240, constrained: true),
      (_) {}, (bytes, _) async {
        if (isVideoImage(bytes) && !sent.isCompleted) sent.complete(bytes);
        return true;
      }, () => 2, hd: true, speed: () => 360, reserveHeight: () => 240,
      reserveCodecMask: () => 7);
    try {
      video.tick(2);
      video.toggle();
      expect(await sent.future.timeout(const Duration(seconds: 3)), jpeg);
      expect(starts, [1, 1, 2, 2, 4, 4]);
      expect(video.sendingCodec, 0);
    } finally {
      video.close();
    }
  });

  test('240 probe retries temporary errors and caches legitimate zero', () async {
    var calls = 0;
    final probe = OnionCodecProbe(() async {
      calls++;
      if (calls == 1) throw StateError('temporary');
      return 0;
    });
    expect(await Future.wait([probe.get(), probe.get()]), [0, 0]);
    expect(await probe.get(), 0);
    expect(calls, 2);
    var failures = 0;
    final retry = OnionCodecProbe(() async {
      if (++failures <= 2) throw StateError('temporary');
      return 1;
    });
    expect(await retry.get(), 0);
    expect(await retry.get(), 1);
    expect(failures, 3);
  });

  test('240 bounded recovery and peer pressure never raise the network rate', () {
    final recovery = OnionEncoderRecovery();
    expect(recovery.recover(720, thermalCap: 240), isTrue);
    expect(recovery.height(720), 240);
    expect(recovery.recover(240, smaller: true), isTrue);
    expect(recovery.height(720), 144);
    expect(recovery.recover(144), isFalse);
    var time = 0;
    final rate = OnionCodecRate(clock: () => time);
    final baseline = rate.target(480, 300, 412);
    rate.pressure();
    final limited = rate.target(480, 300, 412);
    expect(limited.kbps, lessThan(baseline.kbps));
    expect(limited.fps, lessThan(baseline.fps));
    expect(rate.target(144, 0, 800), (kbps: 32, fps: 6));
    time = 4000;
    expect(rate.target(480, 300, 412), baseline);
  });

  test('240 proven 680ms path gets a bounded video probe and higher FPS', () {
    expect(onionCodecTarget(144, 29, 680), (kbps: 33, fps: 6));
    expect(onionCodecTarget(144, 29, 680, stable: true), (kbps: 39, fps: 8));
    expect(onionCodecTarget(240, 60, 680, stable: true), (kbps: 75, fps: 12));
    expect(onionCodecTarget(144, 29, 680, stable: true, congested: true),
        (kbps: 32, fps: 6));
    expect(onionCodecTarget(240, 120, 1100, stable: true).fps, 6);
    final rate = OnionCodecRate();
    rate.pressure();
    expect(rate.target(240, 60, 680, stable: true).kbps, lessThan(75));
  });

  test('240 texture orientation separates desired, applied and reflected axes', () {
    for (var turns = 0; turns < 4; turns++) {
      for (var applied = 0; applied < 4; applied++) {
        final frame = codecTextureFrame(7, 2, turns, 320, 240,
            {'turns': turns, 'applied': applied, 'mirrored': true});
        expect(isTexture(frame), isTrue);
        expect(surfaceTurns(frame), applied);
        expect(surfaceMirrored(frame), isTrue);
        expect(textureQuarterTurns(frame), (turns - applied) % 4);
        expect(textureUprightAspect(frame), turns.isOdd ? 3 / 4 : 4 / 3);
      }
    }
    final fallback = codecTextureFrame(7, 2, 1, 320, 240,
        {'turns': 99, 'applied': -1});
    expect(textureQuarterTurns(fallback), 1);
    expect(surfaceMirrored(fallback), isFalse);
    final direct = textureFrame(7, 3, 1, applied: 1);
    expect(textureQuarterTurns(direct), 0);
    expect(surfaceMirrored(direct), isFalse);
  });

  test('240 local pose changes while frame admission is blocked', () async {
    final sent = Completer<void>(), poseRead = Completer<void>();
    var capture = 0, blocked = false;
    messenger.setMockMethodCallHandler(channel, (call) async {
      switch (call.method) {
        case 'codecStart':
          return {'texture': 1, 'width': 320, 'height': 240, 'turns': 1,
            'applied': 1, 'mirrored': true};
        case 'codecNext':
          capture++;
          return {'bytes': packet(), 'turns': 1, 'applied': 1, 'mirrored': true};
        case 'codecPose':
          if (!poseRead.isCompleted) poseRead.complete();
          return {'turns': 3, 'applied': 3, 'mirrored': false};
        case 'codecStop':
        case 'reserveStop':
          return null;
      }
      throw PlatformException(code: 'unexpected');
    });
    final video = CallVideo(ReserveCamera(_Granted(), () => 240, constrained: true),
      (_) {}, (bytes, _) async {
        if (OnionCodecFrame.parse(bytes) != null && !sent.isCompleted) {
          sent.complete();
          blocked = true;
        }
        return true;
      }, () => 2, hd: true, speed: () => 360, reserveHeight: () => 240,
      reserveCodecMask: () => 1, previewOnly: () => blocked);
    try {
      video.tick(2);
      video.toggle();
      await sent.future.timeout(const Duration(seconds: 3));
      expect(textureQuarterTurns(video.local.value!), 0);
      expect(surfaceMirrored(video.local.value!), isTrue);
      await poseRead.future.timeout(const Duration(seconds: 2));
      // Allow the platform result to complete after the mock callback.
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(video.local.value![2], 3);
      expect(textureQuarterTurns(video.local.value!), 0);
      expect(surfaceMirrored(video.local.value!), isFalse);
      expect(capture, 1);
    } finally { video.close(); }
  });

  test('240 decoder presents the actual output pose, not the next input', () async {
    final rendered = Completer<void>();
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'codecDecode') {
        expect((call.arguments as Map)['turns'], 3);
        return {'texture': 4, 'rendered': true, 'turns': 2,
          'applied': 1, 'mirrored': true};
      }
      if (call.method == 'codecDecodeStop') return null;
      throw PlatformException(code: 'unexpected');
    });
    final video = CallVideo(ReserveCamera(_Granted(), () => 240), (_) {},
      (_, _) async => true, () => 2, hd: true, speed: () => 360,
      reserveHeight: () => 240, reserveCodecMask: () => 1);
    try {
      video.remote.addListener(() {
        if (video.remote.value != null && !rendered.isCompleted) rendered.complete();
      });
      video.tick(2);
      expect(video.receive(0, packet(turns: 3)), isTrue);
      await rendered.future.timeout(const Duration(seconds: 2));
      expect(video.remote.value![2], 2);
      expect(textureQuarterTurns(video.remote.value!), 1);
      expect(surfaceMirrored(video.remote.value!), isTrue);
      expect(textureUprightAspect(video.remote.value!), 4 / 3);
    } finally { video.close(); }
  });

  test('240 thermal downsizing keeps the negotiated encoder, not JPEG', () async {
    final heights = <int>[];
    final sent = Completer<Uint8List>();
    messenger.setMockMethodCallHandler(channel, (call) async {
      switch (call.method) {
        case 'codecStart':
          expect((call.arguments as Map)['codec'], 1);
          final height = (call.arguments as Map)['height'] as int;
          heights.add(height);
          return {'texture': heights.length, 'width': height == 144 ? 256 : 320,
            'height': height, 'turns': 1};
        case 'codecNext':
          if (heights.length == 1) return {'limitedHeight': 144};
          return {'bytes': packet(width: 256, height: 144)};
        case 'codecStop':
        case 'reserveStop':
          return null;
      }
      throw PlatformException(code: 'unexpected');
    });
    final video = CallVideo(ReserveCamera(_Granted(), () => 240, constrained: true),
      (_) {}, (bytes, _) async {
        if (OnionCodecFrame.parse(bytes) != null && !sent.isCompleted) sent.complete(bytes);
        return true;
      }, () => 2, hd: true, speed: () => 360, reserveHeight: () => 240,
      reserveCodecMask: () => 1);
    try {
      video.tick(2);
      video.toggle();
      expect(OnionCodecFrame.parse(await sent.future.timeout(const Duration(seconds: 3)))!.height, 144);
      expect(heights, [240, 144]);
      expect(video.sendingCodec, 1);
    } finally { video.close(); }
  });

  test('240 fallback is not suppressed by a recent sync request', () async {
    final controls = <int>[];
    final sync = Completer<void>(), fallback = Completer<void>();
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'codecDecode') throw PlatformException(code: 'codec');
      if (call.method == 'codecDecodeStop') return null;
      throw PlatformException(code: 'unexpected');
    });
    final video = CallVideo(ReserveCamera(_Granted(), () => 240), (_) {}, (bytes, _) async {
      if (bytes.length == 1) {
        controls.add(bytes.first);
        if (bytes.first == onionCodecSync && !sync.isCompleted) sync.complete();
        if (bytes.first == onionCodecFallback && !fallback.isCompleted) fallback.complete();
      }
      return true;
    }, () => 2, hd: true, speed: () => 360, reserveHeight: () => 240,
      reserveCodecMask: () => 1, reserveCodecFeedback: () => true);
    try {
      video.tick(2);
      expect(video.receive(0, packet()), isTrue);
      await sync.future.timeout(const Duration(seconds: 2));
      expect(video.receive(1, packet(index: 1)), isTrue);
      await fallback.future.timeout(const Duration(seconds: 2));
      expect(controls, containsAllInOrder([onionCodecPressure, onionCodecSync, onionCodecFallback]));
    } finally { video.close(); }
  });

  test('240 invalid codec data is bounded under deterministic mutations', () {
    final random = Random(240);
    for (var i = 0; i < 1000; i++) {
      final wire = packet();
      wire[random.nextInt(wire.length)] = random.nextInt(256);
      final frame = OnionCodecFrame.parse(wire);
      if (frame != null) {
        expect(frame.payload, isNotEmpty);
        expect(frame.index, lessThanOrEqualTo(0x7fffffff));
        expect(frame.config.fold<int>(0, (n, b) => n + b.length), lessThanOrEqualTo(8192));
      }
    }
  });

  test('239 negotiated hardware sends an encoded frame and cancels capture on stop', () async {
    final bytes = packet();
    final sent = Completer<Uint8List>();
    var stopped = 0, captures = 0;
    messenger.setMockMethodCallHandler(channel, (call) async {
      switch (call.method) {
        case 'codecStart':
          expect((call.arguments as Map)['codec'], 1);
          return {'texture': 1, 'width': 320, 'height': 240, 'turns': 1};
        case 'codecNext':
          captures++;
          return {'bytes': bytes};
        case 'codecStop':
          stopped++;
          return null;
        case 'reserveStop':
          return null;
      }
      throw PlatformException(code: 'unexpected');
    });
    final video = CallVideo(ReserveCamera(_Granted(), () => 240, constrained: true),
      (_) {}, (data, _) async {
        if (OnionCodecFrame.parse(data) != null && !sent.isCompleted) sent.complete(data);
        return true;
      }, () => 2, hd: true, speed: () => 360, reserveHeight: () => 240,
      reserveCodecMask: () => 1);
    try {
      video.tick(2);
      video.toggle();
      expect(await sent.future.timeout(const Duration(seconds: 3)), bytes);
      expect(video.sendingCodec, 1);
      expect(isTexture(video.local.value), isTrue);
    } finally {
      video.close();
    }
    await Future<void>.delayed(const Duration(milliseconds: 150));
    expect(stopped, 1);
    expect(captures, 1);
  });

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
      packet(width: 319), packet(stream: 0), packet(stream: 0x80000000), packet(index: 0x80000000),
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
