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
  for (final split in [true, false]) {
    testWidgets('a prediction can overtake a split IDR (split=$split)', (
      tester,
    ) async {
      final bridge = tester.binding.defaultBinaryMessenger;
      final decoded = <int>[];
      var requests = 0;
      bridge.setMockMethodCallHandler(avcChannel, (call) async {
        if (call.method == 'avcOpen') return 42;
        if (call.method == 'avcDecode') {
          decoded.add((call.arguments['bytes'] as Uint8List).first);
          return 1;
        }
        return null;
      });
      addTearDown(() => bridge.setMockMethodCallHandler(avcChannel, null));
      final player = AvcPlayer((_, _) {}, needKey: () => requests++)
        ..mask = 112;
      final key = avcParts(
        Uint8List(70000)
          ..[1] = 1
          ..[2] = 8,
        5,
        8,
      ).toList();
      final next = avcParts(
        Uint8List(split ? 86000 : 100)..[2] = 9,
        5,
        9,
      ).toList();
      expect(player.accept(1, key.first), isNull);
      expect(player.accept(3, next.first), isNull);
      expect(player.accept(3, next.first), isNull);
      expect(decoded, isEmpty);
      expect(player.accept(2, key.last), split ? 2 : 3);
      if (split) expect(player.accept(4, next.last), 4);
      await tester.pump();
      expect(decoded, [8, 9]);
      expect(requests, 0);
      expect(player.accept(1, key.first), isNull);
      expect(player.accept(3, next.first), isNull);
      player.clear();
    });
  }

  testWidgets(
    'a second gap asks for sync and a new IDR supersedes the old one',
    (tester) async {
      final bridge = tester.binding.defaultBinaryMessenger;
      var requests = 0, decoded = 0;
      bridge.setMockMethodCallHandler(
        avcChannel,
        (call) async => call.method == 'avcOpen' ? 42 : 1,
      );
      addTearDown(() => bridge.setMockMethodCallHandler(avcChannel, null));
      final player = AvcPlayer(
        (_, count) => decoded += count,
        needKey: () => requests++,
      )..mask = 112;
      final key = avcParts(Uint8List(70000)..[1] = 1, 5, 2).toList();
      player.accept(1, key.first);
      player.accept(3, avcParts(Uint8List(800), 5, 3).single);
      player.accept(4, avcParts(Uint8List(800), 5, 4).single);
      await tester.pump();
      expect((decoded, requests), (0, 1));
      player.accept(5, avcParts(Uint8List(800)..[1] = 1, 4, 5).single);
      await tester.pump();
      expect((decoded, requests), (1, 1));
      expect(player.accept(2, key.last), isNull);
      player.clear();
    },
  );

  group('adaptive camera cadence', () {
    const all = 0x7c7c70;
    var seq = 0;
    setUp(() {
      seq = 0;
      auto.available = all;
    });
    void tick(
      int count, {
      int? sent,
      int? received,
      int rtt = 40,
      int kbps = 14400,
      int limit = 60,
      int mask = all,
      bool busy = false,
      bool fresh = true,
      bool sd = false,
      String path = 'mobile',
    }) {
      for (var i = 0; i < count; i++) {
        now += 1000;
        if (fresh) seq++;
        final delivered = auto.rate == 60 ? 58 : 29;
        auto.report(seq, mask, received ?? delivered, now);
        auto.sample(
          now: now,
          sent: sent ?? delivered,
          kbps: kbps,
          rtt: rtt,
          limit: limit,
          busy: busy,
          hd: !sd,
          sd: sd,
          route: path,
        );
      }
    }

    test(
      '60 requires sustained delivery in both directions at this resolution',
      () {
        tick(4, sent: 19, received: 18);
        expect((auto.level, auto.rate), (4, 30));
        tick(6);
        expect((auto.level, auto.rate), (5, 30));
        tick(6);
        expect((auto.level, auto.rate), (6, 30));
        tick(9, received: 24);
        tick(5);
        expect(auto.rate, 30);
        tick(1);
        expect((auto.level, auto.rate), (6, 60));
        tick(1, sent: 60, received: 55);
        expect(auto.rate, 60);
        tick(1, received: 37);
        expect(auto.rate, 60);
        tick(1, received: 38);
        expect(auto.rate, 30);
        tick(10);
        expect(auto.rate, 30);
        tick(11);
        expect(auto.rate, 60);
        tick(1, rtt: 108);
        expect((auto.level, auto.rate), (5, 30));
      },
    );

    test('switches compatible SD and HD streams without a JPEG detour', () {
      auto.available = 0x0c0c00;
      tick(4, kbps: 3200, sd: true);
      expect((auto.level, auto.rate), (2, 30));
      tick(2, kbps: 9000);
      expect((auto.level, auto.rate), (2, 30));
      tick(1, kbps: 9000);
      expect((auto.level, auto.rate), (3, 30));
      tick(1, kbps: 3200, sd: true);
      expect((auto.level, auto.rate), (2, 30));
    });

    test('a spike cannot spend lower quality samples on QHD or UHD', () {
      tick(4, kbps: 8500);
      for (var i = 0; i < 10; i++) {
        tick(5, kbps: 10990, limit: 30);
        tick(1, kbps: 11010, limit: 30);
        expect(auto.level, 4);
      }
      tick(5, kbps: 11010, limit: 30);
      expect(auto.level, 5);
      tick(5, rtt: 101, limit: 30);
      tick(1, rtt: 98, limit: 30);
      expect(auto.level, 5);
      tick(5, rtt: 98, limit: 30);
      expect(auto.level, 6);
    });

    test(
      'brief dips are absorbed and persistent pressure lowers resolution',
      () {
        tick(16);
        for (var i = 0; i < 10; i++) {
          tick(2, kbps: 11990, rtt: 104, limit: 30);
          expect((auto.level, auto.rate), (6, 30));
          tick(1, kbps: 12010, limit: 30);
        }
        tick(3, kbps: 11990, limit: 30);
        expect((auto.level, auto.rate), (5, 30));
        tick(1, kbps: 8500);
        expect((auto.level, auto.rate), (4, 30));
        tick(1, sd: true, kbps: 3200);
        expect((auto.level, auto.rate), (2, 30));
      },
    );

    test('a shallow Wi-Fi dip keeps Full HD only with healthy feedback', () {
      tick(4, kbps: 8200, path: 'lan');
      tick(2, sd: true, kbps: 7900, rtt: 83, path: 'lan');
      expect((auto.level, auto.rate), (4, 30));
      tick(1, kbps: 8100, path: 'lan');
      tick(1, sd: true, kbps: 7900, path: 'lan', busy: true);
      expect((auto.level, auto.rate), (2, 30));
    });

    test('receiver withdrawal and thermal limits skip the grace period', () {
      tick(16);
      tick(1, kbps: 11990, mask: all & ~0x404040);
      expect((auto.level, auto.rate), (5, 30));
      tick(1, kbps: 10990, limit: 24);
      expect((auto.level, auto.rate), (4, 24));
      tick(1, mask: 0);
      expect(auto.rate, 0);
    });

    test('SD promotion needs consecutive reports for the same profile', () {
      tick(4, kbps: 3200, sd: true);
      for (var i = 0; i < 5; i++) {
        tick(2, kbps: 8100);
        tick(1, sd: true, kbps: 5400);
        expect(auto.level, 2);
      }
      tick(3, kbps: 8600);
      expect((auto.level, auto.rate), (3, 30));
    });

    test('a Full HD downgrade keeps the negotiated HD hardware profile', () {
      tick(4, kbps: 9000);
      expect((auto.level, auto.rate), (4, 30));
      auto.backOff();
      expect((auto.level, auto.rate), (3, 30));
      tick(4, kbps: 9000);
      expect((auto.level, auto.rate), (3, 30));
    });

    test('SD and HD cameras can reach 60 without higher profiles', () {
      auto.available = 0x0c0c00;
      tick(10, kbps: 3200, sd: true);
      expect((auto.level, auto.rate), (2, 60));
      tick(1, kbps: 2200, sd: true);
      expect((auto.level, auto.rate), (2, 30));
      tick(22, kbps: 9000);
      expect((auto.level, auto.rate), (3, 60));
      tick(1, path: 'wifi');
      expect(auto.rate, 0);
    });

    test(
      'receiver limits, battery saver and thermal pressure override a fast sender',
      () {
        tick(30, mask: limitedProfiles(all, 30));
        expect(auto.rate, 30);
        tick(7);
        expect(auto.rate, 60);
        tick(1, limit: 30);
        expect(auto.rate, 30);
        tick(1, limit: 24);
        expect(auto.rate, 24);
        tick(20, mask: legacyAvc);
        expect(auto.rate, 24);
        tick(1, mask: 0);
        expect(auto.rate, 0);
      },
    );

    test(
      'delayed and replayed feedback never promotes; stale feedback ends AVC',
      () {
        tick(4);
        tick(3, fresh: false);
        expect(auto.rate, 30);
        tick(1, fresh: false);
        expect(auto.rate, 0);
        tick(10, mask: 0x7c0000);
        expect(auto.rate, 0);
      },
    );

    test(
      'busy transmitter, weak link and slow hardware reduce cadence first',
      () {
        auto.available = 0x101010;
        tick(10);
        expect(auto.rate, 60);
        tick(1, busy: true);
        expect(auto.rate, 30);
        tick(22);
        expect(auto.rate, 60);
        tick(1, kbps: 9000);
        expect(auto.rate, 30);
        tick(3, sent: 16);
        expect(auto.rate, 24);
        tick(1, kbps: 4000);
        expect(auto.rate, 0);
      },
    );

    test('camera failure retries the same resolution before lowering it', () {
      tick(4);
      auto.failed(4, 30, fastSession: true);
      expect((auto.level, auto.rate, auto.fastCapable), (4, 30, false));
      auto.failed(4, 30, fastSession: false);
      expect((auto.level, auto.rate), (4, 24));
      auto.failed(4, 24, fastSession: false);
      expect(auto.rate, 0);
    });

    test(
      'wire cadence is bound to the whole frame and legacy bytes stay unchanged',
      () {
        final bytes = Uint8List(60000)..[1] = 1;
        final receiver = AvcAssembler();
        final slow = avcParts(bytes, 4, 1, fps: 30).toList();
        final fast = avcParts(bytes, 4, 1, fps: 60).toList();
        expect(avcParts(bytes, 4, 2).first[3], 1);
        expect(avcParts(bytes, 4, 2, fps: 120), isEmpty);
        expect(receiver.accept(1, fast.first), isNull);
        expect(receiver.accept(2, slow.last), isNull);
        final complete = receiver.accept(3, fast.last);
        expect(complete?.fps, 60);
        expect(complete?.key, true);
        expect(
          receiver.accept(4, Uint8List.fromList(slow.first)..[3] = 9),
          isNull,
        );
      },
    );

    testWidgets(
      'dynamic cadence updates decoder timing without replacing its texture',
      (tester) async {
        final bridge = tester.binding.defaultBinaryMessenger;
        final decoded = <int>[];
        var opens = 0;
        bridge.setMockMethodCallHandler(avcChannel, (call) async {
          if (call.method == 'avcOpen') {
            opens++;
            return 8;
          }
          if (call.method == 'avcDecode') {
            decoded.add(call.arguments['fps'] as int);
            return 1;
          }
          return null;
        });
        addTearDown(() => bridge.setMockMethodCallHandler(avcChannel, null));
        final player = AvcPlayer((_, _) {})..mask = all;
        for (final fps in [30, 60, 30]) {
          final bytes = Uint8List.fromList([0, seq == 0 ? 1 : 0, 3]);
          player.accept(++seq, avcParts(bytes, 4, seq, fps: fps).single);
          await tester.pump();
        }
        expect(opens, 1);
        expect(decoded, [30, 60, 30]);
        player.clear();
      },
    );
  });
}
