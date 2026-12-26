import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ripplo/ui/components/transport_icon.dart';
import 'package:ripplo/ui/shared_widgets.dart';
import 'support/pump_screen.dart';

void main() {
  setUpAll(setUpGoldens);
  for (final theme in Brightness.values) {
    testWidgets(
      'Transport motion stops when inactive, hidden or reduced ($theme)',
      (tester) async {
        final enabled = ValueNotifier(true), visible = ValueNotifier(true);
        await pumpScreen(
          tester,
          ValueListenableBuilder<bool>(
            valueListenable: visible,
            builder: (_, shown, child) =>
                TickerMode(enabled: shown, child: child!),
            child: ValueListenableBuilder<bool>(
              valueListenable: enabled,
              builder: (_, on, _) => Row(
                children: [
                  for (final icon in [
                    LucideIcons.simplexChat,
                    LucideIcons.nostrRelays,
                    LucideIcons.bramblePeers,
                    LucideIcons.torLayers,
                  ])
                    TransportIcon(icon, active: on),
                ],
              ),
            ),
          ),
          theme: theme,
          disableAnimations: false,
        );
        expect(find.byType(RIconFrame), findsNothing);
        final pos = tester.getRect(find.byType(TransportIcon).first);
        for (var i = 0; i < 16; i++) {
          await tester.pump(const Duration(milliseconds: 200));
          expect(tester.getRect(find.byType(TransportIcon).first), pos);
          expect(tester.takeException(), isNull);
        }
        enabled.value = false;
        await tester.pumpAndSettle();
        expect(find.byType(RIconFrame), findsNWidgets(4));
        visible.value = false;
        enabled.value = true;
        await tester.pumpAndSettle();
        expect(find.byType(RIconFrame), findsNWidgets(4));
        tester.platformDispatcher.accessibilityFeaturesTestValue =
            const FakeAccessibilityFeatures(disableAnimations: true);
        visible.value = true;
        await tester.pumpAndSettle();
        expect(find.byType(RIconFrame), findsNWidgets(4));
      },
    );
  }
}
