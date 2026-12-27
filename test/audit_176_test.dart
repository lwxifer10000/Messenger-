import 'package:ripplo/util/js_compat.dart' as js;
import 'package:ripplo/core/direct_call.dart';

import 'package:ripplo/translations.dart';
import 'package:ripplo/services/atlas_tiles.dart';

import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ripplo/routing/private_routes.dart';
import 'package:ripplo/ui/components/chat_live_session.dart';

import 'support/fixtures.dart';
import 'support/pump_screen.dart';
import 'views/people_view_golden_test.dart' show peopleScreen;

class SlowRead extends PrivateRoutes {
  final response = Completer<Map>();
  @override
  List<PrivateRoute> get routes => [PrivateRoute.nostr];
  @override
  bool sameMailbox(PrivateRoutes other) => identical(this, other);
  @override
  Future<Map> exchange(
    PrivateRoute route,
    String action,
    String data,
    bool Function() current,
  ) => response.future;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'wake survives failed read once and preserves backoff on repeat',
    () async {
      final r = SlowRead();
      expect(r.beginPoll(true), true);
      final op = r.read(PrivateRoute.nostr, () => true, (b) async => true);
      r.wakeNostr();
      r.response.completeError(const FormatException('unreachable'));
      await expectLater(op, throwsFormatException);
      r.readFailed(PrivateRoute.nostr);
      expect(r.endPoll(false), true);
      expect(r.due(PrivateRoute.nostr), true);
      expect(r.beginPoll(false), true);
      r.wakeNostr();
      r.readFailed(PrivateRoute.nostr);
      expect(r.endPoll(false), false);
      expect(r.beginPoll(false), false);
      r.close();
    },
  );
  test('old route invalidation permits one fresh Nostr read', () async {
    final r = SlowRead();
    var epoch = 1;
    expect(r.beginPoll(true), true);
    final op = r.read(PrivateRoute.nostr, () => epoch == 1, (b) async => true);
    r.wakeNostr();
    epoch++;
    r.response.completeError(const FormatException('expired'));
    await expectLater(op, throwsFormatException);
    // The old epoch is ignored before readFailed in _pollPrivate.
    expect(r.endPoll(false), true);
    expect(r.due(PrivateRoute.nostr), true);
    expect(r.beginPoll(true), true);
    expect(r.endPoll(true), false);
    r.close();
  });
  testWidgets(
    'a delayed ACK from the previous negotiation cannot confirm a new offer',
    (t) async {
      const c = MethodChannel('local-audit/rtc');
      t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        c,
        (call) async => true,
      );
      final earlier = <Uint8List>[];
      final old = DirectCall(
        config: const DirectConfig(lan: true),
        token: 'sameCall.1',
        caller: false,
        channel: c,
        send: (p) async {
          earlier.add(p);
          return true;
        },
        event: (_, _) {},
      );
      await old.start();
      expect(
        old.receive(
          18,
          DirectPacket(1, 1, 71, [
            Uint8List.fromList([1, 2]),
          ]).encode(),
        ),
        true,
      );
      await t.pump();
      final previousAck = earlier.single;
      old.close();
      await t.pump();
      final packets = <Uint8List>[];
      final d = DirectCall(
        config: const DirectConfig(lan: true),
        token: 'sameCall.2',
        caller: true,
        retiredOffers: {71},
        channel: c,
        send: (p) async {
          packets.add(p);
          return true;
        },
        event: (_, _) {},
      );
      await d.start();
      final result = d.onNative(
        MethodCall('signal', {
          'token': 'sameCall.2',
          'data': {
            'kind': 1,
            'id': 72,
            'parts': [
              Uint8List.fromList([1, 2]),
            ],
          },
        }),
      );
      await t.pump();
      expect(DirectPacket.read(packets.single)?.id, 72);
      expect(d.receive(20, previousAck), false);
      expect(d.receive(21, Uint8List.fromList([directTag, 4, 0, 1])), false);
      final current = Uint8List.fromList(previousAck);
      ByteData.sublistView(current).setInt64(4, 72);
      expect(d.receive(22, current), true);
      expect(await result, true);
      expect(d.connected, false);
      d.close();
    },
  );
  testWidgets('legacy peer still accepts four byte ACKs', (t) async {
    const c = MethodChannel('local-audit/legacy');
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      c,
      (call) async => true,
    );
    final d = DirectCall(
      config: const DirectConfig(lan: true),
      token: 'legacy',
      caller: true,
      scopedAck: false,
      channel: c,
      send: (p) async => true,
      event: (_, _) {},
    );
    await d.start();
    final pending = d.onNative(
      MethodCall('signal', {
        'token': 'legacy',
        'data': {
          'kind': 1,
          'id': 72,
          'parts': [
            Uint8List.fromList([1, 2]),
          ],
        },
      }),
    );
    await t.pump();
    expect(d.receive(2, Uint8List.fromList([directTag, 4, 0, 1])), true);
    expect(await pending, true);
    d.close();
  });
  test('saved atlas center survives polar clipping and wraparound', () {
    for (final x in [0, 101, tileCount - 1]) {
      for (final y in [0, 1, 100, tileCount - 2, tileCount - 1]) {
        final original = (x: x, y: y);
        final cells = areaTiles(original);
        expect(savedAreaCenter(cells), original);
      }
    }
  });
  const ch = MethodChannel('messenger/chat_location');
  for (final clock in [false, true]) {
    testWidgets(
      clock
          ? 'radar keeps a valid pin after clock rollback'
          : 'radar backs off GPS polls when stream registration fails',
      (tester) async {
        final sc = scene('chat-messages');
        sc.state.contact(kBobId)!['ik'] = 'test';
        final ts = sc.nowMs;
        sc.state.livePositions.receive(kBobId, 'test', {
          'ts': ts,
          'lat': 44.001,
          'lon': 26,
          'accuracy': 3,
        }, ts);
        addTearDown(sc.state.livePositions.clear);
        var n = 0;
        tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(ch, (
          c,
        ) async {
          if (c.method == 'current') {
            n++;
            return [44, 26, 4];
          }
          return c.method != 'radarStart' || clock;
        });
        await pumpScreen(
          tester,
          peopleScreen(sc),
          scene: sc,
          theme: Brightness.dark,
        );
        await tester.tap(find.byKey(const ValueKey('people.radar')));
        await tester.pumpAndSettle();
        final distance = find.text(t('friendDistance', {'distance': '111 m'}));
        expect(distance, findsOneWidget);
        if (clock) {
          js.now = () => ts - 60000;
          sc.state.touch();
          await tester.pumpAndSettle();
          expect(
            sc.state.livePositions.get(kBobId, 'test', js.now()),
            isNotNull,
          );
          expect(distance, findsOneWidget);
        } else {
          for (int i = 0; i < 12; i++) {
            await tester.pump(const Duration(seconds: 1));
          }

          expect(n, 3);
        }
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );
  }
  testWidgets(
    'live display never goes back to an older preview on missing sample',
    (t) async {
      final sc = scene('chat-messages');
      var ms = 0, reads = 0;
      String? token;
      t.binding.defaultBinaryMessenger.setMockMethodCallHandler(ch, (c) async {
        if (c.method == 'radarStart') token = (c.arguments as Map)['token'];
        if (c.method == 'liveFix') {
          reads++;
          return reads == 1
              ? [44, 26, 4, 0]
              : reads == 2
              ? [46, 26, 4, 0]
              : null;
        }
        if (c.method == 'liveHealth') return 'running';
        return true;
      });
      final s = ChatLiveSession(
        state: sc.state,
        peer: kBobId,
        allowed: () => true,
        elapsedMs: () => ms,
        now: () => sc.nowMs + ms,
        publish: (p, v) async => v(),
        failed: fail,
      );
      addTearDown(s.dispose);
      s.start(15);
      await t.pump();
      s.followLocal(Object());
      await t.pump();
      ms = 1000;
      await t.binding.defaultBinaryMessenger.handlePlatformMessage(
        'messenger/radar_gps',
        const StandardMethodCodec().encodeMethodCall(
          MethodCall('position', [token, 45.0, 26.0, 3.0, 0]),
        ),
        (_) {},
      );
      expect(s.localPoint?.lat, 45);
      ms = 5000;
      await t.pump(const Duration(seconds: 5));
      expect(s.localPoint?.lat, 46);
      ms = 10000;
      await t.pump(const Duration(seconds: 5));
      expect(s.latest, isNull);
      expect(s.localPoint?.lat, 46);
      ms = 20000;
      expect(s.localPoint, isNull);
    },
  );
}
