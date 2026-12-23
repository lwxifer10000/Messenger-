import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ripplo/ui/views/permissions_gate_view.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:ripplo/ui/components/app_icon.dart';
import '../support/fixtures.dart';
import '../support/pump_screen.dart';

void main() {
  setUpAll(setUpGoldens);
  for (final denied in [
    'none',
    'resume',
    'bluetooth',
    'wifi',
    'notifications',
  ]) {
    testWidgets('automatic startup denied $denied', (tester) async {
      SharedPreferences.setMockInitialValues({'ripplo.optionalAsked': '1'});
      final p = {
        for (final k in [
          'bluetooth',
          'wifi',
          'notifications',
          'battery',
          'microphone',
          'fullscreen',
        ])
          k: k == denied ? 'denied' : 'granted',
      };
      if (denied == 'resume') {
        p.addAll({'bluetooth': 'denied', 'inboxResume': 'authorized'});
      }
      int count = 0;
      await pumpScreen(
        tester,
        GateView(
          check: () async => p,
          onGranted: () {
            count++;
          },
        ),
        theme: Brightness.dark,
        scene: scene('gate-partial'),
      );
      await tester.pump(const Duration(seconds: 1));

      expect(count, denied == 'none' || denied == 'resume' ? 1 : 0);
    });
  }

  for (final name in const ['gate-needed', 'gate-partial', 'gate-optional']) {
    for (final theme in Brightness.values) {
      testWidgets('$name ${theme.name}', (tester) async {
        SharedPreferences.setMockInitialValues({});
        final s = scene(name);
        final perms = Map<String, String>.from(s.extras['perms'] as Map);
        await pumpScreen(
          tester,
          GateView(check: () async => perms),
          theme: theme,
          scene: s,
        );
        await tester.pump(const Duration(milliseconds: 100));
        final ctx = tester.element(find.byType(AppIcon));
        await tester.runAsync(
          () => precacheImage(const AssetImage(AppIcon.asset), ctx),
        );
        await tester.pumpAndSettle();
        await expectGolden(tester, s.screen, s.variant, theme);
      });
    }
  }
}
