import 'dart:async';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ripplo/core/app_state.dart';
import 'package:ripplo/translations.dart';
import 'package:ripplo/services/app_lock.dart';
import 'package:ripplo/ui/views/nearby_people_view.dart';
import 'package:ripplo/mesh/dev/desktop_loopback_mesh.dart';
import 'package:ripplo/ui/components/animated_symbol.dart';
import 'package:ripplo/ui/components/bluetooth_radar.dart';
import 'package:ripplo/ui/components/chat_tools.dart';
import 'package:ripplo/ui/components/friend_dial.dart';
import 'package:ripplo/ui/components/location_sensors.dart';
import 'package:ripplo/ui/components/message_receipt.dart';
import 'package:ripplo/ui/components/radar.dart';
import 'package:ripplo/ui/views/conversation_view.dart';
import 'support/fixtures.dart';
import 'support/pump_screen.dart';
import 'views/people_view_golden_test.dart' show peopleScreen;

const proximity = MethodChannel('messenger/proximity');
const gps = MethodChannel('messenger/chat_location');

void nearbyScene(Scene sc) {
  final s = sc.state;
  s.neighbors = s.list<Neighbor>([
    for (final (node, id, medium) in [
      ('one', kBobId, 'ble'),
      ('two', kCarolId, 'l2cap'),
    ])
      {
        'node': node,
        'medium': medium,
        'card': {'id': id, 'name': s.contact(id)?.name ?? 'Contact'},
      },
  ]);
}

void symbolScene(Scene sc) {
  final s = sc.state;
  final id = sc.id!;
  s.messages[id] = s.list<Msg>([
    for (final (i, symbol) in ['😡', '😎'].indexed)
      {
        'chatId': id,
        'id': 'symbol-$i',
        'from': i == 0 ? id : 'me',
        'text': symbol,
        'status': i == 0 ? 'received' : 'delivered',
        'readByPeer': i == 1,
        'ts': sc.nowMs - (2 - i) * 60000,
        'total': 1,
        'delivered': 1,
        'read': i,
      },
  ]);
}

void groupSymbols(Scene sc) {
  symbolScene(sc);
  final s = sc.state;
  s.contact(kBobId)!.name = 'Mara Alexandra Ionescu';
  s.msgs(sc.id!)!.first['from'] = kBobId;
}

class _TestLock extends AppLock {
  _TestLock(RipploState state)
    : super(
        mesh: DevMesh.memory(DevHub()),
        state: state,
        saveSettings: (_) async {},
      );
  bool _isLocked = false;
  @override
  bool get locked => _isLocked;
  void setLocked(bool value) {
    _isLocked = value;
    notifyListeners();
  }
}

void main() {
  setUpAll(setUpGoldens);
  test(
    'range rejects stale and invalid signal and smooths isolated spikes',
    () {
      final r = SignalRange();
      void sample(int db, [int age = 150]) => r.add({'rssi': db, 'age': age});
      sample(-59);
      expect(r.meters, 1);
      sample(-58);
      sample(-99);
      expect(r.meters, 1);
      sample(-81, 4900);
      expect(r.meters, isNull);
      sample(-81);
      expect(r.meters, 10);
      for (final db in [127, 0, -127, 3]) {
        sample(db);
        expect(r.meters, isNull);
      }
    },
  );

  test(
    'a lone spike does not distort the first pair and movement settles in two reads',
    () {
      final r = SignalRange();
      void feed(int db) => r.add({'age': 100, 'rssi': db});
      feed(-59);
      feed(-103);
      expect(r.meters, 1);
      for (var i = 0; i < 5; i++) {
        feed(-59);
      }
      feed(-81);
      expect(r.meters, 1);
      feed(-81);
      expect(r.meters, 10);
    },
  );

  test(
    'per-peer calibration uses five distinct new samples and ignores one spike',
    () {
      var now = 0;
      final r = SignalRange(nowMs: () => now);
      void feed(int i, int db, {int age = 1200}) {
        now += 1100;
        r.add({'rssi': db, 'age': age, 'sample': i});
      }

      feed(1, -70);
      expect(r.meters, closeTo(3.162, 0.01));
      r.beginCalibration();
      feed(2, -70); // requested before calibration
      expect(r.progress, 0);
      feed(3, -69);
      feed(3, -69);
      expect(r.progress, 1);
      feed(4, -71);
      feed(5, -106);
      feed(6, -70);
      expect(r.calibrating, isTrue);
      feed(7, -70);
      expect(r.calibrated, isTrue);
      expect(r.calibrating, isFalse);
      feed(8, -70);
      expect(r.meters, 1);
      final other = SignalRange()..add({'age': 1100, 'rssi': -70});
      expect(other.meters, closeTo(3.162, 0.01));
      r.resetCalibration();
      expect(r.meters, other.meters);
      r.beginCalibration();
      for (var i = 9; i < 15; i++) {
        feed(i, -70);
      }
      expect(r.calibrated, isTrue);
      r.clear();
      feed(15, -70);
      expect(r.calibrated, isFalse);
      expect(r.meters, other.meters);
    },
  );

  test(
    'unstable and implausible calibration leave the default estimate intact',
    () {
      var now = 0;
      final r = SignalRange(nowMs: () => now);
      void feed(int db) {
        now += 1100;
        r.add({'rssi': db, 'age': 450, 'sample': now});
      }

      feed(-59);
      for (final levels in [
        [-70, -90, -49, -66, -44],
        List.filled(5, -104),
        List.filled(5, -14),
      ]) {
        r.beginCalibration();
        for (final level in levels) {
          feed(level);
        }
        expect(r.calibrating, isFalse);
        expect(r.unstable, isTrue);
        expect(r.calibrated, isFalse);
      }
      now += 5000;
      feed(-59);
      expect(r.meters, 1);
    },
  );

  testWidgets('a frozen compass returns to north-up and discards late events', (
    tester,
  ) async {
    final platform = tester.binding.defaultBinaryMessenger;
    platform.setMockMethodCallHandler(gps, (_) async => true);
    Future<void> send(double heading) => platform.handlePlatformMessage(
      'messenger/chat_location',
      const StandardMethodCodec().encodeMethodCall(
        MethodCall('heading', heading),
      ),
      (_) {},
    );
    final compass = LocalCompass()..start();
    await send(359);
    await tester.pump(const Duration(milliseconds: 1500));
    await send(361);
    await tester.pump(const Duration(seconds: 1));
    expect(compass.value, 1);
    await tester.pump(const Duration(seconds: 1));
    expect(compass.value, isNull);
    await send(double.nan);
    expect(compass.value, isNull);
    await send(7);
    compass.stop();
    expect(compass.value, isNull);
    compass.dispose();
  });

  testWidgets(
    'GPS without a usable accuracy is never interpreted as a one-metre fix',
    (tester) async {
      for (final radius in <num?>[null, 0, -4, double.nan]) {
        tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          gps,
          (_) async => [44, 26, radius],
        );
        expect((await GpsRequest().read())?.point, isNull);
      }
    },
  );

  testWidgets(
    'only a selected peer can calibrate and returning to automatic cancels it',
    (tester) async {
      final sc = scene('chats-list');
      nearbyScene(sc);
      final platform = tester.binding.defaultBinaryMessenger;
      platform.setMockMethodCallHandler(gps, (call) async {
        expect(call.method, isNot('current'));
        return true;
      });
      var serial = 0;
      platform.setMockMethodCallHandler(proximity, (call) async {
        if (call.method != 'sample') return null;
        return {
          'one': {'rssi': -59, 'age': 100, 'sample': ++serial},
          'two': {'rssi': -81, 'age': 100, 'sample': ++serial},
        };
      });
      await pumpScreen(
        tester,
        peopleScreen(sc),
        scene: sc,
        theme: Brightness.dark,
      );
      await tester.tap(find.byKey(const ValueKey('people.radar')));
      await tester.pumpAndSettle();
      expect(find.text(t('btCalibrate')), findsNothing);
      await tester.tap(find.text(t('friendDistance', {'distance': '10 m'})));
      await tester.pumpAndSettle();
      final adjust = find.text(t('btAdjust'));
      await tester.ensureVisible(adjust);
      await tester.tap(adjust);
      await tester.pumpAndSettle();
      final btn = find.text(t('btCalibrate'));
      await tester.ensureVisible(btn);
      await tester.tap(btn);
      await tester.pumpAndSettle();
      expect(
        find.text(t('btSampling', {'count': 0, 'total': 5, 'metres': 2})),
        findsOneWidget,
      );
      expect(find.text(t('btCalibrating')), findsOneWidget);
      expect(
        tester.widget<FriendDial>(find.byType(FriendDial)).proximity,
        isNull,
      );
      await tester.tap(find.text(t('btAuto')));
      await tester.pumpAndSettle();
      expect(find.text(t('btPosition')), findsNothing);
      await tester.ensureVisible(
        find.text(t('friendDistance', {'distance': '10 m'})),
      );
      await tester.tap(find.text(t('friendDistance', {'distance': '10 m'})));
      await tester.pumpAndSettle();
      expect(adjust, findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    },
  );

  test(
    'a simulated 11 dB offset is corrected across distances after calibration',
    () {
      var now = 0;
      final r = SignalRange(nowMs: () => now);
      void feed(int level) {
        now += 1100;
        r.add({'rssi': level, 'age': 1100, 'sample': now});
      }

      feed(-70);
      expect(r.meters, closeTo(3.162, .01));
      r.beginCalibration();
      expect(r.meters, isNull);
      for (final db in [-69, -71, -70, -69, -70]) {
        feed(db);
      }
      expect(r.meters, 1);
      feed(-92);
      expect(r.meters, closeTo(1, .2));
      feed(-92);
      expect(r.meters, closeTo(10, .1));
      r.resetCalibration();
      expect(r.meters, closeTo(31.62, .1));
    },
  );

  test('signal age includes elapsed channel time', () {
    final r = SignalRange();
    r.add({'age': 4100, 'rssi': -59, 'sample': 7}, transitMs: 880);
    expect(r.level, isNull);
    r.add({'age': 1700, 'rssi': -59, 'sample': 8}, transitMs: 280);
    expect(r.meters, 1);
  });

  test('accepts fresh but delayed RSSI readings only once', () {
    final r = SignalRange();
    void sample(int i, int db) => r.add({'rssi': db, 'age': 1810, 'sample': i});
    sample(1, -59);
    sample(2, -59);
    for (var n = 0; n < 6; n++) {
      sample(3, -81);
    }
    expect(r.level, -59);
    sample(4, -81);
    sample(5, -81);
    expect(r.level, -81);
    r.add(null);
    expect(r.level, isNull);
  });

  testWidgets('radar and compass animate only while visible', (tester) async {
    final heading = ValueNotifier<double?>(20);
    addTearDown(heading.dispose);
    final active = ValueNotifier<bool>(true);
    addTearDown(active.dispose);
    for (final radar in [true, false]) {
      active.value = true;
      await pumpScreen(
        tester,
        ValueListenableBuilder<bool>(
          valueListenable: active,
          builder: (_, running, _) => FriendDial(
            radar: radar,
            heading: heading,
            pins: const [],
            selected: null,
            onPin: (_) {},
            me: 'M',
            myPhoto: null,
            uncertainty: 0,
            active: running,
          ),
        ),
        theme: Brightness.dark,
      );
      expect(tester.hasRunningAnimations, isFalse);
      tester.platformDispatcher.accessibilityFeaturesTestValue =
          const FakeAccessibilityFeatures(disableAnimations: false);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(tester.hasRunningAnimations, isTrue);
      active.value = false;
      await tester.pumpAndSettle();
      expect(tester.hasRunningAnimations, isFalse);
    }
  });

  testWidgets('stale signal expires even if the next poll stalls', (
    tester,
  ) async {
    var expired = 0;
    final range = SignalRange(onExpire: () => expired++);
    range.add({'age': 4100, 'rssi': -59, 'sample': 47});
    await tester.pump(const Duration(milliseconds: 600));
    expect(range.meters, 1);
    range.add({'age': 4700, 'rssi': -59, 'sample': 47});
    await tester.pump(const Duration(milliseconds: 101));
    expect(expired, 1);
    expect(range.level, isNull);
    range.add({'age': 100, 'rssi': -81, 'sample': 48});
    expect(range.meters, 10);
    range.clear();
    await tester.pump(const Duration(seconds: 5));
    expect(expired, 1);
  });

  test('shortest rotation and bearing across the international date line', () {
    expect(nextHeading(359, 1), 361);
    expect(nextHeading(1, 359), -1);
    final a = ChatPoint.checked(0, 179.999)!;
    final b = ChatPoint.checked(0, -179.999)!;
    expect(direction(a, b).degrees, closeTo(90, 0.01));
    expect(direction(b, a).degrees, closeTo(270, 0.01));
    expect(direction(a, b).meters, closeTo(222.39, 0.1));
    expect(direction(a, a).meters, 0);
  });

  test('only visible Messenger identities are eligible', () {
    final sc = scene('chats-list');
    nearbyScene(sc);
    final s = sc.state;
    expect(visibleBluetoothPeers(s).keys, containsAll(['one', 'two']));
    s.contact(kBobId)!.conflict = true;
    s.neighbors[1]['bridge'] = true;
    expect(visibleBluetoothPeers(s), isEmpty);
    s.neighbors[1]['bridge'] = false;
    s.neighbors[1].remove('card');
    expect(visibleBluetoothPeers(s), isEmpty);
  });

  testWidgets('220 stalled Radar read releases GPS and rejects its late reply', (tester) async {
    final blocked = Completer<List<num>>();
    final methods = <String>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(gps, (call) async {
      methods.add(call.method);
      if (call.method != 'current') return null;
      if (methods.length == 1) return blocked.future;
      return [46.1, 29.3, 4];
    });
    final request = GpsRequest();
    final pending = request.read(radar: true);
    await tester.pump(const Duration(seconds: 46));
    expect((await pending)?.error, 'gpsTimeout');
    final second = request.read();
    blocked.complete([45.1, 26.2, 3]);
    expect((await second)?.point?.lat, 46.1);
    expect(methods, ['current', 'cancel', 'current']);
  });

  testWidgets(
    'a late fix and cancellation never interfere with a newer request',
    (tester) async {
      final first = Completer<List<num>>();
      final second = Completer<List<num>>();
      final calls = <String>[];
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(gps, (
        call,
      ) async {
        calls.add(call.method);
        if (call.method != 'current') return null;
        return calls.length == 1 ? first.future : second.future;
      });
      final a = GpsRequest(), b = GpsRequest();
      final one = a.read();
      expect((await b.read())?.point, isNull);
      b.cancel();
      a.cancel();
      final two = b.read();
      first.complete([45.1, 26.2, 3]);
      expect(await one, isNull);
      a.cancel();
      second.complete([46.1, 29.3, 4]);
      expect((await two)?.point?.lat, 46.1);
      expect(calls, ['current', 'cancel', 'current']);
    },
  );

  testWidgets(
    'radar and magnetic compass range active users without GPS or a fake bearing',
    (tester) async {
      final sc = scene('chats-list');
      nearbyScene(sc);
      final calls = <String>[];
      final platform = tester.binding.defaultBinaryMessenger;
      platform.setMockMethodCallHandler(gps, (c) async {
        calls.add(c.method);
        expect(c.arguments, isNull);
        return true;
      });
      platform.setMockMethodCallHandler(proximity, (c) async {
        calls.add(c.method);
        if (c.method != 'sample') return null;
        expect(c.arguments['nodes'], ['one', 'two']);
        return {
          'one': {'rssi': -59, 'age': 700},
          'two': {'rssi': -81, 'age': 1500},
          'other': {'rssi': -58, 'age': 0},
        };
      });
      await pumpScreen(
        tester,
        peopleScreen(sc),
        scene: sc,
        theme: Brightness.dark,
      );
      await tester.tap(find.byKey(const ValueKey('people.radar')));
      await tester.pumpAndSettle();
      expect(find.textContaining('-59 dBm'), findsOneWidget);
      expect(tester.widget<FriendDial>(find.byType(FriendDial)).pins, isEmpty);
      await tester.tap(find.text(t('friendDistance', {'distance': '10 m'})));
      await tester.pumpAndSettle();
      final dial = tester.widget<FriendDial>(find.byType(FriendDial));
      expect(dial.radar, isTrue);
      expect(dial.magnetic, isTrue);
      expect(dial.proximity, 10);
      await tester.tap(find.byKey(const ValueKey('people.back')));
      await tester.pumpAndSettle();
      final count = calls.length;
      await tester.pump(const Duration(seconds: 10));
      expect(calls, hasLength(count));
      expect(calls, containsAll(['stopCompass', 'stop']));
      expect(calls, isNot(contains('current')));
      expect(tester.takeException(), isNull);
    },
  );

  for (final shared in [true, false]) {
    testWidgets(
      'Bluetooth GPS shortcut uses only that contact’s point · shared $shared',
      (tester) async {
        final sc = scene('chat-messages');
        nearbyScene(sc);
        sc.state.messages[kBobId] = sc.state.list<Msg>([
          if (shared)
            {
              'id': 'peer',
              'chatId': kBobId,
              'from': kBobId,
              'ts': sc.nowMs - 1000,
              'text': 'geo:44.001,26',
            },
          {
            'id': 'myPin',
            'chatId': kBobId,
            'from': 'me',
            'ts': sc.nowMs,
            'text': 'geo:43,25',
          },
        ]);
        final calls = <String>[];
        final platform = tester.binding.defaultBinaryMessenger;
        platform.setMockMethodCallHandler(gps, (c) async {
          calls.add(c.method);
          if (c.method == 'current') return [44, 26, 5];
          return true;
        });
        platform.setMockMethodCallHandler(
          proximity,
          (c) async => c.method != 'sample'
              ? null
              : {
                  'one': {'rssi': -81, 'age': 150},
                },
        );
        await pumpScreen(
          tester,
          peopleScreen(sc),
          scene: sc,
          theme: Brightness.dark,
        );
        await tester.tap(find.byKey(const ValueKey('people.radar')));
        await tester.pumpAndSettle();
        await tester.tap(
          find.text(t('friendDistance', {'distance': '10 m'})).last,
        );
        await tester.pumpAndSettle();
        expect(calls, isNot(contains('current')));
        final button = find.text(t('gpsBearing'));
        await tester.ensureVisible(button);
        await tester.tap(button);
        await tester.pumpAndSettle();
        final dial = tester.widget<FriendDial>(find.byType(FriendDial));
        expect(dial.selected, shared ? kBobId : null);
        expect(calls.where((c) => c == 'current'), hasLength(shared ? 1 : 0));
        if (shared) {
          expect(
            dial.pins.firstWhere((p) => p.id == kBobId).bearing.meters,
            closeTo(111, 1),
          );
        } else {
          expect(find.text(t('friendNeedPoint')), findsOneWidget);
        }
        await tester.pumpWidget(const SizedBox());
      },
    );
  }

  testWidgets(
    'Bluetooth selection follows the person after signal loss and a node change',
    (tester) async {
      final sc = scene('chats-list');
      nearbyScene(sc);
      final platform = tester.binding.defaultBinaryMessenger;
      platform.setMockMethodCallHandler(gps, (_) async => true);
      var signals = {'one': -59, 'two': -81};
      platform.setMockMethodCallHandler(proximity, (call) async {
        if (call.method != 'sample') return null;
        return {
          for (final e in signals.entries) e.key: {'rssi': e.value, 'age': 250},
        };
      });
      await pumpScreen(
        tester,
        peopleScreen(sc),
        scene: sc,
        theme: Brightness.dark,
      );
      await tester.tap(find.byKey(const ValueKey('people.radar')));
      await tester.pumpAndSettle();
      await tester.tap(find.text(t('friendDistance', {'distance': '10 m'})));
      await tester.pumpAndSettle();
      double? distance() =>
          tester.widget<FriendDial>(find.byType(FriendDial)).proximity;
      expect(distance(), 10);
      final peer = sc.state.neighbors[1];
      peer.medium = 'lan';
      signals = {'one': -59};
      await tester.pump(const Duration(seconds: 2));
      await tester.pumpAndSettle();
      expect(distance(), isNull);
      expect(find.text(t('btLost')), findsOneWidget);
      expect(find.textContaining('dBm'), findsNothing);
      peer['node'] = 'three';
      peer['links'] = [
        {'medium': 'lan'},
        {'medium': 'ble'},
      ];
      signals = {'one': -59, 'three': -70};
      await tester.pump(const Duration(seconds: 2));
      await tester.pumpAndSettle();
      expect(distance(), closeTo(3.162, 0.01));
      expect(find.textContaining('-70 dBm'), findsOneWidget);
      expect(find.text(t('btLost')), findsNothing);
      signals = {'one': -59};
      await tester.pump(const Duration(seconds: 2));
      await tester.pumpAndSettle();
      expect(distance(), isNull);
      await tester.tap(find.text(t('btAuto')));
      await tester.pumpAndSettle();
      expect(distance(), 1);
      expect(find.text(t('btLost')), findsNothing);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'lock and resume clear old readings while preserving the explicit Bluetooth choice',
    (tester) async {
      final sc = scene('chats-list');
      nearbyScene(sc);
      final lock = _TestLock(sc.state);
      final platform = tester.binding.defaultBinaryMessenger;
      final calls = <String>[];
      final delayed = Completer<Map<String, Object?>>();
      var polls = 0;
      platform.setMockMethodCallHandler(gps, (c) async {
        calls.add(c.method);
        return true;
      });
      platform.setMockMethodCallHandler(proximity, (c) async {
        calls.add(c.method);
        if (c.method != 'sample') return null;
        polls++;
        if (polls == 2) return delayed.future;
        return {
          'one': {'rssi': -59, 'age': 300},
          'two': {'rssi': polls == 1 ? -81 : -70, 'age': 300},
        };
      });
      await pumpScreen(
        tester,
        PeopleView(state: sc.state, live: false, lock: lock),
        scene: sc,
        theme: Brightness.dark,
      );
      await tester.tap(find.byKey(const ValueKey('people.radar')));
      await tester.pumpAndSettle();
      await tester.tap(find.text(t('friendDistance', {'distance': '10 m'})));
      await tester.pumpAndSettle();
      double? distance() =>
          tester.widget<FriendDial>(find.byType(FriendDial)).proximity;
      expect(distance(), 10);
      await tester.pump(const Duration(seconds: 2));
      expect(polls, 2);
      lock.setLocked(true);
      await tester.pumpAndSettle();
      expect(distance(), isNull);
      expect(calls, containsAll(['stopCompass', 'stop']));
      await tester.pump(const Duration(seconds: 1));
      expect(polls, 2);
      lock.setLocked(false);
      await tester.pumpAndSettle();
      delayed.complete({
        'two': {'rssi': -110, 'age': 10},
      });
      await tester.pumpAndSettle();
      expect(distance(), closeTo(3.162, 0.01));
      for (final s in [
        AppLifecycleState.inactive,
        AppLifecycleState.hidden,
        AppLifecycleState.paused,
        AppLifecycleState.hidden,
        AppLifecycleState.inactive,
        AppLifecycleState.resumed,
      ]) {
        tester.binding.handleAppLifecycleStateChanged(s);
        await tester.pump();
        if (s == AppLifecycleState.paused) {
          // No redraw is guaranteed while Android is paused. Observe the
          // commands sent to the native sensors instead of the previous frame.
          expect(calls.where((m) => m == 'stop'), hasLength(2));
          expect(calls.where((m) => m == 'stopCompass'), hasLength(2));
          final before = polls;
          await tester.pump(const Duration(seconds: 8));
          expect(polls, before);
        }
      }
      await tester.pumpAndSettle();
      expect(distance(), closeTo(3.162, 0.01));
      expect(calls, isNot(contains('current')));
      await tester.pumpWidget(const SizedBox());
      lock.dispose();
    },
  );

  test('single emoji from a keyboard are kept apart from ordinary text', () {
    for (final s in ['🫶🏽', '🇷🇴', '👨‍👩‍👧‍👦', '1️⃣', '😎', '🥲', '❤️']) {
      expect(isChatEmoji(s), isTrue, reason: s);
    }
    for (final s in [
      '1',
      '#',
      '*',
      'A',
      '👋Salut',
      '👍👍',
      '',
      '1️',
      '©',
      '⌚a',
    ]) {
      expect(isChatEmoji(s), isFalse, reason: s);
    }
    expect(isChatEmoji(null), isFalse);
  });

  testWidgets(
    'group author, large emoji and times fit a narrow screen and action menu',
    (tester) async {
      final sc = scene('chat-group');
      setLocale('ro');
      groupSymbols(sc);
      await pumpScreen(
        tester,
        ChatView(id: sc.id!, state: sc.state, live: false),
        scene: sc,
        theme: Brightness.dark,
      );
      tester.view.physicalSize = const Size(640, 1680);
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      final faces = find.byType(EmojiMotion);
      final messages = sc.state.msgs(sc.id!)!;
      expect(faces, findsNWidgets(2));
      final author = tester.getRect(find.byType(GroupAuthor));
      expect(author.bottom, lessThanOrEqualTo(tester.getRect(faces.first).top));
      for (final (i, m) in messages.indexed) {
        final face = tester.getRect(faces.at(i));
        expect(tester.getSize(faces.at(i)), const Size.square(52));
        expect(
          tester.getRect(find.text(timeLabel(m.ts))).top,
          greaterThan(face.bottom),
        );
      }
      final face = tester.getRect(faces.last);
      expect(
        tester.getRect(find.byType(MessageReceipt)).top,
        greaterThan(face.bottom),
      );
      await tester.longPress(faces.last);
      await tester.pumpAndSettle();
      expect(find.text(t('msgReply')), findsOneWidget);
      final bubbles = find.byWidgetPredicate(
        (w) => w is EmojiMotion && !w.picker,
      );
      expect(bubbles, findsNWidgets(3));
      expect(tester.getSize(bubbles.last), const Size.square(52));
      expect(
        find.byWidgetPredicate((w) => w is EmojiMotion && w.picker),
        findsNWidgets(6),
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('emoji stay square above time and ticks at both text scales', (
    tester,
  ) async {
    final sc = scene('chat-messages');
    setLocale('en');
    symbolScene(sc);
    await pumpScreen(
      tester,
      ChatView(id: sc.id!, state: sc.state, live: false),
      scene: sc,
      theme: Brightness.dark,
    );
    for (final scale in [1.0, 1.7]) {
      tester.platformDispatcher.textScaleFactorTestValue = scale;
      await tester.pumpAndSettle();
      final icons = find.byType(EmojiMotion);
      expect(icons, findsNWidgets(2));
      for (final icon in [icons.first, icons.last]) {
        expect(tester.getSize(icon), const Size.square(52));
      }
      final face = tester.getRect(icons.last);
      final receipt = tester.getRect(find.byType(MessageReceipt));
      expect(
        tester.widget<MessageReceipt>(find.byType(MessageReceipt)).state,
        ReceiptState.read,
      );
      final stamp = timeLabel(sc.state.msgs(sc.id!)!.last.ts);
      expect(stamp, endsWith('AM'));
      final time = tester.getRect(find.text(stamp));
      expect(time.top, greaterThan(face.bottom));
      expect(receipt.top, greaterThan(face.bottom));
      expect(time.right, lessThanOrEqualTo(receipt.left + 0.1));
      expect(tester.takeException(), isNull);
    }
  });
}
