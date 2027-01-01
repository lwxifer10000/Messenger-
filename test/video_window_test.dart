import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:ripplo/simplex/video_window.dart';

void main() {
  test('242 path switch drops old video receipts and preserves audio pause', () {
    var now = 0;
    final w = VideoWindow(clock: () => now)..codecMode = true;
    final frame = Uint8List(500)..last = 11;
    expect(w.admit(frame), isTrue);
    w.congested(audio: true);
    w.routeChanged();
    now = 300;
    w.receipt(Uint8List(17)..first = 5..last = 11);
    expect(w.codecMode, isTrue);
    expect(w.diagnostics['torVideoPending'], 0);
    expect(w.rtt, 0);
    expect(w.height, 144);
    expect(w.admit(frame), isFalse);
    now = 1900;
    expect(w.admit(frame), isTrue);
  });

  test('240 stable 680ms hardware route recovers from 144p with measured ACK', () {
    var now = 0, tag = 0;
    final w = VideoWindow(clock: () => now)..codecMode = true;
    void deliver(int bytes, int latency) {
      final id = ++tag;
      expect(w.admit(Uint8List(bytes)..last = id), isTrue);
      now += latency;
      w.receipt(Uint8List(17)..first = 5..last = id);
    }
    w.congested(audio: true);
    expect(w.height, 144);
    now = 1801;
    for (var i = 0; i < 13; i++) {
      deliver(2700, 680 + i % 3 * 8);
    }
    expect(w.height, 240);
    expect(w.ackKbps, inInclusiveRange(28, 35));
    expect(w.diagnostics['torVideoAckKnown'], 1);
    expect(w.diagnostics['torVideoStable'], 1);
    expect(w.diagnostics['torVideoWindowLimit'], 3);
    for (var i = 0; i < 18; i++) {
      deliver(5500, 680);
    }
    expect(w.height, 360);
    expect(w.ackKbps, inInclusiveRange(58, 68));
    for (var i = 0; i < 24; i++) {
      deliver(5500, 680);
    }
    expect(w.height, 360, reason: 'insufficient verified throughput for HD');
    expect(w.diagnostics['torVideoDemotions'], 1);
    expect(w.admit(Uint8List(30000)..last = ++tag), isTrue);
    expect(w.admit(Uint8List(30000)..last = ++tag), isTrue);
    expect(w.admit(Uint8List(1000)..last = ++tag), isFalse);
    expect(w.previewOnly, isTrue);
    w.audioSample(900);
    w.audioSample(950);
    expect(w.height, 144);
    expect(w.ackKbps, 0);
    expect(w.admit(Uint8List(500)..last = ++tag), isFalse);
    expect(w.admit(Uint8List(31)), isTrue);
  });

  test('240 relative delay growth penalizes hardware video, not ACK history', () {
    var now = 0, tag = 0;
    final w = VideoWindow(clock: () => now)..codecMode = true;
    void deliver(int latency) {
      final id = ++tag;
      expect(w.admit(Uint8List(7000)..last = id), isTrue);
      now += latency;
      final receipt = Uint8List(17)..first = 5..last = id;
      w.receipt(receipt);
      w.receipt(receipt);
    }
    for (var i = 0; i < 20; i++) {
      deliver(680);
    }
    expect(w.height, 360);
    expect(w.ackKbps, greaterThan(0));
    deliver(850);
    deliver(870);
    expect(w.height, 240);
    expect(w.diagnostics['torVideoStable'], 0);
    expect(w.diagnostics['torVideoRateLimited'], 1);
    expect(w.diagnostics['torVideoAckKnown'], 1);
    expect(w.ackKbps, greaterThan(0));
    deliver(1100);
    expect(w.height, 144);
    expect(w.diagnostics['torVideoWindowLimit'], 1);
    now += 4001;
    expect(w.ackKbps, 0);
    expect(w.diagnostics['torVideoAckKnown'], 0);
    w.reset();
    expect(w.diagnostics['torVideoRateLimited'], 0);
    expect(w.diagnostics['torVideoAckKnown'], 0);
  });

  test('240 byte accounting stays exact across receipt, duplicate, discard and reset', () {
    var time = 0;
    final w = VideoWindow(clock: () => time)..codecMode = true;
    final a = Uint8List(500)..last = 1, b = Uint8List(800)..last = 2;
    expect(w.admit(a), isTrue);
    expect(w.admit(b), isTrue);
    expect(w.admit(a), isFalse);
    expect(w.diagnostics['torVideoPendingBytes'], 1300);
    time += 200;
    final ack = Uint8List(17)..first = 5..last = 1;
    w.receipt(ack);
    w.receipt(ack);
    expect(w.diagnostics['torVideoPendingBytes'], 800);
    w.discard(b);
    w.discard(b);
    expect(w.diagnostics['torVideoPendingBytes'], 0);
    expect(w.admit(a), isTrue);
    w.reset();
    expect(w.diagnostics['torVideoPendingBytes'], 0);
  });
  test('239 hardware window caps bytes and preserves voice priority', () {
    var time = 0;
    final w = VideoWindow(clock: () => time)..codecMode = true;
    Uint8List frame(int i, int size) => Uint8List(size)..last = i;
    for (var i = 0; i < 10; i++) {
      expect(w.admit(frame(i, 1000)), isTrue);
      time += 412;
      w.receipt(Uint8List(17)..first = 5..last = i);
    }
    expect(w.diagnostics['torVideoWindowLimit'], greaterThan(3));
    expect(w.admit(frame(20, 30000)), isTrue);
    expect(w.admit(frame(21, 30000)), isTrue);
    expect(w.previewOnly, isTrue);
    expect(w.admit(frame(22, 1000)), isFalse);
    expect(w.admit(Uint8List(31)), isTrue);
    w.congested(audio: true);
    expect(w.previewOnly, isTrue);
    w.reset();
    expect(w.codecMode, isFalse);
  });

  test('227 replacing video drops stale frames but keeps audio priority', () {
    var time = 0;
    final window = VideoWindow(clock: () => time);
    for (var i = 0; i < 3; i++) {
      expect(window.admit(Uint8List(500)..last = i), isTrue);
    }
    window.congested(audio: true);
    window.reset(preserveAudio: true);
    expect(window.previewOnly, isTrue);
    time = 1801;
    expect(window.previewOnly, isFalse);
    for (var i = 3; i < 6; i++) {
      expect(window.admit(Uint8List(500)..last = i), isTrue);
    }
  });

  test('225 a feedback outage allows a single probe until its own ACK', () {
    var time = 0;
    final window = VideoWindow(clock: () => time);
    Uint8List frame(int i) => Uint8List(500)..last = i;
    Uint8List ack(int i) => Uint8List(17)..first = 5..last = i;
    for (var i = 0; i < 3; i++) {
      expect(window.previewOnly, isFalse);
      expect(window.admit(frame(i)), isTrue);
    }
    expect(window.previewOnly, isTrue);
    expect(window.admit(Uint8List(31)), isTrue);
    time = 4500;
    expect(window.previewOnly, isFalse);
    expect(window.admit(frame(3)), isTrue);
    time += 80;
    window.receipt(ack(1));
    expect(window.previewOnly, isTrue);
    expect(window.admit(frame(4)), isFalse);
    window.receipt(ack(3));
    expect(window.previewOnly, isFalse);
    expect(window.admit(frame(4)), isTrue);
    expect(window.admit(frame(5)), isTrue);
    window.congested(audio: true);
    expect(window.previewOnly, isTrue);
    window.reset();
    expect(window.previewOnly, isFalse);
  });

  test('225 stale video samples cannot carry a partial promotion', () {
    var time = 0;
    final window = VideoWindow(clock: () => time);
    for (var i = 0; i < 12; i++) {
      expect(window.admit(Uint8List(500)..last = i), isTrue);
      time += 80;
      window.receipt(Uint8List(17)..first = 5..last = i);
      if (i == 10) time += 4000;
    }
    expect(window.height, 240);
  });

  test('207 isolated audio delays do not suppress video after silence', () {
    var time = 0;
    final w = VideoWindow(clock: () => time);
    w.audioSample(1000);
    time += 5000;
    w.audioSample(1100);
    expect(w.height, 240);
    expect(w.admit(Uint8List(500)), isTrue);
    time += 1500;
    w.audioSample(900);
    expect(w.height, 144);
  });

  test('207 repeated slow audio pauses video, control and recovery survive', () {
    var time = 0;
    final w = VideoWindow(clock: () => time);
    Uint8List frame(int i) => Uint8List(500)..last = i;
    w.audioSample(1000);
    expect(w.height, 240);
    w.audioSample(120);
    w.audioSample(900);
    expect(w.height, 240);
    w.audioSample(1100);
    expect(w.height, 144);
    expect(w.admit(frame(1)), isFalse);
    expect(w.admit(Uint8List(31)), isTrue);
    time += 1801;
    expect(w.admit(frame(2)), isTrue);
    time += 1200;
    w.receipt(Uint8List(17)..first = 5..last = 2);
    expect(w.admit(frame(3)), isTrue);
    expect(w.admit(frame(4)), isFalse);
    w.reset();
    expect(w.admit(frame(5)), isTrue);
    expect(w.admit(frame(6)), isTrue);
  });

  test('one late frame reduces quality once and old ACKs expire on handover', () {
    var time = 0;
    final w = VideoWindow(clock: () => time);
    Uint8List frame(int i) => Uint8List(500)..last = i;
    Uint8List ack(int i) => Uint8List(17)..first = 5..last = i;
    for (var i = 0; i < 24; i++) {
      expect(w.admit(frame(i)), isTrue);
      time += 80;
      w.receipt(ack(i));
    }
    expect(w.height, 480);
    expect(w.admit(frame(30)), isTrue);
    time += 1700;
    for (var i = 0; i < 12; i++) {
      expect(w.admit(frame(31)), isFalse);
      time += 20;
    }
    w.receipt(ack(30));
    expect(w.height, 360);
    expect(w.admit(frame(32)), isTrue);
    w.reset();
    time += 1200;
    w.receipt(ack(32));
    expect(w.height, 240);
    expect(w.rtt, 0);
    expect(w.admit(frame(33)), isTrue);
  });

  test('bounded video queue and ACK-based quality, audio always wins', () {
    int time = 0;
    final w = VideoWindow(clock: () => time);
    Uint8List frame(int i) => Uint8List(500)..last = i;
    Uint8List ack(int i) => Uint8List(17)..first = 5..last = i;
    expect(w.height, 240);
    for (var i = 0; i < 36; i++) {
      expect(w.admit(frame(i)), isTrue);
      time += 125;
      w.receipt(ack(i));
    }
    expect(w.height, 720);
    expect(w.rtt, 125);
    for (var i = 40; i < 43; i++) {
      expect(w.admit(frame(i)), isTrue);
    }
    w.receipt(ack(10));
    expect(w.admit(frame(43)), isFalse);
    time += 800;
    w.receipt(ack(40));
    expect(w.height, 480);
    w.congested(audio: true);
    expect(w.height, 144);
    expect(w.admit(frame(44)), isFalse);
    time += 4600;
    expect(w.admit(frame(45)), isTrue);
    expect(w.rtt, 0);
  });
  test('237 healthy 412ms onion RTT recovers from 144p instead of locking', () {
    var time = 0, id = 0;
    final w = VideoWindow(clock: () => time);
    void deliver(int bytes, int rtt) {
      final tag = ++id;
      expect(w.admit(Uint8List(bytes)..last = tag), isTrue);
      time += rtt;
      w.receipt(Uint8List(17)..first = 5..last = tag);
    }
    w.congested(audio: true);
    time += 1801;
    for (var i = 0; i < 8; i++) {
      deliver(2000, 412 + i % 3 * 10);
    }
    expect(w.height, 240);
    for (var i = 0; i < 12; i++) {
      deliver(3500, 412);
    }
    expect(w.height, 360);
    // A modest offered load must not drive unchecked HD promotion.
    for (var i = 0; i < 24; i++) {
      deliver(3000, 412);
    }
    expect(w.height, 360);
    expect(w.ackKbps, inInclusiveRange(50, 80));
    for (var i = 0; i < 24; i++) {
      deliver(7000, 412);
    }
    expect(w.height, 480);
    expect(w.diagnostics['torVideoPromotions'], 3);
    expect(w.diagnostics['torVideoBaseRtt'], 412);
  });

  test('237 queue growth and audio feedback suppress quality even with ACKs', () {
    var now = 0, id = 0;
    final w = VideoWindow(clock: () => now);
    void deliver(int delay) {
      final tag = ++id;
      expect(w.admit(Uint8List(4000)..last = tag), isTrue);
      now += delay;
      w.receipt(Uint8List(17)..first = 5..last = tag);
    }
    for (var i = 0; i < 12; i++) {
      deliver(400);
    }
    expect(w.height, 360);
    deliver(560);
    deliver(570);
    expect(w.height, 240);
    // One slow audio receipt must inhibit promotion until it is fresh again.
    for (var i = 0; i < 14; i++) {
      w.audioSample(900);
      w.audioSample(200);
      deliver(400);
      // Each sample here resets the previous slow-audio flag.
    }
    expect(w.height, 360);
    w.audioSample(900);
    for (var i = 0; i < 10; i++) {
      deliver(400);
    }
    expect(w.height, 360);
    w.audioSample(950);
    w.audioSample(1000);
    expect(w.height, 144);
    expect(w.previewOnly, isTrue);
    expect(w.admit(Uint8List(31)), isTrue);
  });

  test('237 known stable route sends one earlier fresh probe, rejects stale receipts', () {
    var now = 0;
    final w = VideoWindow(clock: () => now);
    Uint8List frame(int i) => Uint8List(2000)..last = i;
    Uint8List ack(int i) => Uint8List(17)..first = 5..last = i;
    expect(w.admit(frame(1)), isTrue);
    now = 412;
    w.receipt(ack(1));
    expect(w.admit(frame(2)), isTrue);
    expect(w.admit(frame(2)), isFalse);
    now += 1601;
    expect(w.previewOnly, isTrue);
    expect(w.height, 144);
    now += 1599;
    expect(w.previewOnly, isFalse);
    expect(w.admit(frame(3)), isTrue);
    w.receipt(ack(2));
    expect(w.admit(frame(4)), isFalse);
    now += 412;
    w.receipt(ack(3));
    expect(w.admit(frame(4)), isTrue);
    w.reset();
    expect(w.ackKbps, 0);
    expect(w.rtt, 0);
    w.receipt(ack(4));
    expect(w.diagnostics['torVideoPending'], 0);
  });

  test('238 a valid receipt wakes the blocked camera and duplicate does not', () async {
    var now = 0;
    final w = VideoWindow(clock: () => now);
    for (var i = 1; i <= 3; i++) {
      expect(w.admit(Uint8List(500)..last = i), isTrue);
    }
    expect(w.previewOnly, isTrue);
    var woke = false;
    final wait = w.waitForChange(1000).then((_) => woke = true);
    w.receipt(Uint8List(17)..first = 5..last = 99);
    await Future<void>.delayed(Duration.zero);
    expect(woke, isFalse);
    now = 412;
    w.receipt(Uint8List(17)..first = 5..last = 1);
    await wait.timeout(const Duration(milliseconds: 100));
    expect(woke, isTrue);
    expect(w.previewOnly, isFalse);
  });

  test('238 a single stalled cohort demotes once, rate excludes boundary ACK', () {
    var now = 0;
    final w = VideoWindow(clock: () => now);
    for (var i = 1; i <= 24; i++) {
      expect(w.admit(Uint8List(4000)..last = i), isTrue);
      now += 80;
      w.receipt(Uint8List(17)..first = 5..last = i);
    }
    expect(w.height, 480);
    for (var i = 25; i <= 27; i++) {
      expect(w.admit(Uint8List(4000)..last = i), isTrue);
    }
    now += 1701;
    expect(w.previewOnly, isTrue);
    expect(w.height, 360);
    for (var i = 25; i <= 27; i++) {
      w.receipt(Uint8List(17)..first = 5..last = i);
    }
    expect(w.height, 360);
    expect(w.ackKbps, 0);
    w.reset();
    for (var i = 1; i <= 5; i++) {
      expect(w.admit(Uint8List(4000)..last = i), isTrue);
      now += 250;
      w.receipt(Uint8List(17)..first = 5..last = i);
    }
    // Four 4000-byte arrivals in the full 1000ms bucket, not five.
    expect(w.ackKbps, 128);
  });

  test('238 stable 600ms paths recover clarity but remain bounded by audio', () {
    var now = 0;
    final w = VideoWindow(clock: () => now);
    w.congested(audio: true);
    now = 1801;
    for (var i = 1; i <= 20; i++) {
      expect(w.admit(Uint8List(5000)..last = i), isTrue);
      now += 600;
      w.receipt(Uint8List(17)..first = 5..last = i);
    }
    expect(w.height, 360);
    expect(w.diagnostics['torVideoWindowLimit'], 3);
    w.audioSample(950);
    expect(w.diagnostics['torVideoWindowLimit'], 2);
    w.audioSample(1000);
    expect(w.height, 144);
    expect(w.previewOnly, isTrue);
  });

}
