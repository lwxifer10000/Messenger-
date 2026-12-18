// Renders the real Flutter screens with fictional data, without any network.
import 'dart:io';
import 'dart:ui' as ui;
import 'package:flutter/rendering.dart' show RenderRepaintBoundary;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ripplo/core/app_state.dart';
import 'package:ripplo/translations.dart' show setLocale;
import 'package:ripplo/ui/views/conversation_view.dart';
import '../test/support/pump_screen.dart';
import '../test/support/fixtures.dart';
import '../test/support/fonts.dart' show loadRadioTestFont;
import 'package:ripplo/ui/components/contact_internet.dart';
import 'package:ripplo/ui/components/new_chat_sheet.dart';
import 'package:ripplo/mesh/internet_routes.dart';
import 'package:ripplo/ui/views/contact_profile_view.dart';
import '../test/views/chats_view_golden_test.dart' show chatsScreen;

void main() {
  setUpAll(setUpGoldens);
  setUpAll(loadRadioTestFont);
  for (final page in [
    'chat',
    'group',
    'newgroup',
    'fileRoute',
    'location',
    'search',
    'profile',
  ]) {
    testWidgets('Romanian Messenger $page', (tester) async {
      final group = page == 'group' || page == 'chat';
      final sc = scene(switch (page) {
        'profile' => 'contact-verified',
        'newgroup' => 'newchat-group',
        _ => group ? 'chat-group' : 'chat-messages',
      });
      setLocale('ro');
      final state = sc.state
        ..devCrypto = false
        ..insecureStorage = false;
      state.profile?.name = 'Andrei';
      state.contact(kBobId)?.name = 'Mara';
      state.contact(kCarolId)?.name = 'Radu';
      for (final entry in state.chats) {
        if (entry.id == kBobId) entry.name = 'Mara';
        if (entry.id == kCarolId) entry.name = 'Radu';
      }
      final key = GlobalKey();
      final chatKey = GlobalKey<ChatViewState>();
      final Widget screen;
      if (page == 'newgroup') {
        screen = Stack(
          fit: StackFit.expand,
          children: [
            chatsScreen(sc),
            NewChatSheet(state: state),
          ],
        );
      } else if (page == 'profile') {
        screen = ContactView(
          id: sc.id!,
          state: state,
          live: false,
          safety: (_) async => '',
          offlinePreview: ContactInternet(
            path: InternetPath.wifi,
            smpPaired: true,
            smpEnabled: true,
            smpCount: 2,
            onSmpChanged: (_) async {},
            onRtc: () {},
            rtcEnabled: true,
          ),
        );
      } else {
        final id = sc.id!;
        final chat = state.chats.firstWhere((c) => c.id == id);
        if (group) {
          chat.name = 'Drumeții';
          chat['owner'] = state.profile!.ripploId;
        }
        final items = [
          (kBobId, 'Ne vedem sâmbătă la gară?'),
          ('me', 'Da, la ora opt.'),
          (group ? kCarolId : kBobId, 'Iau eu harta și termosul.'),
          (kBobId, 'Perfect, aduc eu cafeaua!'),
          ('me', 'Să luăm și pelerinele.'),
          (group ? kCarolId : kBobId, 'Ne vedem dimineață!'),
        ];
        state.messages[id] = state.list<Msg>([
          for (final (i, item) in items.indexed)
            {
              'id': 'example-$i',
              'from': item.$1,
              'chatId': id,
              'ts': sc.nowMs - (items.length - i) * 60000,
              'text': item.$2,
              'status': item.$1 == 'me' ? 'delivered' : 'received',
              if (item.$1 == 'me') 'total': group ? 2 : 1,
              if (item.$1 == 'me') 'delivered': group ? 2 : 1,
            },
        ]);
        screen = ChatView(key: chatKey, id: id, state: state, live: false);
      }
      await pumpScreen(
        tester,
        screen,
        theme: Brightness.dark,
        scene: sc,
        amoled: true,
        accent: '#ea6a5f',
        wrap: (child) => RepaintBoundary(key: key, child: child),
      );
      if (page == 'newgroup') {
        final sheet = find.byType(NewChatSheet);
        await tester.enterText(
          find.descendant(of: sheet, matching: find.byType(TextField)).first,
          'Drumeții',
        );
        await tester.tap(
          find.descendant(of: sheet, matching: find.text('Mara')),
        );
      } else if (page != 'chat' && page != 'profile') {
        chatKey.currentState!.showTool(page);
      }
      await tester.pumpAndSettle();
      await tester.pump(const Duration(milliseconds: 350));
      expect(tester.takeException(), isNull);
      await tester.runAsync(() async {
        final view =
            key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
        final image = await view.toImage(pixelRatio: 1.5);
        final data = await image.toByteData(format: ui.ImageByteFormat.png);
        Directory('docs').createSync(recursive: true);
        File(
          'docs/messenger-0.66.78-$page.png',
        ).writeAsBytesSync(data!.buffer.asUint8List());
        image.dispose();
      });
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }
}
