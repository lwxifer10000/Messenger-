// Renders the real Flutter screens with fictional data, without any network.
import 'dart:io';
import 'dart:ui' as ui;
import 'package:flutter/rendering.dart' show RenderRepaintBoundary;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ripplo/core/app_state.dart';
import 'package:ripplo/translations.dart' show setLocale, t;
import 'package:ripplo/ui/views/conversation_view.dart';
import '../test/support/pump_screen.dart';
import '../test/support/fixtures.dart';
import '../test/support/fonts.dart' show loadRadioTestFont;
import '../test/views/settings_view_golden_test.dart' show settingsScreen;

void main() {
  setUpAll(setUpGoldens);
  setUpAll(loadRadioTestFont);
  for (final dark in [true, false]) {
    final theme = dark ? Brightness.dark : Brightness.light;
    testWidgets('Romanian Messenger UI ${theme.name}', (tester) async {
      final sc = scene(dark ? 'chat-messages' : 'settings-network');
      setLocale('ro');
      final state = sc.state
        ..devCrypto = false
        ..insecureStorage = false;
      final controller = ScrollController();
      addTearDown(controller.dispose);
      final key = GlobalKey();
      final Widget screen;
      if (dark) {
        final id = sc.id!;
        state.contact(id)!['name'] = 'Mara';
        final items = [
          (false, 'Bună! Mai mergem mâine la munte?'),
          (true, 'Sigur că da!'),
          (true, 'Am verificat și vremea. Va fi senin.'),
          (false, 'Atunci iau și aparatul foto.'),
          (false, 'Unde ne întâlnim?'),
          (true, 'În fața gării, la ora opt.'),
          (false, 'Perfect, aduc eu cafeaua!'),
          (true, 'Ne vedem dimineață!'),
        ];
        state.messages[id] = state.list<Msg>([
          for (final (i, item) in items.indexed)
            {
              'id': 'example-$i',
              'from': item.$1 ? 'me' : id,
              'chatId': id,
              'ts': sc.nowMs - (items.length - i) * 60000,
              'text': item.$2,
              'status': item.$1 ? 'delivered' : 'received',
              if (item.$1) 'total': 1,
              if (item.$1) 'delivered': 1,
            },
        ]);
        screen = ChatView(id: id, state: state, live: false);
      } else {
        screen = settingsScreen(sc, theme, controller);
      }
      await pumpScreen(
        tester,
        screen,
        theme: theme,
        scene: sc,
        wrap: (child) => RepaintBoundary(key: key, child: child),
      );
      if (!dark) {
        final heading = find.text(t('network').toUpperCase());
        expect(heading, findsOneWidget);
        controller.jumpTo(
          (tester.getTopLeft(heading).dy - 50).clamp(
            0,
            controller.position.maxScrollExtent,
          ),
        );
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
          'docs/messenger-0.66.77-${theme.name}.png',
        ).writeAsBytesSync(data!.buffer.asUint8List());
        image.dispose();
      });
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }
}
