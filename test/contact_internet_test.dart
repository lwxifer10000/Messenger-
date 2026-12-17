import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ripplo/mesh/internet_routes.dart';
import 'package:ripplo/mesh/mqtt_relay.dart';
import 'package:ripplo/translations.dart';
import 'package:ripplo/ui/components/contact_internet.dart';
import 'package:ripplo/ui/shared_widgets.dart';
import 'support/pump_screen.dart';

void main() {
  setUpAll(setUpGoldens);
  final saved = <List<String>>[];
  final calls = <bool>[];
  final smpChanges = <bool>[];
  setUp(() {
    locale.value = 'ro';
    saved.clear();
    calls.clear();
    smpChanges.clear();
  });
  Future<void> panel(
    WidgetTester tester, {
    bool active = false,
    bool smp = false,
  }) async {
    await pumpScreen(
      tester,
      SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const RSection('Mara'),
              ContactInternet(
                allowAutomatic: smp,
                onSmpChanged: smp
                    ? (value) async => smpChanges.add(value)
                    : null,
                status: active ? RelayStatus.online : RelayStatus.off,
                endpoints: active ? ['relay.example.org:8883'] : [],
                onCallsChanged: (v) async => calls.add(v),
                apply: (v) async {
                  saved.add(v);
                },
              ),
            ],
          ),
        ),
      ),
      theme: Brightness.dark,
    );
  }

  testWidgets(
    'SimpleX is selectable without entering or saving MQTT addresses',
    (tester) async {
      await panel(tester, smp: true);
      await tester.tap(find.text(t('netEdit')));
      await tester.pumpAndSettle();
      expect(find.text(t('smpRelays')), findsOneWidget);
      expect(find.byType(EditableText), findsNothing);
      expect(smpChanges, isEmpty);
      await tester.tap(find.byType(RSwitch));
      await tester.pumpAndSettle();
      expect(smpChanges, [true]);
      expect(saved, isEmpty);
      await tester.tap(find.text('MQTT'));
      await tester.pumpAndSettle();
      expect(find.byType(EditableText), findsNWidgets(2));
      expect(find.text(t('netDemo')), findsOneWidget);
      expect(saved, isEmpty);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('Auto MQTT requires saving and shows all three TLS providers', (
    tester,
  ) async {
    await panel(tester, smp: true);
    await tester.tap(find.text(t('netEdit')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('MQTT'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byType(RSwitch).last);
    await tester.tap(find.byType(RSwitch).last);
    await tester.pumpAndSettle();
    for (final address in publicMqttRelays) {
      expect(find.text(address), findsOneWidget);
    }
    expect(saved, isEmpty);
    await tester.ensureVisible(find.text(t('mqttEnable')));
    await tester.tap(find.text(t('mqttEnable')));
    await tester.pumpAndSettle();
    expect(saved.single, publicMqttRelays);
    expect(smpChanges, isEmpty);
  });

  testWidgets('editing does not connect and cancel leaves data private', (
    tester,
  ) async {
    await panel(tester);
    await tester.tap(find.text(t('netEdit')));
    await tester.pump();
    await tester.tap(find.text(t('netDemo')));
    await tester.pump();
    expect(saved, isEmpty);
    await expectGolden(tester, 'messenger', 'relays', Brightness.dark);
    await tester.tap(find.text(t('cancel')));
    await tester.pump();
    expect(saved, isEmpty);
    expect(find.text(t('net_off')), findsOneWidget);
  });
  testWidgets('validates and saves a pair of unique relay addresses', (
    tester,
  ) async {
    await panel(tester);
    await tester.tap(find.text(t('netEdit')));
    await tester.pump();
    await tester.tap(find.text(t('netEnable')));
    await tester.pump();
    expect(find.text(t('netInvalid')), findsOneWidget);
    expect(saved, isEmpty);
    await tester.enterText(find.byType(EditableText).first, 'host.example');
    await tester.enterText(
      find.byType(EditableText).last,
      'backup.example:8886',
    );
    await tester.ensureVisible(find.text(t('netEnable')));
    await tester.tap(find.text(t('netEnable')));
    await tester.pump();
    expect(saved.single, ['host.example:8883', 'backup.example:8886']);
  });
  testWidgets('active text relays require a separate call opt-in', (
    tester,
  ) async {
    await panel(tester, active: true);
    expect(find.text(t('netCallsOff')), findsOneWidget);
    expect(calls, isEmpty);
    await tester.tap(find.byType(RSwitch));
    await tester.pump();
    expect(calls, [true]);
    expect(saved, isEmpty);
  });

  testWidgets('can disable and forget configured endpoints', (tester) async {
    await panel(tester, active: true);
    expect(find.text(t('net_online')), findsOneWidget);
    await tester.tap(find.text(t('netStop')));
    await tester.pump();
    expect(saved.single, isEmpty);
  });
}
