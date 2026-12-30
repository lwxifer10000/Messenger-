import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ripplo/translations.dart';
import 'package:ripplo/ui/components/device_check.dart';
import 'support/pump_screen.dart';

void main() {
  testWidgets('usage snapshots stay local, manual and resettable', (tester) async {
    final previous = locale.value;
    addTearDown(() => locale.value = previous);
    locale.value = 'ro';
    final reads = <bool>[];
    await pumpScreen(tester, SingleChildScrollView(child: UsageCard(
      read: (reset) async {
        reads.add(reset);
        return {
          'seconds': reset ? 0 : 3661,
          'rx': reset ? 0 : 2048,
          'tx': -1,
          'level': 75,
          'initial': reset ? 75 : 84,
          'cpuMs': 3310,
          'day': {'wifi': 1048576, 'min': 52, 'max': 77, 'samples': 10},
          'week': {'wifi': 3145728, 'mobile': 0},
          'saver': true,
        };
      },
    )), theme: Brightness.dark);
    expect(reads, isEmpty);
    await tester.tap(find.text('Baterie și trafic'));
    await tester.pumpAndSettle();
    expect(find.textContaining('84% → 75%'), findsOneWidget);
    expect(find.textContaining('1 h 1 min 1 s'), findsOneWidget);
    expect(find.textContaining('2.0 KiB'), findsOneWidget);
    expect(find.textContaining('Trimis —'), findsOneWidget);
    expect(find.textContaining('Ultimele 24 de ore'), findsOneWidget);
    expect(find.textContaining('Ultimele 7 zile'), findsOneWidget);
    expect(find.textContaining('52–77%'), findsOneWidget);
    expect(find.textContaining('3.00 MiB'), findsOneWidget);
    await tester.pump(const Duration(minutes: 5));
    expect(reads, [false]);
    final reset = find.text('Începe alt interval');
    await tester.ensureVisible(reset);
    await tester.tap(reset);
    await tester.pumpAndSettle();
    expect(reads, [false, true]);
    expect(find.textContaining('75% → 75%'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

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
