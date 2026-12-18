// Renders the real Flutter screens with fictional data, without any network.
import 'package:ripplo/mesh/meshtastic.dart';
import 'dart:io';
import 'package:flutter/services.dart' show FontLoader, ByteData;
import 'dart:math' show Random;
import '../test/crypto_test.dart' show makeLink;
import 'package:ripplo/crypto/contact_card_codec.dart'
    show checkCard, encodeRemoteInvite;
import 'dart:ui' as ui;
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
import '../test/views/settings_view_golden_test.dart' show settingsScreen;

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
        'chatMenu' => 'chats-list',
        'actions' => 'chat-messages',
        'webrtc' => 'contact-verified',
        'invite' || 'revoke' || 'paste' => 'addcontact-code',
        _ => 'settings-network',
      });
      setLocale('ro');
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
      final screen = switch (page) {
        'chatMenu' => chatsScreen(sc),
        'actions' => ChatView(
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
              initial: const RtcOptions.direct(),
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
        accent: '#ea6a5f',
        wrap: (child) => RepaintBoundary(key: key, child: child),
      );
      await tester.pumpAndSettle();
      if (page == 'chatMenu') {
        await tester.longPress(find.text(state.chats[1].name).first);
        await tester.pumpAndSettle();
        expect(find.text(t('chatArchive')), findsOneWidget);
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
        controller.jumpTo(
          tester
                  .getTopLeft(
                    find.text(t(detail ? 'network' : page).toUpperCase()),
                  )
                  .dy -
              44,
        );
        await tester.pumpAndSettle();
      }
      if (detail) {
        await tester.ensureVisible(find.text(t(page)));
        await tester.tap(find.text(t(page)));
        await tester.pumpAndSettle();
      }
      await tester.pump(const Duration(milliseconds: 350));
      expect(tester.takeException(), isNull);
      await tester.runAsync(() async {
        final image = detail || page == 'chatMenu'
            ? await (tester.binding.renderViews.first.debugLayer!
                      as OffsetLayer)
                  .toImage(
                    Offset.zero & tester.view.physicalSize,
                    pixelRatio: .75,
                  )
            : await (key.currentContext!.findRenderObject()!
                      as RenderRepaintBoundary)
                  .toImage(pixelRatio: 1.5);
        final data = await image.toByteData(format: ui.ImageByteFormat.png);
        Directory('docs').createSync(recursive: true);
        File(
          'docs/messenger-0.66.81-$page.png',
        ).writeAsBytesSync(data!.buffer.asUint8List());
        image.dispose();
      });
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }
}
