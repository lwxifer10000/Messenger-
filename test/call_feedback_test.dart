import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:ripplo/core/call_feedback.dart';
import 'package:ripplo/core/video_stability.dart';
import 'package:ripplo/core/call_video.dart';

void main() {
  var time = 0, index = 0;
  late CallFeedback a, b;
  setUp(() {
    time = index = 0;
    a = CallFeedback(clock: () => time);
    b = CallFeedback(clock: () => time);
  });

  Uint8List frame([int tag = videoTag]) => Uint8List(48)
    ..[0] = tag
    ..[47] = ++index;

  void sample(int ms) {
    final packet = frame();
    a.sent(packet);
    final receipt = b.reply(packet)!;
    time += ms;
    a.receive(receipt);
    time += 1000 - ms;
  }

  test('213 round trip variation expires and recovers after a delay spike', () {
    sample(60);
    expect(a.variationMs, isNull);
    sample(200);
    expect(a.variationMs, 140);
    expect(a.hdReady, isFalse);
    for (var i = 0; i < 12; i++) {
      sample(65);
    }
    expect(a.variationMs, lessThan(10));
    expect(a.fast, isTrue);
    time += 3500;
    expect(a.variationMs, isNull);
    sample(80);
    expect(a.variationMs, isNull);
  });

  test('213 twenty four simulated hours of media feedback stay bounded', () {
    for (var i = 0; i < 86400; i++) {
      sample(i % 3600 == 0 ? 300 : 70);
      if (i % 3600 == 3599) {
        expect(a.fast, isTrue);
        expect(a.variationMs, lessThan(10));
      }
    }
  });

  test('210 gradual delay reduces frame rate before resolution and recovers', () {
    final link = VideoStability();
    for (var i = 0; i < 5; i++) {
      link.sample(140);
    }
    expect(link.fast, isTrue);
    for (final ms in [157, 174, 191, 208]) {
      link.sample(ms);
    }
    expect(link.fast, isFalse);
    expect(link.hd, isTrue);
    link.sample(225);
    expect(link.hd, isFalse);
    for (var i = 0; i < 5; i++) {
      link.sample(180);
    }
    expect(link.fast, isTrue);
  });

  test('only fresh media receipts promote a video link', () {
    sample(15);
    sample(24);
    expect(a.hdReady, false);
    sample(50);
    expect(a.hdReady, true);
    expect(a.fast, false);
    sample(20);
    sample(10);
    expect(a.fast, true);
    expect(a.rttMs, 10);
    sample(91);
    expect(a.fast, false);
    expect(a.hdReady, true);
    sample(145);
    expect(a.hdReady, false);
    expect(a.rttMs, 145);
    time += 3600;
    expect(a.rttMs, 0);
  });

  test('unknown, repeated and expired feedback cannot promote a call', () {
    final packet = frame();
    a.sent(packet);
    final answer = b.reply(packet)!;
    expect(answer.length, 17);
    expect(b.reply(frame()), isNull);
    final forged = Uint8List.fromList(answer)..[1] = 17;
    a.receive(forged);
    expect(a.rttMs, 0);
    time += 15;
    a.receive(answer);
    time += 1000;
    a.receive(answer);
    expect(a.rttMs, 15);
    sample(10);
    expect(a.hdReady, false);
    sample(10);
    expect(a.hdReady, true);
    time += 2800;
    expect(a.hdReady, false);
    sample(10);
    expect(a.hdReady, false);
  });

  test('voice receipts cannot promote video and stop clears video samples', () {
    for (var i = 0; i < 6; i++) {
      final audio = frame(1);
      a.sent(audio);
      final reply = b.reply(audio)!;
      time += 25;
      a.receive(reply);
      time += 1500;
    }
    expect(a.rttMs, 25);
    expect(a.hdReady, false);
    for (var i = 0; i < 5; i++) {
      sample(20);
    }
    expect(a.fast, true);
    a.sent(Uint8List(31)..[0] = videoTag);
    expect(a.hdReady, false);
  });

  test('steady mobile propagation delay permits HD on both call paths', () {
    for (final rtt in [207, 230, 200, 244, 221]) {
      sample(rtt);
    }
    expect(a.hdReady, true);
    expect(a.fast, true);
    for (final speed in [mediumFrameBudget, relayFastBudget]) {
      expect(callQuality((medium: 'mobile', kbps: speed, rttMs: 221), false), (
        bitrate: 48000,
        level: 3,
      ));
      final interval = frameIntervalMs(3, 40660, speed);
      expect(
        relayIntervalMs(interval, 221, kbps: speed),
        speed == mediumFrameBudget ? 50 : 42,
      );
      expect(relayJpegTarget(3, speed, 221), inInclusiveRange(40500, 42000));
    }
    expect(relayIntervalMs(42, 221), 100);
    expect(relayIntervalMs(42, 340, kbps: relayFastBudget), 100);
  });

  test('queue growth cuts HD and a clean new baseline restores it', () {
    final state = VideoStability();
    for (final rtt in [160, 169, 167, 174, 167]) {
      state.sample(rtt);
    }
    expect(state.fast, true);
    state.sample(212);
    state.sample(268);
    expect(state.hd, false);
    for (final rtt in [235, 247, 233, 260, 261]) {
      state.sample(rtt);
    }
    expect(state.fast, true);
    state.sample(321);
    expect(state.hd, false);
  });

  test('one jitter spike slows HD, sustained pressure drops resolution', () {
    final state = VideoStability();
    for (final rtt in [146, 150, 149, 151, 154]) {
      state.sample(rtt);
    }
    state.sample(249);
    expect(state.fast, false);
    expect(state.hd, true);
    state.sample(250);
    expect(state.hd, false);
  });

  test(
    'a single busy video write skips one frame, repeated pressure drops HD',
    () {
      for (var i = 0; i < 5; i++) {
        sample(210);
      }
      final packet = frame();
      a.sent(packet);
      a.refused(packet);
      expect(a.fast, true);
      final receipt = b.reply(packet)!;
      time += 100;
      a.receive(receipt);
      expect(a.rttMs, 210);
      a.refused(frame());
      expect(a.hdReady, false);
      time += 900; // Respect the receiver’s feedback interval.
      for (var i = 0; i < 5; i++) {
        sample(210);
      }
      expect(a.fast, true);
      a.refused(frame(1));
      expect(a.hdReady, false);
    },
  );

  test('fast path allows 24 fps only within the byte budget', () {
    expect(frameIntervalMs(3, 30000, relayFastBudget), 42);
    expect(frameIntervalMs(3, 30000, mediumFrameBudget), 50);
    expect(frameIntervalMs(3, 60000, relayFastBudget), greaterThan(60));
    expect(frameIntervalMs(3, 30000, relayHdBudget), 67);
    expect(relayIntervalMs(42, 100), 67);
    expect(callQuality((medium: 'mobile', kbps: 3200, rttMs: 60), false), (
      bitrate: 48000,
      level: 2,
    ));
  });
}
