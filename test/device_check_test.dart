import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ripplo/translations.dart';
import 'package:ripplo/ui/components/device_check.dart';
import 'support/pump_screen.dart';

void main() {
  for (final lang in ['ro', 'en']) {
    testWidgets('212 narrow phone diagnostics are manual and wrap in $lang', (tester) async {
      final original = locale.value;
      addTearDown(() => locale.value = original);
      locale.value = lang;
      final actions = <bool>[];
      await pumpScreen(tester, SingleChildScrollView(child: DeviceCheck(
        network: () async => 'Tor · SimpleX',
        device: ({required bool media}) async {
          actions.add(media);
          return media
              ? {'mic': 'quiet', 'camera': 'permission', 'output': 'tone'}
              : {'wifi': 1024, 'wifiBg': 0, 'pssBytes': 2097152, 'lowMemory': true};
        },
      )), theme: lang == 'ro' ? Brightness.dark : Brightness.light);
      tester.view.physicalSize = const Size(640, 1400);
      tester.platformDispatcher.textScaleFactorTestValue = 1.4;
      await tester.pumpAndSettle();
      expect(actions, isEmpty);
      await tester.tap(find.text(lang == 'ro' ? 'Test de conexiune și trafic' : 'Connectivity and data usage'));
      await tester.pumpAndSettle();
      expect(actions, [false]);
      expect(find.textContaining('1.0 KiB'), findsOneWidget);
      expect(find.textContaining('2.00 MiB'), findsOneWidget);
      expect(find.textContaining(lang == 'ro' ? 'Android raportează' : 'Android reports'), findsOneWidget);
      final button = find.text(lang == 'ro' ? 'Test audio și video' : 'Audio and video check');
      await tester.ensureVisible(button);
      await tester.tap(button);
      await tester.pumpAndSettle();
      expect(actions, [false, true]);
      expect(find.textContaining(lang == 'ro' ? 'Lipsește permisiunea' : 'Permission required'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }
}
