import 'dart:async';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ripplo/core/app_state.dart';
import 'package:ripplo/translations.dart';
import 'package:ripplo/ui/components/animated_symbol.dart';
import 'package:ripplo/ui/components/bluetooth_radar.dart';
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
      await tester.tap(find.text('Radar'));
      await tester.pumpAndSettle();
      expect(find.textContaining('-59 dBm'), findsOneWidget);
      expect(tester.widget<FriendDial>(find.byType(FriendDial)).pins, isEmpty);
      await tester.tap(find.text(t('friendDistance', {'distance': '10 m'})));
      await tester.pumpAndSettle();
      final dial = tester.widget<FriendDial>(find.byType(FriendDial));
      expect(dial.radar, isFalse);
      expect(dial.magnetic, isTrue);
      expect(dial.proximity, 10);
      await tester.tap(find.text(t('friendList')));
      await tester.pumpAndSettle();
      final count = calls.length;
      await tester.pump(const Duration(seconds: 10));
      expect(calls, hasLength(count));
      expect(calls, containsAll(['stopCompass', 'stop']));
      expect(calls, isNot(contains('current')));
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
