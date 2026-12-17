// Run with flutter test tool/verify_call_pressure_test.dart.
// Exercise transitions when a second encoder is unavailable or slow.
import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:ripplo/core/call_avc.dart';
import 'package:ripplo/core/call_video.dart';

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();

  test('oscillating bandwidth around the QHD threshold', () {
    final auto = AvcAdaptation()..available = 0x7c70;
    var seq = 0;
    void sample(int kbps) {
      final now = ++seq * 1000;
      auto.report(seq, 0x7c70, 29, now);
      auto.sample(
        now: now,
        sent: 29,
        kbps: kbps,
        rtt: 45,
        hd: true,
        route: 'lan',
        limit: 30,
      );
    }

    for (var i = 0; i < 4; i++) {
      sample(9000);
    }
    final levels = [auto.level];
    for (var i = 1; i <= 61; i++) {
      sample(i % 6 == 0 ? 11010 : 10990);
      if (levels.last != auto.level) levels.add(auto.level);
    }
    // ignore: avoid_print
    print('QHD boundary, 61 samples, profile sequence $levels');
    expect(levels, [4]);
  });

  for (final scenario in ['stop', 'timeout', 'single encoder']) {
    test('configuration and live downgrade during $scenario', () async {
      final bridge = binding.defaultBinaryMessenger;
      final profiles = <int>[];
      final preparation = Completer<bool>();
      var cameraStarts = 0, cameraStops = 0, encoderStops = 0, attempts = 0;
      var budget = 9100, seq = 0, images = 0;
      int quality() => budget >= 8000 ? 3 : 2;
      bridge.setMockMethodCallHandler(avcChannel, (call) async {
        switch (call.method) {
          case 'permission':
            return true;
          case 'avcProfiles':
          case 'avcReceivers':
            return 0x7c70;
          case 'avcLimit':
            return 30;
          case 'start':
            cameraStarts++;
          case 'stop':
            cameraStops++;
          case 'frame':
            return Uint8List.fromList([0, 255, 216, 1, 255, 217]);
          case 'avcPrepare':
            attempts++;
            if (scenario == 'single encoder') return false;
            return preparation.future;
          case 'avcStart':
            profiles.add(call.arguments['level'] as int);
            return 65;
          case 'avcFrame':
            await Future<void>.delayed(const Duration(milliseconds: 32));
            return Uint8List.fromList([0, 1, 8]);
          case 'avcStop':
            encoderStops++;
        }
        return null;
      });
      addTearDown(() => bridge.setMockMethodCallHandler(avcChannel, null));
      final sender = CallVideo(
        AndroidCallCamera(),
        (_) {},
        (part, token) async {
          if (part.first == avcPart) images++;
          return true;
        },
        quality,
        hd: true,
        avc: true,
        adaptiveFps: true,
        speed: () => budget,
        rttMs: () => 40,
        medium: () => 'lan',
      )..tick(3);
      addTearDown(sender.close);
      Future<void> tick() async {
        await Future<void>.delayed(const Duration(seconds: 1));
        sender.receive(++seq, Uint8List.fromList([avcReport, 112, 29, 124, 0]));
        sender.tick(quality());
        await Future<void>.delayed(Duration.zero);
      }

      sender.toggle();
      for (var i = 0; i < 9 && attempts == 0; i++) {
        await tick();
      }
      expect(attempts, 1);
      if (scenario == 'stop') {
        sender.toggle();
        preparation.complete(true);
        await Future<void>.delayed(const Duration(milliseconds: 350));
        expect(profiles, isEmpty);
        expect((cameraStops, images), (1, 0));
        return;
      }
      await Future<void>.delayed(const Duration(milliseconds: 450));
      expect(profiles, [4]);
      expect(images, greaterThan(0));
      if (!preparation.isCompleted) preparation.complete(true);
      // A sub-second dip between samples must not reopen the camera.
      budget = 7890;
      await Future<void>.delayed(const Duration(milliseconds: 120));
      budget = 9010;
      await tick();
      expect(profiles, [4]);
      budget = 3200;
      await tick();
      await Future<void>.delayed(const Duration(milliseconds: 140));
      expect(profiles, [4, 2]);
      expect((cameraStarts, cameraStops, encoderStops), (1, 0, 0));
      sender.close();
      await Future<void>.delayed(const Duration(milliseconds: 70));
    });
  }
}
