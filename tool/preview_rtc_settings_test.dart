// Renders the real Flutter screens with fictional data, without any network.
import 'dart:io';
import 'dart:math' show Random;
import '../test/crypto_test.dart' show makeLink;
import 'package:ripplo/crypto/contact_card_codec.dart' show shareInviteLink;
import 'dart:ui' as ui;
import 'package:flutter/rendering.dart' show RenderRepaintBoundary;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ripplo/translations.dart' show setLocale, t;
import 'package:ripplo/ui/components/rtc_settings.dart';
import 'package:ripplo/ui/components/add_contact_sheet.dart';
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
}

void main() {
  setUpAll(setUpGoldens);
  setUpAll(loadRadioTestFont);
  for (final page in [
    'webrtc',
    'network',
    'appearance',
    'invite',
    'paste',
    'profile',
  ]) {
    testWidgets('Romanian Messenger $page', (tester) async {
      final sc = scene(switch (page) {
        'webrtc' => 'contact-verified',
        'invite' || 'paste' => 'addcontact-code',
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
      final appearance = ThemeController(
        mode: 'amoled',
        accent: '#ea6a5f',
        textPercent: page == 'appearance' ? 125 : 100,
      );
      final screen = switch (page) {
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
        'invite' || 'paste' => Stack(
          fit: StackFit.expand,
          children: [
            chatsScreen(sc),
            AddContactSheet(state: state, inviteLink: () => fixtureMyLink),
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
        wrap: (child) => RepaintBoundary(
          key: key,
          child: Builder(
            builder: (ctx) => MediaQuery(
              data: MediaQuery.of(ctx).copyWith(
                textScaler: appearance.readingScaler(
                  MediaQuery.textScalerOf(ctx),
                ),
              ),
              child: child,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      if (page == 'paste') {
        await tester.tap(find.text(t('pasteLink')));
        await tester.pumpAndSettle();
        await tester.enterText(
          find.descendant(
            of: find.byType(AddContactSheet),
            matching: find.byType(TextField),
          ),
          shareInviteLink(makeLink('Mara', Random(167)).link),
        );
        await tester.pumpAndSettle();
      }
      if (page == 'network' || page == 'appearance') {
        controller.jumpTo(
          tester.getTopLeft(find.text(t(page).toUpperCase())).dy - 44,
        );
        await tester.pumpAndSettle();
      }
      await tester.pump(const Duration(milliseconds: 350));
      expect(tester.takeException(), isNull);
      await tester.runAsync(() async {
        final view =
            key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
        final image = await view.toImage(pixelRatio: 1.5);
        final data = await image.toByteData(format: ui.ImageByteFormat.png);
        Directory('docs').createSync(recursive: true);
        File(
          'docs/messenger-0.66.79-$page.png',
        ).writeAsBytesSync(data!.buffer.asUint8List());
        image.dispose();
      });
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }
}
