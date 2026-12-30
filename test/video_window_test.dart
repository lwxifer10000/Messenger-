import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:ripplo/simplex/video_window.dart';

void main() {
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
}
