import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ripplo/translations.dart';
import 'package:ripplo/ui/components/connection_diagnostics.dart';
import 'package:ripplo/mesh/native_mesh_bridge.dart';
import 'support/pump_screen.dart';

void main() {
  setUpAll(setUpGoldens);
  test('delivery report imports only the named Android booleans', () async {
    const ch = MethodChannel('delivery-health-test', JSONMethodCodec());
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(ch, (call) async {
      expect(call.method, 'deliveryHealth');
      return {
        'restricted': true,
        'idle': false,
        'address': 'do not include',
        'peer': true,
        'alerts': 'private value',
      };
    });
    addTearDown(() => messenger.setMockMethodCallHandler(ch, null));
    expect(await MeshBridge(channel: ch).deliveryHealth(), {
      'restricted': true,
      'idle': false,
    });
  });
  testWidgets('copying delivery counters requires an explicit tap', (
    tester,
  ) async {
    locale.value = 'ro';
    var taps = 0;
    await pumpScreen(
      tester,
      ConnectionDiagnostics(
        status: const LoraStatus(state: 'connected'),
        pending: 1,
        links: const [],
        relay: (label: 'SimpleX', active: false, error: true, reconnect: null),
        deliveryInfo: t('diagPrivate'),
        copyDelivery: () {
          taps++;
        },
      ),
      theme: Brightness.dark,
    );
    expect(taps, 0);
    final copy = find.bySemanticsLabel(t('diagCopyDelivery'));
    await tester.ensureVisible(copy);
    await tester.tap(copy);
    expect(taps, 1);
    expect(tester.takeException(), isNull);
  });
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
