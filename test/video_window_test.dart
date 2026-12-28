import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:ripplo/simplex/video_window.dart';

void main() {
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
