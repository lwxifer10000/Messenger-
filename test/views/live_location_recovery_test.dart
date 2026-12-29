import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ripplo/core/app_state.dart';
import 'package:ripplo/core/live_position.dart';
import 'package:ripplo/translations.dart';
import 'package:ripplo/ui/components/chat_live_session.dart';
import 'package:ripplo/ui/components/location_sensors.dart';
import 'package:ripplo/ui/components/radar.dart';
import 'package:ripplo/ui/views/nearby_people_view.dart';
import 'package:ripplo/ui/views/find_friend_view.dart' show livePins;

import '../support/fixtures.dart';
import '../support/pump_screen.dart';

void main() {
  setUpAll(setUpGoldens);
  const channel = MethodChannel('messenger/chat_location');
  test('GPS recovery is bounded and does not retry denied permissions', () {
    final gps = GpsRequest();
    for (final error in ['gpsUnavailable', 'gpsTimeout']) {
      for (final seconds in [5, 10, 20]) {
        expect(gps.retryDelay(error), Duration(seconds: seconds));
      }
      expect(gps.retryDelay(error), isNull);
      expect(gps.retryDelay(null), isNull);
    }
    expect(gps.retryDelay('gpsPermission'), isNull);
    expect(gps.retryDelay('gpsDisabled'), isNull);
    expect(gps.retryDelay('gpsTimeout'), const Duration(seconds: 5));
    gps.cancel();
    expect(gps.retryDelay('gpsTimeout'), const Duration(seconds: 5));
  });
  for (final mode in ['map', 'radar', 'inactive', 'stop']) {
    testWidgets('live location recovery after $mode interruption', (
      tester,
    ) async {
      final sc = scene('chat-messages'), s = sc.state;
      final ts = sc.nowMs;
      s.contact(kBobId)!['ik'] = 'bob';
      s.contacts['ana'] = {'id': 'ana', 'ik': 'ana', 'name': 'Ana'};
      s.chats = [
        Chat(s.map({'id': 'ana', 'type': 'direct', 'name': 'Ana'})),
        ...s.chats,
      ];
      void pin(String id, int stamp) =>
          s.livePositions.receive(id, id == kBobId ? 'bob' : 'ana', {
            'ts': stamp,
            'lat': id == 'ana' ? 45.7 : 45.8,
            'lon': 27.12,
            'accuracy': 7,
          }, stamp);
      pin(kBobId, ts - 1000);
      pin('ana', ts);
      addTearDown(s.livePositions.clear);
      final platform = tester.binding.defaultBinaryMessenger;
      int gps = 0;
      platform.setMockMethodCallHandler(channel, (c) async {
        if (c.method == 'current') {
          gps++;
          if (gps == 2) throw PlatformException(code: 'timeout');
          return [45.69, 27.16, 4];
        }
        if (c.method == 'liveFix') return [45.69, 27.16, 4];
        return true;
      });
      addTearDown(() => platform.setMockMethodCallHandler(channel, null));
      final session = ChatLiveSession(
        state: s,
        peer: kBobId,
        allowed: () => true,
        publish: (p, v) async => true,
        failed: fail,
        now: () => ts,
      );
      if (mode == 'stop') {
        session.start(0);
        await tester.pump();
      }
      final map = mode == 'map' || mode == 'inactive';
      await pumpScreen(
        tester,
        map
            ? ListenableBuilder(
                listenable: s,
                builder: (_, _) => LiveContactsMap(
                  state: s,
                  visible: true,
                  initialPeer: kBobId,
                ),
              )
            : ListenableBuilder(
                listenable: s,
                builder: (_, _) => ChatRadar(
                  const [],
                  s,
                  kBobId,
                  () {},
                  livePeer: kBobId,
                  localSession: ChatLiveSession.of(s),
                ),
              ),
        scene: sc,
        theme: Brightness.dark,
      );
      await tester.pumpAndSettle();
      if (mode == 'inactive') {
        final dynamic m = tester.state(find.byType(LiveContactsMap));
        await tester.tap(find.bySemanticsLabel(t('atlasZoomIn')));
        await tester.pumpAndSettle();
        final camera = m.manual;
        expect(camera, isNotNull);
        expect(m.selected, kBobId);
        expect(m.focused, isTrue);
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.inactive,
        );
        await tester.pump();
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        );
        await tester.pump();
        expect(m.manual, same(camera));
        expect(m.selected, kBobId);
        expect(m.focused, isTrue);
        await tester.tap(find.byKey(const ValueKey('live-atlas-location')));
        await tester.pumpAndSettle();
        await tester.tap(find.text(t('mapRoute')));
        await tester.pumpAndSettle();
        expect(m.consent, isTrue);
        final target = livePins(
          s,
          s.chats,
          null,
        ).firstWhere((pin) => pin.from == kBobId);
        s.livePositions.receive(kBobId, 'bob', {'ts': ts, 'stop': true}, ts);
        // User confirms after withdrawal but before Flutter rebuilds the sheet.
        await m.directions(m.own, target);
        expect(m.consent, isFalse);
        expect(m.fetching, isFalse);
        expect(m.from, isNull);
        await tester.pump();
        await tester.pump();
        expect(m.selected, isNull);
        expect(m.manual, isNull);
        expect(find.bySemanticsLabel(t('openMap')), findsNothing);
      } else {
        if (map) {
          await tester.tap(find.byKey(const ValueKey('live-atlas-location')));
          await tester.pumpAndSettle();
        }
        if (mode == 'stop') {
          session.stop();
          await tester.pumpAndSettle();
          expect(gps, 0);
          expect(find.byKey(const ValueKey('live-atlas-location')), findsOneWidget);
          await tester.tap(find.byKey(const ValueKey('live-atlas-location')));
          await tester.pumpAndSettle();
          expect(gps, 1);
          expect(ChatLiveSession.of(s), isNull);
        }
        for (int i = 0; i < 24; i++) {
          await tester.pump(const Duration(seconds: 1));
        }
        expect(gps, greaterThan(2));
        if (map) {
          expect(find.byKey(const ValueKey('my-live-dot')), findsOneWidget);
        }
        expect(find.text(t('gpsTimeout')), findsNothing);
      }
      await tester.pumpWidget(const SizedBox.shrink());
      session.dispose();
      await tester.pump();
    });
  }
  testWidgets('Android clock offset preserves sample age and ordering', (
    tester,
  ) async {
    var ticks = 0;
    final pins = LivePositions(() {}, elapsedMs: () => ticks);
    const now = 100000;
    for (final offset in [0, 3000, 3001, 5000, -25000]) {
      void sample(int age) => pins.receive(
        'a',
        'i',
        {'ts': now + offset - age, 'lat': 44, 'lon': 26, 'accuracy': 4},
        now,
        clockOffset: offset,
      );
      ticks = 0;
      sample(30000);
      expect(pins.get('a', 'i', now), isNull);
      sample(1500);
      sample(2000);
      expect(pins.get('a', 'i', now)?.timestamp, now - 1500);
      ticks = 28499;
      expect(pins.get('a', 'i', now + 28499), isNotNull);
      ticks = 28500;
      expect(pins.get('a', 'i', now + 28500), isNull);
      pins.clear();
    }
  });
  testWidgets('delayed send', (tester) async {
    final platform = tester.binding.defaultBinaryMessenger;
    int now = 0;
    platform.setMockMethodCallHandler(
      channel,
      (c) async => c.method == 'liveFix' ? [45.0, 27, 6] : true,
    );
    final received = <int>[];
    final pins = LivePositions(() {});
    final session = ChatLiveSession(
      state: scene('chat-messages').state,
      peer: kBobId,
      allowed: () => true,
      publish: (p, v) async {
        if (p == null) return true;
        final ts = now;
        await Future<void>.delayed(const Duration(seconds: 13));
        if (v()) {
          received.add(ts);
          pins.receive('a', 'i', {
            'ts': ts,
            'lat': 45,
            'lon': 27,
            'accuracy': 6,
          }, now);
        }
        return true;
      },
      failed: fail,
      now: () => now,
    );
    session.start(0);
    await tester.pump();
    int expired = 0;
    for (var i = 1; i <= 70; i++) {
      now += 1000;
      await tester.pump(const Duration(seconds: 1));
      if (received.isNotEmpty && pins.get('a', 'i', now) == null) expired++;
    }
    expect(received.length, greaterThanOrEqualTo(5));
    expect(expired, 0);
    expect(session.active, isTrue);
    pins.clear();
    session.dispose();
    await tester.pump(const Duration(seconds: 15));
    platform.setMockMethodCallHandler(channel, null);
  });
  testWidgets(
    'local movement updates during a pending send without claiming delivery',
    (tester) async {
      final platform = tester.binding.defaultBinaryMessenger;
      var now = 0;
      platform.setMockMethodCallHandler(
        channel,
        (call) async => call.method == 'liveFix'
            ? [now < 5000 ? 45.0 : 45.01, 27, 4]
            : true,
      );
      addTearDown(() => platform.setMockMethodCallHandler(channel, null));
      final session = ChatLiveSession(
        state: scene('chat-messages').state,
        peer: kBobId,
        allowed: () => true,
        now: () => now,
        failed: fail,
        publish: (point, valid) async {
          if (point == null || now == 0) return true;
          await Future<void>.delayed(const Duration(seconds: 3));
          return valid();
        },
      );
      double? displayed;
      session.addListener(() => displayed = session.latest?.lat);
      session.start(0);
      await tester.pump();
      expect(session.sharedPoint?.lat, 45);
      now = 5000;
      await tester.pump(const Duration(seconds: 5));
      now = 5300;
      await tester.pump(const Duration(milliseconds: 300));
      expect(displayed, 45.01);
      expect(session.sharedPoint?.lat, 45);
      now = 8000;
      await tester.pump(const Duration(milliseconds: 2700));
      expect(session.sharedPoint?.lat, 45.01);
      session.stop();
      await tester.pump();
      expect(session.sharedPoint, isNull);
      session.dispose();
    },
  );

  testWidgets(
    'switching chats resets the camera and invalidates the previous destination',
    (tester) async {
      final sc = scene('chat-messages'), state = sc.state;
      state.contact(kBobId)!['ik'] = 'bob';
      state.contacts['ana'] = {'id': 'ana', 'ik': 'ana', 'name': 'Ana'};
      state.chats = [
        ...state.chats,
        Chat(state.map({'id': 'ana', 'type': 'direct', 'name': 'Ana'})),
      ];
      for (final id in [kBobId, 'ana']) {
        state.livePositions.receive(id, id == kBobId ? 'bob' : 'ana', {
          'ts': sc.nowMs,
          'lat': 45.0,
          'lon': 27.0,
          'accuracy': 7,
        }, sc.nowMs);
      }
      addTearDown(state.livePositions.clear);
      final target = ValueNotifier(kBobId);
      addTearDown(target.dispose);
      await pumpScreen(
        tester,
        ValueListenableBuilder<String>(
          valueListenable: target,
          builder: (_, id, _) =>
              LiveContactsMap(state: state, visible: true, initialPeer: id),
        ),
        scene: sc,
        theme: Brightness.dark,
      );
      await tester.pumpAndSettle();
      final dynamic map = tester.state(find.byType(LiveContactsMap));
      await tester.tap(find.bySemanticsLabel(t('atlasZoomIn')));
      await tester.pumpAndSettle();
      expect(map.manual, isNotNull);
      target.value = 'ana';
      await tester.pumpAndSettle();
      expect(map.selected, 'ana');
      expect(map.manual, isNull);
      expect(map.selectedIdentity, 'ana');
      expect(map.consent, isFalse);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
}
