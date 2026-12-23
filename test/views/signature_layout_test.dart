import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ripplo/ui/shared_widgets.dart';
import 'package:ripplo/ui/theme.dart';

import '../support/fixtures.dart';
import '../support/pump_screen.dart';
import 'chat_view_golden_test.dart' show pumpChat;
import 'chats_view_golden_test.dart' show chatsScreen;

void main() {
  setUpAll(setUpGoldens);
  test(
    'Signature keeps the chosen fill with legible text on neutral surfaces',
    () {
      for (final mode in ['dark', 'amoled', 'light']) {
        for (final accent in [...kAccents, '#000000', '#ffffff']) {
          final c = ThemeController(mode: mode, accent: accent).colors;
          expect(c.accent, hexColor(accent));
          final a = c.actionText.computeLuminance() + .05;
          final b = c.surface.computeLuminance() + .05;
          expect(a > b ? a / b : b / a, greaterThanOrEqualTo(4.5));
          if (mode == 'amoled') expect(c.bg, hexColor('#000000'));
        }
      }
    },
  );
  testWidgets('System follows platform brightness without changing accent', (
    tester,
  ) async {
    final theme = ThemeController(accent: '#14b8a6');
    addTearDown(theme.dispose);
    addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);
    for (final brightness in Brightness.values) {
      tester.platformDispatcher.platformBrightnessTestValue = brightness;
      expect(theme.colors.light, brightness == Brightness.light);
      expect(theme.colors.accent, hexColor('#14b8a6'));
    }
  });
  for (final size in [
    const Size(320, 640),
    const Size(780, 360),
    const Size(840, 1024),
    const Size(412, 896),
  ]) {
    for (final name in [
      'chats-list',
      'chat-group',
      'chat-empty',
      'chat-reply',
      'chat-staged-two',
    ]) {
      testWidgets('Signature $name $size with large text', (tester) async {
        if (name == 'chats-list') {
          final s = scene(name);
          await pumpScreen(
            tester,
            chatsScreen(s),
            theme: Brightness.dark,
            scene: s,
          );
        } else {
          await pumpChat(tester, name, Brightness.dark);
        }
        tester.view.physicalSize = size * 2;
        if (name != 'chats-list' && name != 'chat-group') {
          addTearDown(tester.view.resetViewInsets);
          tester.view.viewInsets = FakeViewPadding(bottom: size.height * .76);
        }
        tester.platformDispatcher.textScaleFactorTestValue = 1.45;
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        expect(tester.takeException(), isNull);
        if (name == 'chats-list') {
          expect(find.byType(RTabBar), findsOneWidget);
          expect(find.byType(RIconBtn), findsWidgets);
          for (final e in find.byType(RIconBtn).evaluate()) {
            expect(e.size!.shortestSide, greaterThanOrEqualTo(48));
          }
        }
      });
    }
  }
}
