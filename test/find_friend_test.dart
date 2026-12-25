import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:material_ui/material_ui.dart';
import 'package:ripplo/core/app_state.dart';
import 'package:ripplo/core/observable_collections.dart';
import 'package:ripplo/core/messenger_core.dart' show Core;
import 'package:ripplo/services/app_lock.dart';
import 'package:ripplo/ui/components/confirm_sheet.dart';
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

class _TestLock extends ChangeNotifier implements AppLock {
  @override
  bool locked = false;
  void change(bool value) {
    locked = value;
    notifyListeners();
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _PositionCore extends Fake implements Core {
  _PositionCore(this.state);
  @override
  final RipploState state;
  final sent = <String>[];
  bool available = true;
  final blocked = Completer<bool>();
  bool blockFirst = false;
  @override
  bool canSharePosition(String id) => id == kBobId;
  @override
  Future<ObsList<Msg>> loadMessages(String chatId) async => state.msgs(chatId)!;
  @override
  Future<bool> sharePosition(
    String id,
    String identity, {
    required bool Function() active,
    required int timestamp,
    ({double lat, double lon, int accuracy})? point,
  }) async {
    if (!active() || id != kBobId || identity != 'test-key') return false;
    if (!available) return false;
    sent.add(point == null ? 'stop' : 'fix');
    if (blockFirst && sent.length == 1) return blocked.future;
    return true;
  }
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
  for (final reason in [
    'restart',
    'lock',
    'background',
    'leave',
    'manual',
    'timeout',
    'no route',
    'cancel',
  ]) {
    testWidgets('sharing requires consent and stops on $reason', (
      tester,
    ) async {
      final sc = scene('chat-messages');
      final state = sc.state;
      state.contact(kBobId)!['ik'] = 'test-key';
      final core = _PositionCore(state);
      final lock = _TestLock();
      final requests = <String>[];
      final lateFix = Completer<List<int>>();
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
        c,
      ) async {
        requests.add(c.method);
        if (c.method != 'current') return true;
        if (reason == 'restart' || core.sent.isEmpty) return [44, 26, 4];
        return lateFix.future;
      });
      await pumpScreen(
        tester,
        Stack(
          children: [
            SingleChildScrollView(
              child: FindFriendView(
                state: state,
                live: true,
                core: core,
                lock: lock,
              ),
            ),
            const ConfirmSheet(),
          ],
        ),
        theme: Brightness.dark,
        scene: sc,
      );
      final share = find.text(t('liveShare'));
      await tester.tap(share);
      await tester.pumpAndSettle();
      expect(ui.confirm, isNotNull);
      expect(requests, isNot(contains('current')));
      if (reason == 'lock') {
        final old = ui.confirm!;
        lock.change(true);
        await tester.pump();
        lock.change(false);
        await tester.pump();
        await old.onOk();
        await tester.pumpAndSettle();
        expect(core.sent, isEmpty);
        expect(ui.confirm, isNull);
        await tester.pumpAndSettle();
        await tester.tap(share);
        await tester.pumpAndSettle();
      }
      if (reason == 'cancel') {
        await tester.tap(find.text(t('cancel')));
        await tester.pumpAndSettle();
        expect(ui.confirm, isNull);
        expect(requests, isNot(contains('current')));
        expect(core.sent, isEmpty);
        await tester.pumpWidget(const SizedBox());
        lock.dispose();
        return;
      }
      core.blockFirst = reason == 'restart';
      core.available = reason != 'no route';
      await tester.tap(share.last);
      await tester.pumpAndSettle();
      if (reason == 'no route') {
        expect(find.text(t('liveUnavailable')), findsOneWidget);
        await tester.pump(const Duration(seconds: 10));
        expect(core.sent, isEmpty);
        expect(requests.where((c) => c == 'current'), hasLength(1));
        expect(requests, contains('stopCompass'));
        await tester.pumpWidget(const SizedBox());
        lock.dispose();
        return;
      }

      if (reason == 'restart') {
        await tester.tap(
          find.text(t('liveStop', {'name': state.contact(kBobId)!.name})),
        );
        await tester.pumpAndSettle();
        await tester.tap(share);
        await tester.pumpAndSettle();
        await tester.tap(share.last);
        await tester.pumpAndSettle();
        for (int i = 0; i < 3; i++) {
          await tester.pump(const Duration(seconds: 5));
          await tester.pumpAndSettle();
        }
        final attempts = core.sent.toList();
        core.blocked.complete(true);
        await tester.pumpWidget(const SizedBox());
        lock.dispose();
        expect(attempts.where((e) => e == 'fix').length, greaterThan(1));
        return;
      }
      expect(core.sent, ['fix']);
      expect(find.text(t('friendLocal')), findsNothing);
      expect(find.text(t('liveActive')), findsOneWidget);
      await tester.pump(const Duration(seconds: 5));
      expect(requests.where((c) => c == 'current'), hasLength(2));
      switch (reason) {
        case 'lock':
          lock.change(true);
        case 'background':
          tester.binding.handleAppLifecycleStateChanged(
            AppLifecycleState.paused,
          );
          await tester.pump();
          tester.binding.handleAppLifecycleStateChanged(
            AppLifecycleState.resumed,
          );
        case 'leave':
          await tester.pumpWidget(const SizedBox());
        case 'manual':
          await tester.tap(
            find.text(t('liveStop', {'name': state.contact(kBobId)!.name})),
          );
        case 'timeout':
          await tester.pump(const Duration(minutes: 15));
      }
      await tester.pump();
      lateFix.complete([45, 27, 4]);
      await tester.pump(const Duration(seconds: 10));
      expect(core.sent, ['fix', 'stop']);
      expect(requests, contains('cancel'));
      expect(requests.where((c) => c == 'current'), hasLength(2));
      await tester.pumpWidget(const SizedBox());
      lock.dispose();
    });
  }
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
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
      c,
    ) async {
      if (c.method == 'current') return [44, 26, 4];
      return true;
    });
    await pumpScreen(
      tester,
      peopleScreen(sc),
      theme: Brightness.dark,
      scene: sc,
    );
    await tester.tap(find.text('Radar'));
    await tester.pumpAndSettle();
    expect(find.text('${t("livePeople")} · 1'), findsOneWidget);
    await tester.tap(find.text(t('friendStart')));
    await tester.pumpAndSettle();
    Finder distance(int meters) =>
        find.text(t('friendDistance', {'distance': '$meters m'}));
    expect(distance(111), findsOneWidget);
    fix(1000, 44.002);
    await tester.pumpAndSettle();
    expect(distance(222), findsOneWidget);
    fix(2000, null);
    await tester.pumpAndSettle();
    expect(distance(222), findsNothing);
    expect(tester.widget<FriendDial>(find.byType(FriendDial)).pins, isEmpty);
    await tester.tap(find.text(t('friendList')));
    await tester.pumpAndSettle();
    sc.state.livePositions.clear();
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
    'radar never shares, GPS starts on tap and stops when leaving People',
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
      await tester.tap(find.text('Radar'));
      await tester.pumpAndSettle();
      expect(calls, ['startCompass']);
      await tester.tap(find.text(t('friendStart')));
      await tester.pumpAndSettle();
      expect(
        find.text(t('friendDistance', {'distance': '111 m'})),
        findsOneWidget,
      );
      expect(find.text(t('northFixed')), findsOneWidget);
      expect(calls, ['startCompass', 'current', 'startCompass']);
      expect(find.text(t('compass')), findsNothing);
      expect(tester.widget<FriendDial>(find.byType(FriendDial)).radar, isTrue);
      await tester.pump(const Duration(seconds: 5));
      expect(calls, ['startCompass', 'current', 'startCompass', 'current']);
      await tester.tap(find.text(t('friendList')));
      await tester.pumpAndSettle();
      expect(calls.last, 'stopCompass');
      await tester.pump(const Duration(seconds: 33));
      expect(calls.length, 5);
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
    await tester.tap(find.text(t('friendNearby')));
    await tester.pumpAndSettle();
    await tester.tap(find.text(t('friendStart')));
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
      await tester.tap(find.text(t('friendNearby')));
      await tester.pumpAndSettle();
      await tester.tap(find.text(t('friendStart')));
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
      await tester.tap(find.text('Radar'));
      await tester.pumpAndSettle();
      await tester.tap(find.text(t('friendStart')));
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
      await tester.tap(find.text('Radar'));
      await tester.pumpAndSettle();
      await tester.tap(find.text(t('friendStart')));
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
