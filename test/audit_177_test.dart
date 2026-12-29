import 'package:ripplo/core/direct_call.dart';

import 'package:ripplo/translations.dart';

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
  List<PrivateRoute> get routes => [PrivateRoute.briar, PrivateRoute.nostr];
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

  test('Briar success does not restore the immediate Nostr retry', () async {
    final r = SlowRead();
    for (int i = 0; i < 2; i++) {
      expect(r.beginPoll(true), true);
      r.wakeNostr(recovery: true);
      r.readFailed(PrivateRoute.nostr);
      expect(r.endPoll(true), i == 0);
      expect(r.due(PrivateRoute.nostr), i == 0);
    }
    r.wakeNostr(recovery: true);
    expect(r.beginPoll(false), false);
    r.pollAt = 0;
    expect(r.beginPoll(false), true);
    expect(r.due(PrivateRoute.briar), true);
    expect(r.due(PrivateRoute.nostr), false);
    r.endPoll(true);
    // A later successful scheduled read restores the allowance.
    r.response.complete({'packets': []});
    await r.read(PrivateRoute.nostr, () => true, (_) async => true);
    r.wakeNostr(recovery: true);
    expect(r.beginPoll(false), true);
    r.readFailed(PrivateRoute.nostr);
    r.endPoll(false);
    r.wakeNostr(recovery: true);
    expect(r.beginPoll(false), true);
    r.endPoll(true);
    r.close();
  });
  test(
    'network wake just after a failed background read permits only one immediate retry',
    () {
      final r = SlowRead();
      expect(r.beginPoll(true), true);
      r.readFailed(PrivateRoute.nostr);
      expect(r.endPoll(false), false);
      r.wakeNostr(recovery: true);
      expect(r.due(PrivateRoute.nostr), true);
      expect(r.beginPoll(false), true);
      r.readFailed(PrivateRoute.nostr);
      r.endPoll(false);
      r.wakeNostr(recovery: true);
      expect(r.beginPoll(false), false);
      r.close();
    },
  );
  testWidgets('delayed pulse and stop cannot interrupt replacement media', (
    t,
  ) async {
    const c = MethodChannel('local-audit/replacement');
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      c,
      (call) async => true,
    );
    final sent = <Uint8List>[];
    final d = DirectCall(
      scopedControl: true,
      config: const DirectConfig(lan: true),
      token: 'replacement',
      caller: true,
      retiredOffers: {71},
      channel: c,
      send: (p) async {
        sent.add(p);
        return true;
      },
      event: (_, _) {},
    );
    await d.start();
    final pending = d.onNative(
      MethodCall('signal', {
        'token': 'replacement',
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
    final ack = Uint8List.fromList([directTag, 4, 0, 1, ...List.filled(8, 0)]);
    ByteData.sublistView(ack).setInt64(4, 72);
    expect(d.receive(100, ack), true);
    expect(await pending, true);
    await d.onNative(const MethodCall('connected', {'token': 'replacement'}));
    expect(d.connected, true);
    for (int i = 0; i < 6; i++) {
      d.tick();
    }
    Uint8List control(int kind, int offer) {
      final b = Uint8List(10)
        ..[0] = directTag
        ..[1] = kind;
      ByteData.sublistView(b).setInt64(2, offer);
      return b;
    }

    expect(sent.last, control(5, 72));
    for (final kind in [5, 6]) {
      expect(d.receive(98, Uint8List.fromList([directTag, kind])), false);
      expect(d.receive(99, control(kind, 71)), false);
    }
    expect(d.receive(101, control(5, 72)), true);
    expect(d.receive(101, control(5, 72)), false);
    d.tick();
    expect(d.closed, false);
    expect(d.receive(102, control(6, 72)), true);
    expect(d.closed, true);
  });
  testWidgets('a legacy peer retains short pulse and stop controls', (
    tester,
  ) async {
    const channel = MethodChannel('local-audit/legacy');
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      channel,
      (_) async => true,
    );
    final sent = <Uint8List>[];
    final call = DirectCall(
      config: const DirectConfig(lan: true),
      token: 'old',
      caller: true,
      channel: channel,
      scopedControl: false,
      send: (p) async {
        sent.add(p);
        return true;
      },
      event: (_, _) {},
    );
    await call.start();
    call.tick();
    expect(sent.single, [directTag, 5]);
    expect(call.receive(1, sent.single), true);
    call.fail();
    expect(sent.last, [directTag, 6]);
    await tester.pump();
  });
  const ch = MethodChannel('messenger/chat_location');
  {
    testWidgets('live map backs off even when the previous pin expires', (
      tester,
    ) async {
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
        return c.method != 'radarStart';
      });
      await pumpScreen(
        tester,
        peopleScreen(sc),
        scene: sc,
        theme: Brightness.dark,
      );
      await tester.tap(find.byKey(const ValueKey('people.map')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('live-atlas-location')));
      await tester.pumpAndSettle();
      for (int i = 0; i < 12; i++) {
        await tester.pump(const Duration(seconds: 1));
      }
      expect(n, 3);
      for (int i = 12; i < 59; i++) {
        await tester.pump(const Duration(seconds: 1));
      }
      expect(n, 5);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }
  testWidgets('switching viewers keeps the newest fix without renewing it', (
    t,
  ) async {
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
    final viewer = Object();
    s.followLocal(viewer);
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
    ms = 2000;
    s.unfollowLocal(viewer);
    s.followLocal(Object());
    await t.pump();
    expect(s.localPoint?.lat, 45);
    expect(s.latest?.lat, 44);
    ms = 16000;
    expect(s.localPoint, isNull);
  });
}
