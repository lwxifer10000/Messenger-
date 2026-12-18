import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ripplo/ui/components/lock_overlay.dart';
import 'package:ripplo/translations.dart' show locale, t;

import 'package:ripplo/ui/components/app_icon.dart';
import '../support/fixtures.dart';
import '../support/pump_screen.dart';

void main() {
  setUpAll(setUpGoldens);
  testWidgets(
    'biometric prompt leaves identity high and follows app language',
    (tester) async {
      final before = locale.value;
      addTearDown(() => locale.value = before);
      locale.value = 'ro';
      await pumpScreen(
        tester,
        const LockOverlay(busy: true),
        theme: Brightness.dark,
      );
      final ctx = tester.element(find.byType(AppIcon));
      await tester.runAsync(
        () => precacheImage(const AssetImage(AppIcon.asset), ctx),
      );
      await tester.pumpAndSettle();
      for (final size in [
        const Size(412, 915),
        const Size(320, 568),
        const Size(800, 1280),
        const Size(760, 360),
      ]) {
        tester.view.physicalSize = size * 2;
        for (final scale in [1.0, 1.6]) {
          tester.platformDispatcher.textScaleFactorTestValue = scale;
          for (final language in ['en', 'ro']) {
            locale.value = language;
            await tester.pumpAndSettle();
            final status = find.text(
              language == 'ro'
                  ? 'Messenger este blocat'
                  : 'Messenger is locked',
            );
            expect(status, findsOneWidget);
            expect(find.text(t('unlock')), findsNothing);
            expect(
              tester.getBottomLeft(status).dy,
              lessThan(size.height * .44),
            );
            expect(
              tester.getBottomLeft(find.byType(AppIcon)).dy,
              lessThan(size.height * .35),
            );
            expect(tester.takeException(), isNull);
          }
        }
      }
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  for (final theme in Brightness.values) {
    testWidgets('lock-locked ${theme.name}', (tester) async {
      final s = scene('lock-locked');
      await pumpScreen(
        tester,
        LockOverlay(onUnlock: () {}),
        theme: theme,
        scene: s,
      );
      final ctx = tester.element(find.byType(AppIcon));
      await tester.runAsync(
        () => precacheImage(const AssetImage(AppIcon.asset), ctx),
      );
      await tester.pumpAndSettle();
      await expectGolden(tester, s.screen, s.variant, theme);
    });
  }
}
