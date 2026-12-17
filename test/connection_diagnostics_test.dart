import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ripplo/translations.dart';
import 'package:ripplo/ui/components/connection_diagnostics.dart';
import 'package:ripplo/mesh/native_mesh_bridge.dart';
import 'support/pump_screen.dart';

void main() {
  setUpAll(setUpGoldens);
  for (final theme in Brightness.values) {
    testWidgets('diagnostics refresh is local and preserves links $theme', (
      tester,
    ) async {
      locale.value = 'ro';
      var requests = 0;
      await pumpScreen(
        tester,
        ConnectionDiagnostics(
          status: const LoraStatus(
            state: 'connected',
            radioName: 'Meshtastic',
            link: 'BLE',
            hopLimit: 3,
          ),
          pending: 2,
          relay: (
            label: '2 asocieri',
            error: false,
            active: true,
            reconnect: null,
          ),
          refresh: () async {
            requests++;
            return const LoraInfo(
              state: 'connected',
              permitted: true,
              scannedAt: 0,
              seen: [],
              error: '',
              tx: 84,
              rx: 126,
            );
          },
          links: const [
            (
              name: 'Mara',
              medium: 'Wi-Fi Direct',
              speed: '84 Mbps',
              latency: 12,
              radio: false,
            ),
            (
              name: 'Andrei',
              medium: 'LoRa',
              speed: '',
              latency: 316,
              radio: true,
            ),
          ],
        ),
        theme: theme,
      );
      expect(find.text('Meshtastic'), findsOneWidget);
      expect(find.text('12 ms'), findsOneWidget);
      expect(find.text('316 ms'), findsOneWidget);
      expect(requests, 1);
      await tester.tap(find.bySemanticsLabel(t('diagRefresh')));
      await tester.pumpAndSettle();
      expect(requests, 2);
      expect(tester.takeException(), isNull);
      await expectGolden(tester, 'messenger', 'diagnostic67', theme);
      tester.view.physicalSize = const Size(640, 1280);
      tester.platformDispatcher.textScaleFactorTestValue = 1.5;
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });
  }
}
