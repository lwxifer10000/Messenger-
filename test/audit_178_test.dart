import 'package:ripplo/ui/components/offline_atlas.dart';
import 'package:ripplo/core/direct_call.dart';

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

  test(
    'Nostr successful submission after failed read wakes replies once',
    () async {
      final r = SlowRead();
      expect(r.beginPoll(true), true);
      r.readFailed(PrivateRoute.nostr);
      r.endPoll(false);
      r.response.complete({});
      expect(
        await r.submit(Uint8List.fromList([1]), () => true, offset: 1),
        PrivateRoute.nostr,
      );
      expect(r.due(PrivateRoute.nostr), true);
      expect(r.beginPoll(false), true);
      r.readFailed(PrivateRoute.nostr);
      r.endPoll(false);
      await r.submit(Uint8List.fromList([2]), () => true, offset: 1);
      expect(r.due(PrivateRoute.nostr), false);
      expect(r.beginPoll(false), false);
      r.close();
    },
  );
  testWidgets('a repeated video request cannot start replacement negotiation', (
    t,
  ) async {
    const channel = MethodChannel('audit177/media');
    var starts = 0;
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
      c,
    ) async {
      if (c.method == 'start') starts++;
      return true;
    });
    final history = DirectStarts();
    DirectCall peer(String token) => DirectCall(
      starts: history,
      config: const DirectConfig(lan: true),
      token: token,
      caller: true,
      localOnDemand: true,
      scopedControl: true,
      retiredOffers: {71},
      channel: channel,
      send: (p) async => true,
      event: (_, _) {},
    );
    final old = peer('call.1');
    final request = Uint8List.fromList([directTag, 7, 0, 0, 0, 0]);
    expect(old.receive(44, request), true);
    await t.pump();
    old.close();
    await t.pump();
    final d = peer('call.2');
    expect(d.receive(45, request), false);
    expect(d.receive(46, Uint8List.fromList([directTag, 7])), false);
    expect(d.started, false);
    expect(d.receive(47, Uint8List.fromList([directTag, 7, 0, 0, 0, 1])), true);
    expect(
      d.receive(48, Uint8List.fromList([directTag, 9, 0, 0, 0, 0])),
      false,
    );
    expect(d.closed, false);
    await t.pump();
    expect(starts, 2);
    expect(d.started, true);
    await d.onNative(const MethodCall('connected', {'token': 'call.2'}));
    expect(
      d.receive(49, Uint8List.fromList([directTag, 9, 0, 0, 0, 1])),
      false,
    );
    final late = Uint8List.fromList([directTag, 7, 0, 0, 0, 2]);
    expect(d.receive(50, late), false);
    d.close();
    final next = peer('call.3');
    expect(next.receive(51, late), false);
    expect(next.started, false);
    next.close();
    await t.pump();
  });
  testWidgets('start failure before offer informs remote immediately', (
    t,
  ) async {
    const channel = MethodChannel('audit177/fail');
    final packets = <Uint8List>[];
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      channel,
      (c) async => c.method != 'start',
    );
    final other = DirectCall(
      config: const DirectConfig(lan: false),
      starts: DirectStarts(),
      token: 'callee',
      caller: false,
      scopedControl: true,
      channel: const MethodChannel('audit177/peer'),
      send: (p) async => true,
      event: (_, _) {},
    );
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      other.channel,
      (c) async => true,
    );
    await other.start();
    final d = DirectCall(
      config: const DirectConfig(lan: false),
      starts: DirectStarts(),
      token: 'call',
      caller: true,
      scopedControl: true,
      channel: channel,
      send: (p) async {
        packets.add(p);
        return true;
      },
      event: (_, _) {},
    );
    await d.start();
    expect(d.closed, true);
    expect(packets.length, 2);
    expect(other.receive(1, packets.first), true);
    expect(other.receive(2, packets.last), true);
    expect(other.closed, true);
    await t.pump();
  });
  test('atlas wraps straight lines and roads in both directions', () {
    const camera = AtlasCamera(Offset(.5, .5), 1);
    final a = camera.offset(projectPoint(0, 179.9)),
        b = camera.offset(projectPoint(0, -179.9));
    expect((b - a).distance, greaterThan(511));
    expect(((a + b) / 2).distance, lessThan(.001));
    for (final path in [
      [a, b],
      [b, a],
      [a, b, a],
    ]) {
      final parts = atlasPathParts(path, camera.pixels, 0).toList();
      expect(parts.length, path.length);
      for (final part in parts) {
        expect(part.every((p) => p.dx.abs() > 255), true);
      }
    }
    expect(
      atlasPathParts([Offset.zero, const Offset(3, 4)], 512, 0).single.length,
      2,
    );
  });
  const ch = MethodChannel('messenger/chat_location');
  {
    testWidgets('radar backs off on unavailable', (tester) async {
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
          throw PlatformException(code: 'unavailable');
        }
        return c.method != 'radarStart';
      });
      await pumpScreen(
        tester,
        peopleScreen(sc),
        scene: sc,
        theme: Brightness.dark,
      );
      await tester.tap(find.byKey(const ValueKey('people.radar')));
      await tester.pumpAndSettle();

      for (int i = 0; i < 25; i++) {
        await tester.pump(const Duration(seconds: 1));
      }
      expect(n, 3);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }
  for (final failFirst in [false, true]) {
    testWidgets(
      'avoid duplicate accepted fixes but retry failures, failFirst=$failFirst',
      (t) async {
        final sc = scene('chat-messages');
        var ms = 0;
        final stamps = <int>[];
        t.binding.defaultBinaryMessenger.setMockMethodCallHandler(ch, (
          c,
        ) async {
          if (c.method == 'liveFix') return [44, 26, 4, ms > 10000 ? 0 : ms];
          return true;
        });
        late ChatLiveSession session;
        session = ChatLiveSession(
          state: sc.state,
          peer: kBobId,
          allowed: () => true,
          elapsedMs: () => ms,
          now: () => sc.nowMs + ms,
          publish: (p, v) async {
            if (p != null) stamps.add(session.lastFix);
            return v() && !(failFirst && stamps.length == 1);
          },
          failed: fail,
        );
        addTearDown(session.dispose);
        session.start(15);
        await t.pump();
        for (ms = 5000; ms <= 10000; ms += 5000) {
          await t.pump(const Duration(seconds: 5));
        }
        expect(stamps, [sc.nowMs, if (failFirst) sc.nowMs]);
        await t.pump(const Duration(seconds: 5));
        expect(stamps.last, sc.nowMs + 15000);
      },
    );
  }
}
