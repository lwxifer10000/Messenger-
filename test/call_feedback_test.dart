import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:ripplo/core/call_feedback.dart';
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
    sample(121);
    expect(a.hdReady, false);
    expect(a.rttMs, 121);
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

  test('fast path allows 24 fps only within the byte budget', () {
    expect(frameIntervalMs(3, 30000, relayFastBudget), 42);
    expect(frameIntervalMs(3, 30000, mqttFastBudget), 50);
    expect(frameIntervalMs(3, 60000, relayFastBudget), greaterThan(60));
    expect(frameIntervalMs(3, 30000, relayHdBudget), 67);
    expect(relayIntervalMs(42, 100), 67);
    expect(callQuality((medium: 'mobile', kbps: 3200, rttMs: 60), false), (
      bitrate: 48000,
      level: 2,
    ));
  });
}
