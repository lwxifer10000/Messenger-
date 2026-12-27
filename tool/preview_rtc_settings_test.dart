// Renders the real Flutter screens with fictional data, without any network.
import 'package:ripplo/mesh/meshtastic.dart';
import 'package:ripplo/crypto/database_vault.dart';
import 'package:ripplo/data/app_database.dart';
import 'package:ripplo/data/bluetooth_references.dart';
import 'dart:io';
import 'preview_output.dart';
import 'package:flutter/services.dart'
    show FontLoader, ByteData, MethodChannel, StandardMethodCodec, MethodCall;
import 'package:ripplo/core/app_state.dart' show Msg;
import 'package:ripplo/ui/components/outbox_sheet.dart';
import 'package:ripplo/ui/components/message_receipt.dart';
import 'package:ripplo/ui/components/portraits.dart';
import 'package:ripplo/ui/components/radar.dart';
import 'package:ripplo/ui/components/location_sensors.dart';
import 'package:ripplo/ui/components/app_icon.dart';
import 'package:ripplo/ui/components/lock_overlay.dart';
import 'package:ripplo/ui/components/share_sheet.dart';
import 'package:ripplo/ui/ui_request_state.dart';
import '../test/proximity_test.dart'
    show proximity, nearbyScene, symbolScene, groupSymbols;
import '../test/views/people_view_golden_test.dart' show peopleScreen;
import 'dart:math' show Random;
import '../test/crypto_test.dart' show makeLink;
import 'package:ripplo/crypto/contact_card_codec.dart'
    show checkCard, encodeRemoteInvite;
import 'dart:ui' as graphics;
import 'package:flutter/rendering.dart' show RenderRepaintBoundary, OffsetLayer;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ripplo/translations.dart' show setLocale, t;
import 'package:ripplo/ui/components/rtc_settings.dart';
import 'package:ripplo/ui/components/add_contact_sheet.dart';
import 'package:ripplo/ui/views/conversation_view.dart';
import 'package:ripplo/ui/views/contact_profile_view.dart';
import 'package:ripplo/ui/theme.dart';
import 'package:ripplo/simplex/rtc.dart';
import 'package:ripplo/mesh/native_mesh_bridge.dart';
import '../test/support/pump_screen.dart';
import '../test/support/fixtures.dart';
import '../test/support/fonts.dart' show loadRadioTestFont;
import '../test/views/chats_view_golden_test.dart' show chatsScreen;
import '../test/views/settings_view_golden_test.dart'
    show settingsScreen, openSettingsPanel;

class _Station extends MeshBridge {
  @override
  Unsub on(String event, void Function(Map<String, Object?>) cb) => () {};
  @override
  Future<LoraStatus> loraStatus() async => LoraStatus(
    state: 'waiting',
    selected: true,
    error: 'radio_handshake_timeout',
    health: RadioHealth(
      retryAt: DateTime(2026, 12, 16, 15, 25).millisecondsSinceEpoch,
    ),
  );
  @override
  Future<LoraInfo> loraInfo() async => LoraInfo.empty;
  @override
  Future<RadioSnapshot?> radioAtlas() async => null;
  @override
  Future<Map<String, Object?>> radioArchive([int? node]) async => {'items': []};
  @override
  Future<Map<String, Object?>> radioAlerts([
    Map<String, Object?>? policy,
  ]) async => {'mode': 'off', 'start': 1200, 'end': 480};
}

void main() {
  setUpAll(setUpGoldens);
  setUpAll(loadRadioTestFont);
  setUpAll(() async {
    final emoji = File('/usr/share/fonts/truetype/noto/NotoColorEmoji.ttf');
    if (emoji.existsSync()) {
      await (FontLoader('Noto Color Emoji')..addFont(
            Future.value(ByteData.sublistView(emoji.readAsBytesSync())),
          ))
          .load();
    }
  });
  for (final page in [
    'bluetoothRadar',
    'bluetoothLost',
    'bluetoothCompass',
    'bluetoothCalibrate',
    'bluetoothCalibrated',
    'bluetoothAutomatic',
    'symbols',
    'groupEmoji',
    'relayWaiting',
    'relayConfirmed',
    'groupReactions',
    'reactionDetails',
    'pendingReactions',
    'emojiMenu',
    'reactionMenu',
    'lock',
    'lockPrompt',
    'lockEnglish',
    'people',
    'radar',
    'compass',
    'loraCompass',
    'gpsLost',
    'emoji',
    'characters',
    'tiktok',
    'webrtc',
    'network',
    'actions',
    'chatMenu',
    'raTitle',
    'radioHealth',
    'archiveTitle',
    'atlasTitle',
    'appearance',
    'invite',
    'revoke',
    'paste',
    'profile',
  ]) {
    testWidgets('Romanian Messenger $page', (tester) async {
      final sc = scene(switch (page) {
        'bluetoothAutomatic' ||
        'bluetoothCalibrated' ||
        'bluetoothCalibrate' ||
        'bluetoothCompass' ||
        'bluetoothLost' ||
        'bluetoothRadar' ||
        'people' ||
        'radar' ||
        'gpsLost' ||
        'compass' ||
        'tiktok' ||
        'pendingReactions' ||
        'chatMenu' => 'chats-list',
        'characters' => 'settings-top',
        'symbols' || 'emojiMenu' || 'reactionMenu' => 'chat-messages',
        'groupEmoji' || 'groupReactions' || 'reactionDetails' => 'chat-group',
        'relayWaiting' || 'relayConfirmed' || 'emoji' => 'chat-messages',
        'actions' => 'chat-messages',
        'webrtc' => 'contact-verified',
        'invite' || 'revoke' || 'paste' => 'addcontact-code',
        _ => 'settings-network',
      });
      setLocale(page == 'lockEnglish' || page == 'symbols' ? 'en' : 'ro');
      final state = sc.state
        ..devCrypto = false
        ..insecureStorage = false;
      state.profile?.name = 'Andrei';
      final key = GlobalKey();
      final controller = ScrollController();
      addTearDown(controller.dispose);
      final appearance = ThemeController(mode: 'amoled', accent: '#ea6a5f');
      final chatKey = GlobalKey<ChatViewState>();
      if (page == 'chatMenu') {
        state.chats.first['pinned'] = true;
        state.chats[1].unread = 0;
      }
      if (page == 'pendingReactions') {
        state.chats[0]
          ..name = 'Mara'
          ..lastText = 'Ne vedem curând!';
        state.chats[1]
          ..name = 'Drumeții'
          ..lastText = 'Ne întâlnim în piața centrală.';
        for (final (i, symbol) in ['😂', '✖️'].indexed) {
          final m = Msg(
            state.map({
              'id': 'queued-$i',
              'chatId': state.chats[i].id,
              'from': 'me',
              'text': symbol,
              'reaction': 2,
              're': {'mid': 'original-$i'},
              'status': 'out_of_range',
              'total': 1,
              'delivered': 0,
              'ts': i,
            }),
          );
          state.outbox[m.id] = m;
        }
      }
      final receipt = page == 'relayWaiting' || page == 'relayConfirmed';
      if (receipt) {
        final id = sc.id!;
        final waiting = page == 'relayWaiting';
        state.contact(id)!.name = 'Mara';
        state.contact(id)!.avatar = await tester.runAsync(
          () => const Portrait(24).avatar(),
        );
        state.chats.firstWhere((c) => c.id == id).name = 'Mara';
        state.messages[id] = state.list<Msg>([
          {
            'id': 'hello',
            'chatId': id,
            'from': id,
            'ts': sc.nowMs - 120000,
            'status': 'received',
            'text': 'Am găsit bilete pentru concert!',
          },
          for (final (mid, text) in [('like', '❤️'), ('reply', '🥳')])
            {
              'id': mid,
              'chatId': id,
              'from': 'me',
              'ts': sc.nowMs - (mid == 'like' ? 60000 : 30000),
              'status': waiting ? 'out_of_range' : 'delivered',
              'total': 1,
              'delivered': waiting ? 0 : 1,
              'text': text,
              if (mid == 'like') ...{
                'reaction': 1,
                're': {'mid': 'hello'},
              },
              if (waiting) ...{
                'undelivered': [id],
                'smpAt': {id: sc.nowMs - 29000},
                'smpItems': {id: 0},
              } else
                'deliveryRoute': 'smp',
            },
        ]);
        if (waiting) {
          for (final m in state.msgs(id)!.skip(1)) {
            state.outbox[m.id] = m;
          }
        }
      }
      final bluetooth = page.startsWith('bluetooth');
      if (page == 'symbols' || page == 'emojiMenu' || page == 'reactionMenu') {
        symbolScene(sc);
      }
      final reactions = page == 'groupReactions' || page == 'reactionDetails';
      if (reactions || page == 'groupEmoji') {
        groupSymbols(sc);
        state.chats.firstWhere((c) => c.id == sc.id).name = 'Prietenii mei';
        if (reactions) {
          state.profile?.avatar = await tester.runAsync(
            () => const Portrait(27).avatar(),
          );
          for (final (id, name, portrait) in [
            (kBobId, 'Mara', 24),
            (kCarolId, 'Alex', 7),
          ]) {
            state.contact(id)!.name = name;
            state.contact(id)!.avatar = await tester.runAsync(
              () => Portrait(portrait).avatar(),
            );
          }
          final msgs = state.msgs(sc.id!)!;
          msgs.first.text = 'Cine vine la plimbare?';
          msgs.last.text = 'Ne vedem în parc la 17:30!';
          for (final (i, who, symbol) in [
            (0, 'me', '👍'),
            (0, kCarolId, '👍'),
            (1, 'me', '❤️'),
            (1, kBobId, '❤️'),
            (1, kCarolId, '🥳'),
          ]) {
            msgs.add(
              Msg(
                state.map({
                  'id': '$who-$i',
                  'from': who,
                  'chatId': sc.id,
                  'ts': sc.nowMs,
                  'status': who == 'me' ? 'delivered' : 'received',
                  'text': symbol,
                  're': {'mid': 'symbol-$i'},
                  'reaction': 1,
                }),
              ),
            );
          }
        }
      }
      final nearby =
          bluetooth || ['people', 'radar', 'compass', 'gpsLost'].contains(page);
      if (nearby || page == 'tiktok' || page == 'emoji') {
        state.profile?.avatar = await tester.runAsync(
          () => const Portrait(27).avatar(),
        );
        for (final (id, name, portrait) in [
          (kBobId, 'Mara', 24),
          (kCarolId, 'Alex', 7),
        ]) {
          if (state.contact(id) == null) continue;
          state.contact(id)!.name = name;
          state.contact(id)!.avatar = await tester.runAsync(
            () => Portrait(portrait).avatar(),
          );
          state.chats.firstWhere((c) => c.id == id).name = name;
        }
      }
      if (nearby) {
        if (bluetooth) {
          nearbyScene(sc);
          var serial = 0;
          final auto = page == 'bluetoothAutomatic';
          if (auto || page.startsWith('bluetoothCalibrat')) {
            state.contact(kCarolId)!['ik'] = 'fixture';
            state.neighbors[1]['card'] = {'id': kCarolId, 'ik': 'fixture'};
          }
          tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
            proximity,
            (call) async => call.method == 'sample'
                ? {
                    'one': {'rssi': -72, 'age': 850},
                    'two': {
                      'rssi': -83,
                      'age': 560,
                      if (auto) 'sample': ++serial,
                      if (auto) 'distanceMm': 4200,
                    },
                  }
                : null,
          );
        }
        final group = state.chats.firstWhere((c) => c.type == 'group')
          ..name = 'Prietenii mei';
        state.chats.remove(group);
        state.chats.insert(0, group);
        var time = DateTime(2026, 12, 18, 14, 30).millisecondsSinceEpoch;
        state.messages[group.id] = state.list<Msg>([
          for (final (id, geo) in [
            (kBobId, '44.00076,26.00106'),
            (kCarolId, '44.00045,25.99849'),
            ('me', '43.99930,26.00055'),
          ])
            {
              'chatId': group.id,
              'id': 'p$id',
              'from': id,
              'ts': time -= 60000,
              'text': 'geo:$geo',
            },
        ]);
        tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          const MethodChannel('messenger/chat_location'),
          (call) async => call.method == 'current' ? [44, 26, 6] : true,
        );
      }
      if (page == 'loraCompass') {
        tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          const MethodChannel('messenger/chat_location'),
          (call) async => true,
        );
      }
      final screen = switch (page) {
        'loraCompass' => ChatRadar(
          [
            Msg(
              state.map({
                'id': 'node-1',
                'from': 'Cabana · !0000007b',
                'ts': sc.nowMs - 90000,
                'text': 'geo:44.006,26.008',
              }),
            ),
            Msg(
              state.map({
                'id': 'node-2',
                'from': 'Mara · !0000007d',
                'ts': sc.nowMs - 146000,
                'text': 'geo:44.001,26.002',
              }),
            ),
          ],
          state,
          'node-1',
          () {},
          radio: true,
          initialOrigin: ChatPoint.checked(44, 26, 6),
        ),
        'lock' => LockOverlay(onUnlock: () {}),
        'lockPrompt' || 'lockEnglish' => const LockOverlay(busy: true),
        'bluetoothLost' ||
        'bluetoothRadar' ||
        'bluetoothAutomatic' ||
        'bluetoothCalibrated' ||
        'bluetoothCalibrate' ||
        'bluetoothCompass' ||
        'radar' ||
        'gpsLost' ||
        'compass' ||
        'people' => peopleScreen(
          sc,
          references: BluetoothReferences(
            Db(MemoryRawStore(), Vault(List.filled(32, 4))),
          ),
        ),
        'tiktok' => Stack(
          fit: StackFit.expand,
          children: [
            chatsScreen(sc),
            ShareSheet(state: state),
          ],
        ),
        'pendingReactions' => Stack(
          fit: StackFit.expand,
          children: [
            chatsScreen(sc),
            OutboxSheet(state: state, time: (i) => i == 0 ? '10:24' : '10:25'),
          ],
        ),
        'chatMenu' => chatsScreen(sc),
        'symbols' ||
        'groupEmoji' ||
        'groupReactions' ||
        'reactionDetails' ||
        'emojiMenu' ||
        'reactionMenu' ||
        'actions' ||
        'relayWaiting' ||
        'relayConfirmed' ||
        'emoji' => ChatView(
          key: chatKey,
          id: sc.id!,
          state: state,
          live: false,
        ),
        'webrtc' => Stack(
          fit: StackFit.expand,
          children: [
            ContactView(
              id: sc.id!,
              state: state,
              live: false,
              safety: (_) async => '',
            ),
            RtcSettings(
              initial: RtcOptions.turn('turns:relay.example.org:443', 'user', 'test'),
              apply: (_) async {},
            ),
          ],
        ),
        'invite' || 'revoke' || 'paste' => Stack(
          fit: StackFit.expand,
          children: [
            chatsScreen(sc),
            AddContactSheet(
              state: state,
              inviteLink: () => fixtureMyLink,
              pending: (count: () => 2, revoke: () async {}),
            ),
          ],
        ),
        _ => settingsScreen(
          sc,
          Brightness.dark,
          controller,
          radio: _Station(),
          appearance: appearance,
          offlinePreview: 3,
        ),
      };
      await pumpScreen(
        tester,
        screen,
        theme: Brightness.dark,
        scene: sc,
        amoled: true,
        accent: '#12b8a8',
        gradient: '#0a4f55',
        wrap: (child) => RepaintBoundary(key: key, child: child),
      );
      await tester.pumpAndSettle();
      if (bluetooth) {
        await tester.tap(
          find.text(page == 'bluetoothCompass' ? t('compass') : 'Radar'),
        );
        await tester.pumpAndSettle();
        if (page == 'bluetoothCompass' ||
            page == 'bluetoothAutomatic' ||
            page.startsWith('bluetoothCalibrat')) {
          await tester.tap(find.text('Alex').last);
          await tester.pumpAndSettle();
          expect(find.text(t('btAuto')), findsOneWidget);
          if (page == 'bluetoothAutomatic') {
            for (var i = 0; i < 3; i++) {
              await tester.pump(const Duration(milliseconds: 1200));
            }
            await tester.pumpAndSettle();
            expect(find.text(t('btAutomatic')), findsOneWidget);
            expect(find.text(t('btStored')), findsOneWidget);
          }
          if (page.startsWith('bluetoothCalibrat')) {
            final adjust = find.text(t('btAdjust'));
            await tester.ensureVisible(adjust);
            await tester.tap(adjust);
            await tester.pumpAndSettle();
            final button = find.text(t('btCalibrate'));
            await tester.ensureVisible(button);
            await tester.tap(button);
            await tester.pumpAndSettle();
            var serial = 0;
            tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
              proximity,
              (call) async => call.method == 'sample'
                  ? {
                      'one': {'rssi': -72, 'age': 500},
                      'two': {'rssi': -67, 'age': 0, 'sample': ++serial},
                    }
                  : null,
            );
            final complete = page == 'bluetoothCalibrated';
            for (var i = 0; i < (complete ? 7 : 2); i++) {
              await tester.pump(const Duration(milliseconds: 1200));
            }
            await tester.pumpAndSettle();
            expect(
              find.text(t(complete ? 'btCalibrated' : 'btCalibrating')),
              findsOneWidget,
            );
          }
        }
        if (page == 'bluetoothLost') {
          await tester.tap(find.text('Alex').last);
          await tester.pumpAndSettle();
          tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
            proximity,
            (call) async => call.method == 'sample'
                ? {
                    'one': {'rssi': -72, 'age': 850},
                  }
                : null,
          );
          await tester.pump(const Duration(seconds: 2));
          await tester.pumpAndSettle();
          expect(find.text(t('btLost')), findsOneWidget);
        }
        await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
          'messenger/chat_location',
          const StandardMethodCodec().encodeMethodCall(
            const MethodCall('heading', 42.0),
          ),
          (_) {},
        );
        await tester.pumpAndSettle();
      }
      if (page == 'radar' || page == 'compass' || page == 'gpsLost') {
        await tester.tap(find.text(page == 'radar' ? 'Radar' : t('compass')));
        await tester.pumpAndSettle();
        await tester.tap(find.text(t('friendStart')));
        await tester.pumpAndSettle();
        if (page == 'compass') {
          await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
            'messenger/chat_location',
            const StandardMethodCodec().encodeMethodCall(
              const MethodCall('heading', 25.0),
            ),
            (_) {},
          );
          await tester.pumpAndSettle();
        }
        if (page == 'gpsLost') {
          state.msgs(state.chats.first.id)!.first.unsent = true;
          await tester.pumpAndSettle();
          expect(find.text(t('friendPointGone')), findsOneWidget);
        }
      }
      if (page == 'loraCompass') {
        await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
          'messenger/chat_location',
          const StandardMethodCodec().encodeMethodCall(
            const MethodCall('heading', 328.0),
          ),
          (_) {},
        );
        await tester.pumpAndSettle();
      }
      if (page.startsWith('lock')) {
        final ctx = tester.element(find.byType(AppIcon));
        await tester.runAsync(
          () => precacheImage(const AssetImage(AppIcon.asset), ctx),
        );
        await tester.pumpAndSettle();
      }
      if (page == 'emoji') {
        chatKey.currentState!.showTool('emoji');
        await tester.pumpAndSettle();
      }
      if (page == 'tiktok') {
        ui.share = const ShareRequest(
          kind: 'text',
          text: 'https://vm.tiktok.com/ABC123456/',
        );
        await tester.pumpAndSettle();
      }
      if (page == 'characters') {
        await openSettingsPanel(tester, 'profile');
        await tester.tap(find.text(t('portraits')));
        await tester.pumpAndSettle();
      }
      if (page == 'chatMenu') {
        await tester.longPress(find.text(state.chats[1].name).first);
        await tester.pumpAndSettle();
        expect(find.text(t('chatArchive')), findsOneWidget);
      }
      if (receipt) {
        // Signature keeps the route in the receipt until the user taps it.
        final reply = find.descendant(
          of: find.byKey(chatKey.currentState!.keys['reply']!),
          matching: find.byType(MessageReceipt),
        );
        final indicator = tester.widget<MessageReceipt>(reply);
        final waiting = page == 'relayWaiting';
        final label = waiting
            ? t('mobileSubmitted')
            : t('routeDelivered', {'path': 'SimpleX'});
        expect(
          indicator.state,
          waiting ? ReceiptState.sent : ReceiptState.delivered,
        );
        expect(indicator.label, label);
        expect(find.text(label), findsNothing);
        await tester.tap(reply);
        await tester.pumpAndSettle();
        expect(find.text(label), findsOneWidget);
        expect(
          find.text(t('mobileSubmitted')),
          page == 'relayWaiting' ? findsOneWidget : findsNothing,
        );
        expect(find.text(t('readByPeer')), findsNothing);
      }
      if (page == 'reactionDetails') {
        final bar = find.byKey(const ValueKey('reactions-symbol-1'));
        final frames = Platform.environment['MESSENGER_REACTION_FRAMES'];
        if (frames != null) {
          final rows = state.msgs(sc.id!)!;
          final changes = rows
              .where((m) => m.re?['mid'] == 'symbol-1')
              .toList();
          rows.removeWhere((m) => changes.contains(m));
          await tester.pumpAndSettle();
          tester.platformDispatcher.accessibilityFeaturesTestValue =
              const FakeAccessibilityFeatures(disableAnimations: false);
          await tester.pumpAndSettle();
          for (var i = 0; i < 144; i++) {
            if (i == 6) rows.add(changes[0]);
            if (i == 33) rows.add(changes[1]);
            if (i == 58) rows.add(changes[2]);
            if (i == 86) await tester.tap(bar);
            if (i == 123) {
              await tester.tap(find.byKey(const ValueKey('filter-❤️')));
            }
            await tester.pump(const Duration(milliseconds: 50));
            await tester.runAsync(() async {
              final boundary =
                  key.currentContext!.findRenderObject()!
                      as RenderRepaintBoundary;
              final frame = await boundary.toImage();
              final bytes = await frame.toByteData(
                format: graphics.ImageByteFormat.png,
              );
              File(
                '$frames/$i.png',
              ).writeAsBytesSync(bytes!.buffer.asUint8List());
              frame.dispose();
            });
          }
          await tester.tap(find.byKey(const ValueKey('filter-all')));
        } else {
          await tester.tap(bar);
        }
        await tester.pumpAndSettle();
        expect(find.text(t('reactionChange')), findsOneWidget);
      }
      if (page == 'emojiMenu' || page == 'reactionMenu') {
        await tester.longPress(
          find.byKey(chatKey.currentState!.keys['symbol-1']!),
        );
        await tester.pumpAndSettle();
      }
      if (page == 'reactionMenu') {
        await tester.tap(find.bySemanticsLabel(t('msgReactions')).first);
        await tester.pumpAndSettle();
      }
      if (page == 'actions') {
        final m = state
            .msgs(sc.id!)!
            .lastWhere(
              (m) => m.from == 'me' && m.text != null && m.att == null,
            );
        m.text = 'Ne vedem mâine la ora zece în fața bibliotecii?';
        await tester.pumpAndSettle();
        final message = find.byKey(chatKey.currentState!.keys[m.id]!);
        await tester.ensureVisible(message);
        await tester.pumpAndSettle();
        await tester.longPress(message);
        await tester.pumpAndSettle();
        expect(find.text(t('msgReply')), findsOneWidget);
      }
      if (page == 'revoke') {
        final manage = find.text(t('inviteManage'));
        await tester.ensureVisible(manage);
        await tester.pump(const Duration(milliseconds: 300));
        await tester.tap(manage);
        await tester.pump(const Duration(milliseconds: 350));
        expect(find.text(t('inviteRevokeTitle')), findsOneWidget);
      }
      if (page == 'paste') {
        await tester.tap(find.text(t('pasteLink')));
        await tester.pumpAndSettle();
        await tester.enterText(
          find.descendant(
            of: find.byType(AddContactSheet),
            matching: find.byType(TextField),
          ),
          encodeRemoteInvite(
            checkCard(makeLink('Mara', Random(167)).card),
            'simplex:/invitation#preview',
          ),
        );
        await tester.pumpAndSettle();
      }
      final detail = [
        'raTitle',
        'radioHealth',
        'archiveTitle',
        'atlasTitle',
      ].contains(page);
      if (detail || page == 'network' || page == 'appearance') {
        await openSettingsPanel(tester, detail ? 'radio' : page);
      }
      if (detail) {
        await tester.ensureVisible(find.text(t(page)));
        await tester.tap(find.text(t(page)));
        await tester.pumpAndSettle();
      }
      await tester.pump(const Duration(milliseconds: 350));
      expect(tester.takeException(), isNull);
      await tester.runAsync(() async {
        final image = detail || page == 'chatMenu' || page == 'characters'
            ? await (tester.binding.renderViews.first.debugLayer!
                      as OffsetLayer)
                  .toImage(
                    Offset.zero & tester.view.physicalSize,
                    pixelRatio: .75,
                  )
            : await (key.currentContext!.findRenderObject()!
                      as RenderRepaintBoundary)
                  .toImage(pixelRatio: 1.5);
        final data = await image.toByteData(
          format: graphics.ImageByteFormat.png,
        );
        previewOutput(
          'messenger-0.66.91-$page.png',
        ).writeAsBytesSync(data!.buffer.asUint8List());
        image.dispose();
      });
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }
}
