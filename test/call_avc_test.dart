import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:ripplo/core/call_avc.dart';
import 'package:ripplo/crypto/call_frame_encryption.dart';

void main() {
  late AvcAdaptation auto;
  var now = 0;
  setUp(() {
    auto = AvcAdaptation()..available = 112;
    now = 100000;
  });

  void samples(
    int count, {
    int mask = 112,
    int sent = 23,
    int received = 21,
    int rtt = 40,
    int kbps = 14400,
    bool reports = true,
    String route = 'mobile',
    bool hd = true,
  }) {
    for (var n = 0; n < count; n++) {
      now += 1000;
      if (reports) auto.report(now, mask, received, now);
      auto.sample(
        now: now,
        sent: sent,
        kbps: kbps,
        rtt: rtt,
        hd: hd,
        route: route,
      );
    }
  }

  test('HD advances to Full HD, QHD and UHD with fresh peer reports', () {
    samples(3);
    expect(auto.level, 3);
    samples(1);
    expect(auto.level, 4);
    samples(6);
    expect(auto.level, 5);
    samples(6);
    expect(auto.level, 6);
    samples(1, kbps: 8000);
    expect(auto.level, 4);
    samples(1, rtt: 201);
    expect(auto.level, 3);
  });

  test('slow phone, legacy peer and stale reports cannot promote', () {
    samples(12, reports: false);
    samples(12, sent: 10);
    samples(12, received: 10);
    expect(auto.level, 3);
    samples(4);
    expect(auto.level, 4);
    samples(4, reports: false);
    expect(auto.level, 3);
    samples(12, mask: 0);
    expect(auto.level, 3);
  });

  test(
    'camera and decoder masks intersect and route changes reset quality',
    () {
      auto.available = 80;
      samples(15);
      expect(auto.level, 6);
      samples(1, route: 'wifi');
      expect(auto.level, 3);
      samples(16, route: 'wifi', mask: 48);
      expect(auto.level, 4);
      samples(3, route: 'wifi', received: 5);
      expect(auto.level, 3);
      samples(5, route: 'wifi');
      expect(auto.level, 3);
    },
  );

  test('failed encoder is excluded until a new camera starts', () {
    samples(4);
    auto.backOff(disable: true);
    expect(auto.level, 3);
    samples(12);
    expect(auto.level, 5);
    samples(1, hd: false);
    expect(auto.level, 3);
  });

  test(
    'encrypted 4K frame tolerates fragment reordering, rejects tampering and replay',
    () async {
      final data = Uint8List.fromList(List.generate(178234, (i) => i % 256))
        ..[0] = 3
        ..[1] = 1;
      final id = Uint8List(8);
      final key = importCallKey(Uint8List(32));
      final parts = avcParts(data, 6, 9).toList();
      expect(parts.length, 4);
      final receiver = AvcAssembler();
      AvcUnit? frame;
      for (final n in [2, 3, 1, 0]) {
        final packet = await sealFrame(key, id, 2, n, parts[n]);
        expect(packet.length + 1, lessThanOrEqualTo(60030));
        final opened = await openFrame(key, id, 2, packet);
        frame = receiver.accept(opened.seq, opened.plain);
        packet.last ^= 1;
        await expectLater(openFrame(key, id, 2, packet), throwsA(anything));
      }
      expect(frame!.seq, 3);
      expect(frame.level, 6);
      expect(frame.turns, 3);
      expect(frame.key, isTrue);
      expect(frame.bytes, Uint8List.sublistView(data, 2));
      expect(receiver.accept(0, parts.first), isNull);
    },
  );

  test('oversize, truncated and inconsistent parts never produce a frame', () {
    final receiver = AvcAssembler();
    expect(avcParts(Uint8List(448003), 4, 1), isEmpty);
    final valid = avcParts(Uint8List(56003), 4, 1).toList();
    expect(
      receiver.accept(0, Uint8List.sublistView(valid.first, 0, 20)),
      isNull,
    );
    expect(receiver.accept(1, valid.first), isNull);
    expect(receiver.accept(2, Uint8List.fromList(valid.last)..[1] = 5), isNull);
    expect(
      receiver.accept(3, Uint8List.fromList(valid.last)..[9] = 255),
      isNull,
    );
    expect(receiver.accept(4, avcParts(Uint8List(12), 6, 2).single)?.level, 6);
    expect(receiver.accept(5, valid.last), isNull);
  });

  testWidgets(
    'a decoder waits for an IDR after packet loss and retires on failure',
    (tester) async {
      final bridge = tester.binding.defaultBinaryMessenger;
      var fail = false, decoded = 0;
      Uint8List? displayed;
      bridge.setMockMethodCallHandler(avcChannel, (call) async {
        if (call.method == 'avcOpen') return 42;
        if (call.method == 'avcDecode') return fail ? -1 : 1;
        return null;
      });
      addTearDown(() => bridge.setMockMethodCallHandler(avcChannel, null));
      final player = AvcPlayer((bytes, count) {
        displayed = bytes;
        decoded += count;
      })..mask = 112;
      Future<void> send(int seq, bool key) async {
        player.accept(
          seq,
          avcParts(Uint8List.fromList([0, key ? 1 : 0, 1]), 5, seq).single,
        );
        await tester.pump();
      }

      await send(1, true);
      await send(3, false);
      await send(4, false);
      expect(decoded, 1);
      expect(isTexture(displayed), isTrue);
      await send(5, true);
      await send(6, false);
      expect(decoded, 3);
      fail = true;
      await send(7, false);
      expect(player.mask, 80);
      player.clear();
    },
  );
}
