import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ripplo/mesh/native_mesh_bridge.dart';
import 'package:ripplo/translations.dart';
import 'package:ripplo/ui/components/radio_survey.dart';
import 'package:ripplo/ui/shared_widgets.dart';
import 'support/pump_screen.dart';
import 'support/fonts.dart';

class _Station implements Mesh {
  int requests = 0;
  bool connected = true;
  @override
  Future<LoraInfo> loraInfo() async {
    requests++;
    return LoraInfo.fromJson({
      'state': connected ? 'connected' : 'off',
      'radioHops': 3,
      'tx': 8,
      'rx': 27,
      'nodeTimes': {
        '123456789': DateTime(2025, 2, 18, 14, 32).millisecondsSinceEpoch,
        '48879': DateTime(2025, 2, 18, 14, 39).millisecondsSinceEpoch,
        '25': 0,
      },
    });
  }

  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

void main() {
  setUpAll(setUpGoldens);
  setUpAll(loadRadioTestFont);
  test('radio numbers and packet time bounds', () {
    final now = DateTime.now().millisecondsSinceEpoch;
    final data = LoraInfo.fromJson({
      'radioHops': 8,
      'nodeTimes': {
        '0': now,
        '4294967295': now,
        '-1': now,
        'invalid': now,
        '12': 'wrong',
        '1': 0,
        '256': now - 7200000,
        '4294967294': now - 7199999,
        '8': now + 86400000,
      },
    });
    expect(data.radioHops, isNull);
    expect(data.nodes.map((n) => n.id), [
      '!fffffffe',
      '!00000100',
      '!00000001',
      '!00000008',
    ]);
    expect(data.nodes.where((n) => n.isRecent(now)), hasLength(2));
    expect(data.nodes.last.timestampLabel(now), isNull);
    expect(RadioNode.parse(null), isEmpty);
    expect(RadioNode('!1', now - 7200001).isRecent(now), isFalse);
  });
  testWidgets(
    'station read only, filters nodes and clears list after disconnect',
    (tester) async {
      locale.value = 'ro';
      final mesh = _Station();
      await pumpScreen(
        tester,
        RSheet(
          onDismiss: () {},
          children: [
            const RSheetTitle('Meshtastic'),
            RSheetText(t('nodeHint')),
            RadioSurvey(mesh),
          ],
        ),
        theme: Brightness.dark,
      );
      await tester.pumpAndSettle();
      expect(find.text('!0000beef'), findsOneWidget);
      expect(find.text('!075bcd15'), findsOneWidget);
      expect(find.text(t('unknownTime')), findsOneWidget);
      expect(mesh.requests, 1);
      await expectGolden(tester, 'messenger', 'nodes', Brightness.dark);
      await tester.enterText(find.byType(TextField), 'BEEF');
      await tester.pumpAndSettle();
      expect(find.text('!075bcd15'), findsNothing);
      expect(find.text('!0000beef'), findsOneWidget);
      await tester.tap(find.text(t('recentTwoHours')));
      await tester.pumpAndSettle();
      expect(find.text(t('noHeard')), findsOneWidget);
      expect(mesh.requests, 1);
      mesh.connected = false;
      await tester.tap(find.byType(RIconBtn));
      await tester.pumpAndSettle();
      expect(mesh.requests, 2);
      expect(find.text('!0000beef'), findsNothing);
      expect(find.text(t('loraOff')), findsOneWidget);
    },
  );
}
