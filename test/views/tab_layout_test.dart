import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ripplo/translations.dart';
import 'package:ripplo/ui/shared_widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../support/fixtures.dart';
import '../support/pump_screen.dart';
import 'chats_view_golden_test.dart' show chatsScreen;
import 'people_view_golden_test.dart' show peopleScreen;
import 'settings_view_golden_test.dart' show settingsScreen;

void main() {
  setUpAll(setUpGoldens);
  for (final theme in Brightness.values) {
    for (final name in ['chats-list', 'people-nearby', 'settings-top']) {
      testWidgets('$name Romanian compact and landscape ${theme.name}', (
        tester,
      ) async {
        SharedPreferences.setMockInitialValues({});
        final s = scene(name);
        final old = locale.value;
        locale.value = 'ro';
        addTearDown(() => locale.value = old);
        final controller = ScrollController();
        addTearDown(controller.dispose);
        final screen = switch (name) {
          'chats-list' => chatsScreen(s),
          'people-nearby' => peopleScreen(s),
          _ => settingsScreen(s, theme, controller),
        };
        await pumpScreen(tester, screen, theme: theme, scene: s);
        for (final (width, height, scale) in [
          (320, 640, 1.5),
          (640, 320, 1.3),
          (412, 915, 1.0),
        ]) {
          tester.view.physicalSize = Size(width * 2.0, height * 2.0);
          tester.platformDispatcher.textScaleFactorTestValue = scale;
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
          expect(find.byType(RTabBar), findsOneWidget);
          for (final key in ['chats', 'callsTab', 'contactsTab', 'settings']) {
            expect(find.bySemanticsLabel(t(key)), findsWidgets);
          }
        }
        await tester.pumpWidget(const SizedBox.shrink());
      });
    }
  }
}
