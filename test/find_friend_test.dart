import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:material_ui/material_ui.dart';
import 'package:ripplo/core/app_state.dart';
import 'package:ripplo/navigation_stack.dart';
import 'package:ripplo/translations.dart';
import 'package:ripplo/ui/components/animated_symbol.dart';
import 'package:ripplo/ui/components/chat_tools.dart';
import 'package:ripplo/ui/components/friend_dial.dart';
import 'package:ripplo/ui/components/portraits.dart';
import 'package:ripplo/ui/shared_widgets.dart';
import 'package:ripplo/ui/views/find_friend_view.dart';
import 'package:ripplo/util/byte_encoding.dart' show unb64;
import 'package:ripplo/ui/components/share_sheet.dart';
import 'package:ripplo/ui/ui_request_state.dart';
import 'package:ripplo/services/incoming_share_check.dart';
import 'package:ripplo/mesh/dev/desktop_loopback_mesh.dart';
import 'support/fixtures.dart';
import 'support/pump_screen.dart';
import 'views/people_view_golden_test.dart' show peopleScreen;

class _ShareMesh extends DevMesh {
  _ShareMesh() : super.memory(DevHub());
  @override
  Future<Map<String, Object?>?> takeShare() async => {
    'kind': 'text',
    'text': 'Privește https://vm.tiktok.com/ABC123456/',
  };
}

void main() {
  testWidgets('Android share offers TikTok locally and cancel sends nothing', (
    tester,
  ) async {
    final sc = scene('chats-list');
    final before = sc.state.msgs(kBobId)!.length;
    await pumpScreen(
      tester,
      ShareSheet(state: sc.state),
      theme: Brightness.dark,
      scene: sc,
    );
    await checkShare(_ShareMesh(), ui);
    await tester.pumpAndSettle();
    expect(find.text('TikTok'), findsOneWidget);
    expect(find.text('Bob'), findsOneWidget);
    await tester.tap(find.text(t('cancel')));
    await tester.pumpAndSettle();
    expect(ui.share, isNull);
    expect(sc.state.msgs(kBobId)!.length, before);
  });

  setUpAll(setUpGoldens);
  testWidgets('greeting moves briefly, then settles on the original pose', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(home: Center(child: CharacterAvatar(0, size: 64))),
    );
    // Advance the delayed greeting and give the ticker a frame at t=0.
    await tester.pump(const Duration(milliseconds: 1));
    await tester.pump(const Duration(milliseconds: 16));
    double phase() =>
        (tester
                    .widget<CustomPaint>(
                      find.descendant(
                        of: find.byType(CharacterAvatar),
                        matching: find.byType(CustomPaint),
                      ),
                    )
                    .painter!
                as Portrait)
            .phase;
    await tester.pump(const Duration(milliseconds: 500));
    expect(phase(), inExclusiveRange(0.0, 1.0));
    await tester.pump(const Duration(seconds: 1));
    expect(phase(), 1);
    expect(tester.hasRunningAnimations, isFalse);
  });
  test('needle follows the shortest turn, including across north', () {
    expect(relativeTurn(359, 1), 2);
    expect(relativeTurn(1, 359), -2);
    expect(relativeTurn(90, 0), -90);
    expect(relativeTurn(270, 0), 90);
    expect(relativeTurn(725, 5), 0);
  });
  const channel = MethodChannel('messenger/chat_location');
  testWidgets('live radar follows the same peer until stop', (tester) async {
    final sc = scene('chat-messages');
    sc.state.contact(kBobId)!['ik'] = 'key';
    final ts = sc.nowMs;
    void fix(int dt, double? lat) =>
        sc.state.livePositions.receive(kBobId, 'key', {
          'ts': ts + dt,
          if (lat == null) 'stop': true,
          'lat': lat,
          'lon': 26,
          'accuracy': 3,
        }, ts);
    fix(0, 44.001);
    String? streamId;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
      c,
    ) async {
      if (c.method == 'radarStart') {
        streamId = (c.arguments as Map)['token'] as String;
      }
      if (c.method == 'current') return [44, 26, 4];
      return true;
    });
    await pumpScreen(
      tester,
      peopleScreen(sc),
      theme: Brightness.dark,
      scene: sc,
    );
    await tester.tap(find.byKey(const ValueKey('people.radar')));
    await tester.pumpAndSettle();
    expect(find.text('${t("livePeople")} · 1'), findsOneWidget);
    expect(find.text('Start compass'), findsNothing);
    expect(find.text('Share live · 15 min'), findsNothing);
    await tester.pumpAndSettle();
    Finder distance(int meters) =>
        find.text(t('friendDistance', {'distance': '$meters m'}));
    expect(distance(111), findsOneWidget);
    expect(streamId, isNotNull);
    for (final lat in [44.0005, 44.0]) {
      await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
        'messenger/radar_gps',
        const StandardMethodCodec().encodeMethodCall(
          MethodCall('position', [streamId, lat, 26.0, 4.0]),
        ),
        (_) {},
      );
      await tester.pumpAndSettle();
      expect(distance(lat == 44.0 ? 111 : 56), findsOneWidget);
    }
    fix(1000, 44.002);
    await tester.pumpAndSettle();
    expect(distance(222), findsOneWidget);
    fix(2000, null);
    await tester.pumpAndSettle();
    expect(distance(222), findsNothing);
    expect(tester.widget<FriendDial>(find.byType(FriendDial)).pins, isEmpty);
    await tester.tap(find.byKey(const ValueKey('people.back')));
    await tester.pumpAndSettle();
    sc.state.livePositions.clear();
  });

  testWidgets(
    'a live fix supersedes the old pin without restoring it on stop',
    (tester) async {
      final sc = scene('chat-messages');
      final state = sc.state;
      state.contact(kBobId)!['ik'] = 'test';
      final message = state.msgs(kBobId)!.first;
      message['from'] = kBobId;
      message.remove('att');
      message.text = 'geo:44.001,26';
      message['ts'] = sc.nowMs - 60000;
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        channel,
        (c) async => c.method == 'current' ? [44, 26, 4] : true,
      );
      await pumpScreen(
        tester,
        peopleScreen(sc),
        scene: sc,
        theme: Brightness.dark,
      );
      await tester.tap(find.byKey(const ValueKey('people.radar')));
      await tester.pumpAndSettle();
      Finder distance(int meters) =>
          find.text(t('friendDistance', {'distance': '$meters m'}));
      expect(distance(111), findsOneWidget);
      state.livePositions.receive(kBobId, 'test', {
        'ts': sc.nowMs,
        'lat': 44.002,
        'lon': 26,
        'accuracy': 3,
      }, sc.nowMs);
      await tester.pumpAndSettle();
      expect(distance(222), findsOneWidget);
      state.livePositions.receive(kBobId, 'test', {
        'ts': sc.nowMs + 1,
        'stop': true,
      }, sc.nowMs);
      await tester.pumpAndSettle();
      expect(distance(111), findsNothing);
      expect(distance(222), findsNothing);
      expect(find.text(t('friendPointGone')), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
      state.livePositions.clear();
    },
  );

  testWidgets('radar resumes after GPS is enabled in settings', (tester) async {
    final sc = scene('chat-messages');
    var attempts = 0;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
      c,
    ) async {
      if (c.method != 'current') return true;
      if (++attempts == 1) throw PlatformException(code: 'disabled');
      return [44, 26, 4];
    });
    await pumpScreen(
      tester,
      peopleScreen(sc),
      scene: sc,
      theme: Brightness.dark,
    );
    await tester.tap(find.byKey(const ValueKey('people.radar')));
    await tester.pumpAndSettle();
    expect(find.text(t('gpsDisabled')), findsOneWidget);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    await tester.pump(const Duration(seconds: 12));
    expect(attempts, 1);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    expect(attempts, 2);
    expect(find.text(t('gpsDisabled')), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  test('latest coordinate per member stays in its own chat', () {
    final sc = scene('chat-messages');
    final state = sc.state;
    final chat = state.chats.firstWhere((c) => c.id == kBobId);
    final list = state.msgs(kBobId)!..clear();
    void add(
      String from,
      int ts,
      String text, {
      String? chatId,
      bool unsent = false,
    }) {
      list.add(
        Msg(
          state.map({
            'id': 'm$ts',
            'chatId': chatId ?? chat.id,
            'from': from,
            'ts': ts,
            'text': text,
            'unsent': unsent,
          }),
        ),
      );
    }

    add(kBobId, 2, 'geo:46,22');
    add(kBobId, 1, 'geo:45,21');
    add(kBobId, 3, 'geo:47,25', unsent: true);
    add(kCarolId, 4, 'geo:44,23');
    add(kBobId, 5, 'geo:44,27', chatId: kCarolId);
    add('me', 6, 'geo:44,26');
    add(kBobId, 7, 'geo:92,0');
    add(kBobId, 8, 'geo:0,1');
    list.last['att'] = {'kind': 'image'};
    final points = sharedPins(state, chat);
    expect(points.map((p) => p.time), [6, 2]);
    expect(points.last.point.lat, 46);
    expect(RipploRouter.order, ['/', '/calls', '/people', '/settings']);
  });

  testWidgets(
    'radar never shares, GPS starts on opening radar and stops when leaving People',
    (tester) async {
      final sc = scene('chat-messages');
      final list = sc.state.msgs(kBobId)!;
      final count = list.length;
      final msg = list.first;
      msg['from'] = kBobId;
      msg.remove('att');
      msg.text = 'geo:44.001,26';
      final calls = <String>[];
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(channel, (c) async {
        calls.add(c.method);
        if (c.method == 'current') return [44, 26, 4];
        return true;
      });
      await pumpScreen(
        tester,
        peopleScreen(sc),
        theme: Brightness.dark,
        scene: sc,
      );
      expect(find.byType(TextField), findsNothing);
      await tester.tap(find.byKey(const ValueKey('people.radar')));
      await tester.pumpAndSettle();
      expect(find.text('Start compass'), findsNothing);
      expect(find.text('Share live · 15 min'), findsNothing);
      await tester.pumpAndSettle();
      expect(
        find.text(t('friendDistance', {'distance': '111 m'})),
        findsOneWidget,
      );
      expect(find.text(t('northFixed')), findsOneWidget);
      expect(calls, ['startCompass', 'current', 'startCompass', 'radarStart']);
      expect(find.text(t('compass')), findsNothing);
      expect(tester.widget<FriendDial>(find.byType(FriendDial)).radar, isTrue);
      await tester.pump(const Duration(seconds: 5));
      expect(calls, ['startCompass', 'current', 'startCompass', 'radarStart']);
      await tester.tap(find.byKey(const ValueKey('people.back')));
      await tester.pumpAndSettle();
      expect(calls.last, 'stopCompass');
      await tester.pump(const Duration(seconds: 33));
      expect(calls, contains('radarStop'));
      expect(calls.length, 6);
      expect(list.length, count);
    },
  );

  testWidgets('compass hides an uncertain fix and expires a stalled refresh', (
    tester,
  ) async {
    final sc = scene('chat-messages');
    final msg = sc.state.msgs(kBobId)!.first;
    msg['from'] = kBobId;
    msg.remove('att');
    msg.text = 'geo:44.001,26';
    var count = 0;
    final lateFix = Completer<List<num>>();
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
      call,
    ) async {
      if (call.method != 'current') return true;
      return ++count == 1 ? [44, 26, 7] : lateFix.future;
    });
    await pumpScreen(
      tester,
      peopleScreen(sc),
      theme: Brightness.dark,
      scene: sc,
    );
    await tester.tap(find.byKey(const ValueKey('people.radar')));
    await tester.pumpAndSettle();
    expect(find.text('Start compass'), findsNothing);
    expect(find.text('Share live · 15 min'), findsNothing);
    await tester.pumpAndSettle();
    FriendDial dial() => tester.widget<FriendDial>(find.byType(FriendDial));
    expect(dial().pins, isNotEmpty);
    await tester.pump(const Duration(seconds: 16));
    expect(dial().pins, isEmpty);
    expect(find.text(t('gpsWaiting')), findsOneWidget);
    lateFix.complete([44.00098, 26, 10]);
    await tester.pumpAndSettle();
    expect(find.text(t('friendRange')), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
    'denied permission and delayed GPS cannot resurrect hidden sensor',
    (tester) async {
      final sc = scene('chat-messages');
      final calls = <String>[];
      final pending = Completer<List<int>>();
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
        c,
      ) async {
        calls.add(c.method);
        if (c.method == 'startCompass') expect(c.arguments, isNull);
        if (c.method == 'current' &&
            calls.where((c) => c == 'current').length == 1) {
          throw PlatformException(code: 'permission');
        }
        if (c.method == 'current') return pending.future;
        return null;
      });
      await pumpScreen(
        tester,
        peopleScreen(sc),
        theme: Brightness.light,
        scene: sc,
      );
      await tester.tap(find.byKey(const ValueKey('people.radar')));
      await tester.pumpAndSettle();
      expect(find.text('Start compass'), findsNothing);
      expect(find.text('Share live · 15 min'), findsNothing);
      await tester.pumpAndSettle();
      expect(find.text(t('gpsPermission')), findsOneWidget);
      await tester.tap(find.text(t('retry')));
      await tester.pump();
      await tester.pumpWidget(const SizedBox());
      pending.complete([44, 26, 3]);
      await tester.pump();
      expect(calls.where((call) => call == 'startCompass'), hasLength(2));
      expect(calls, contains('cancel'));
      expect(calls.last, 'stopCompass');
    },
  );

  testWidgets(
    'a withdrawn point never redirects the compass to a different person or an older point',
    (tester) async {
      final sc = scene('chat-group');
      final state = sc.state;
      final group = state.chats.firstWhere((c) => c.id == kGroupId);
      state.messages[kGroupId] = state.list<Msg>([
        for (final (i, from) in [kCarolId, kBobId, kCarolId].indexed)
          {
            'chatId': kGroupId,
            'id': 'p$i',
            'ts': sc.nowMs + i,
            'from': from,
            'text': 'geo:44.00${i + 1},26',
          },
      ]);
      final calls = <String>[];
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
        c,
      ) async {
        calls.add(c.method);
        return c.method == 'current' ? [44, 26, 3] : true;
      });
      await pumpScreen(
        tester,
        peopleScreen(sc),
        scene: sc,
        theme: Brightness.dark,
      );
      await tester.tap(find.byKey(const ValueKey('people.radar')));
      await tester.pumpAndSettle();
      expect(find.text('Start compass'), findsNothing);
      expect(find.text('Share live · 15 min'), findsNothing);
      await tester.pumpAndSettle();
      FriendDial dial() => tester.widget<FriendDial>(find.byType(FriendDial));
      expect(dial().pins.length, 2);
      dial().onPin(kCarolId);
      await tester.pumpAndSettle();
      expect(dial().selected, kCarolId);
      final list = state.msgs(group.id)!;
      list.last.unsent = true;
      await tester.pumpAndSettle();
      expect(dial().selected, isNull);
      expect(find.text(t('friendPointGone')), findsOneWidget);
      list.removeAt(0);
      await tester.pumpAndSettle();
      expect(dial().selected, isNull);
      expect(find.text(t('friendPointGone')), findsOneWidget);
      list.add(
        Msg(
          state.map({
            'chatId': group.id,
            'id': 'new',
            'from': kCarolId,
            'ts': sc.nowMs + 5,
            'text': 'geo:44.002,26',
          }),
        ),
      );
      await tester.pumpAndSettle();
      expect(dial().selected, kCarolId);
      expect(find.text(t('friendPointGone')), findsNothing);
      list.add(
        Msg(
          state.map({
            'chatId': group.id,
            'id': 'later',
            'from': kCarolId,
            'ts': sc.nowMs + 6,
            'text': 'geo:44.004,26',
          }),
        ),
      );
      await tester.pumpAndSettle();
      expect(dial().selected, kCarolId);
      list.last.unsent = true;
      await tester.pumpAndSettle();
      expect(dial().selected, isNull);
      group['archived'] = true;
      await tester.pumpAndSettle();
      expect(calls.last, 'stopCompass');
      await tester.pump(const Duration(seconds: 35));
      expect(calls.where((e) => e == 'current'), hasLength(1));
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'switching from a pending GPS fix to Bluetooth never restarts GPS',
    (tester) async {
      final sc = scene('chat-messages');
      final pending = Completer<List<num>>();
      final calls = <String>[];
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
        c,
      ) async {
        calls.add(c.method);
        if (c.method == 'current') return pending.future;
        if (c.method == 'startCompass') expect(c.arguments, isNull);
        return true;
      });
      await pumpScreen(
        tester,
        peopleScreen(sc),
        scene: sc,
        theme: Brightness.dark,
      );
      await tester.tap(find.byKey(const ValueKey('people.radar')));
      await tester.pumpAndSettle();
      expect(find.text('Start compass'), findsNothing);
      expect(find.text('Share live · 15 min'), findsNothing);
      await tester.pump();
      await tester.tap(find.text('Bluetooth'));
      await tester.pumpAndSettle();
      pending.complete([44, 26, 4]);
      await tester.pump(const Duration(seconds: 31));
      await tester.pumpAndSettle();
      expect(calls, [
        'startCompass',
        'current',
        'cancel',
        'stopCompass',
        'startCompass',
      ]);
      expect(
        tester.widget<FriendDial>(find.byType(FriendDial)).magnetic,
        isTrue,
      );
      await tester.pumpWidget(const SizedBox());
      expect(calls.last, 'stopCompass');
    },
  );

  testWidgets(
    'emoji picker swipes, inserts at selection and remembers recent',
    (tester) async {
      final controller = TextEditingController(text: 'Hi XX!');
      addTearDown(controller.dispose);
      controller.selection = const TextSelection(
        baseOffset: 3,
        extentOffset: 5,
      );
      int closed = 0;
      await pumpScreen(
        tester,
        EmojiSheet(controller, () => closed++),
        theme: Brightness.dark,
      );
      await tester.pumpAndSettle();
      expect(find.text(t('emojiFaces')), findsOneWidget);
      await tester.fling(
        find.byType(EmojiMotion).first,
        const Offset(-180, 0),
        900,
      );
      await tester.pumpAndSettle();
      expect(find.text(t('emojiLove')), findsOneWidget);
      await tester.tap(find.byType(EmojiMotion).first);
      await tester.pump();
      expect(controller.text, 'Hi ❤️!');
      expect(closed, 1);
      await tester.tap(find.bySemanticsLabel(t('emojiRecent')));
      await tester.pumpAndSettle();
      expect(find.byType(EmojiMotion), findsOneWidget);
    },
  );

  testWidgets(
    'portraits use bounded IDs, retain JPEG fallback, respect reduced motion',
    (tester) async {
      final photo = await tester.runAsync(() => const Portrait(26).avatar());
      expect(isAvatar(photo), isTrue);
      final bytes = unb64(photo!);
      expect(img.decodeJpg(bytes)?.width, 160);
      expect(Portrait.character(bytes), 26);
      expect(Portrait.character([...bytes]..[12] = 48), isNull);
      expect(Portrait.character([...bytes]..[3] = 0xe0), isNull);
      await pumpScreen(
        tester,
        Center(child: Avatar(photo: photo)),
        theme: Brightness.dark,
      );
      expect(find.byType(CharacterAvatar), findsOneWidget);
      expect(tester.hasRunningAnimations, isFalse);
    },
  );
}
