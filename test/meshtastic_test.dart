import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ripplo/mesh/native_mesh_bridge.dart';
import 'package:ripplo/mesh/meshtastic.dart';
import 'package:ripplo/translations.dart';
import 'package:ripplo/ui/components/radio_survey.dart';
import 'package:ripplo/ui/components/radio_chat.dart';
import 'package:ripplo/ui/shared_widgets.dart';
import 'support/pump_screen.dart';
import 'support/fonts.dart';

class _Station implements Mesh, TextRadio {
  String session = 'station-1';
  bool own = true;
  final sent = <(String, int, int, String)>[];
  void Function(Map<String, Object?>)? radioEvent;
  @override
  Unsub on(String event, void Function(Map<String, Object?>) cb) {
    expect(event, 'lora');
    radioEvent = cb;
    return () => radioEvent = null;
  }

  @override
  Future<void> sendRadioText(
    String session,
    int channel,
    int to,
    String text,
  ) async {
    sent.add((session, channel, to, text));
  }

  @override
  Future<LoraInfo> loraInfo() async {
    final time = DateTime(2025, 2, 18, 14, 39).millisecondsSinceEpoch;
    return LoraInfo.fromJson({
      'state': 'connected',
      'tx': 8,
      'rx': 27,
      'radioHops': 3,
      'nodeTimes': {'123': time, '48879': time - 120000},
      'meshtastic': {
        'self': 42,
        'enabled': own,
        'session': session,
        'channels': [
          {'index': 0, 'name': 'Munte', 'primary': true},
          {'index': 2, 'name': 'Prieteni', 'uplink': true},
        ],
        'nodes': {
          '42': {
            'name': 'Cabana',
            'battery': 78,
            'voltage': 4.1,
            'utilization': 6.2,
            'airTx': 0.82,
          },
          '123': {
            'name': 'Ioana',
            'rssi': -94,
            'snr': -7.5,
            'battery': 79,
            'hops': 1,
          },
          '48879': {'name': 'Dan', 'battery': 101, 'snr': 4.5, 'hops': 0},
        },
        'messages': [
          {
            'channel': 0,
            'from': 123,
            'to': broadcast,
            'state': 'rx',
            'time': time - 60000,
            'text': 'Am ajuns la refugiu. Voi unde sunteți?',
          },
          {
            'channel': 0,
            'from': 42,
            'to': broadcast,
            'state': 'radio',
            'time': time,
            'text': 'La cabană. Pornim în zece minute.',
          },
          {
            'channel': 0,
            'from': 123,
            'to': 42,
            'state': 'rx',
            'time': time,
            'text': 'Mesaj direct',
          },
        ],
      },
    });
  }

  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

Future<_Station> _open(
  WidgetTester tester, {
  bool survey = false,
  bool own = true,
}) async {
  locale.value = 'ro';
  final mesh = _Station()..own = own;
  await pumpScreen(
    tester,
    RSheet(
      onDismiss: () {},
      children: [
        RSheetTitle(survey ? 'Meshtastic' : t('radioChat')),
        RSheetText(t(survey ? 'nodeHint' : 'radioPrivacy')),
        if (survey) RadioSurvey(mesh) else RadioChat(mesh),
      ],
    ),
    theme: Brightness.dark,
  );
  await tester.pumpAndSettle();
  return mesh;
}

Future<void> tap(WidgetTester tester, String label) async {
  await tester.ensureVisible(find.text(label));
  await tester.tap(find.text(label));
  await tester.pumpAndSettle();
}

void main() {
  setUpAll(setUpGoldens);
  setUpAll(loadRadioTestFont);
  test('text size uses UTF-8 bytes after trim', () {
    expect(radioBytes('  țară '), 6);
    expect(radioBytes('🌲' * 50), radioTextLimit);
  });
  testWidgets('channel, warning and direct confirmation', (tester) async {
    final radio = await _open(tester);
    expect(find.text('Mesaj direct'), findsNothing);
    expect(find.text(t('radioWritten')), findsOneWidget);
    await expectGolden(tester, 'meshtastic', 'chat', Brightness.dark);
    await tap(tester, '#2 · Prieteni');
    expect(find.text(t('radioUplink')), findsOneWidget);
    expect(find.text(t('radioWritten')), findsNothing);
    await tap(tester, '#0 · Munte');
    await tap(tester, t('radioPeer'));
    await tap(tester, 'Ioana · !0000007b');
    expect(find.text('Mesaj direct'), findsOneWidget);
    expect(find.text(t('radioWritten')), findsNothing);
    await tester.enterText(find.byType(TextField), ' Așteaptă ');
    await tester.pumpAndSettle();
    await tap(tester, '#2 · Prieteni');
    expect(find.text(t('radioDraft')), findsOneWidget);
    await tap(tester, t('continue'));
    expect(radio.sent, isEmpty);
    expect(find.text(t('radioReview').toUpperCase()), findsOneWidget);
    await tap(tester, t('send'));
    expect(radio.sent, [('station-1', 0, 123, 'Așteaptă')]);
  });
  testWidgets('oversized text and stale session cannot transmit', (
    tester,
  ) async {
    final radio = await _open(tester);
    await tester.enterText(find.byType(TextField), 'ș' * 101);
    await tester.pumpAndSettle();
    expect(find.text('202 / 200 B'), findsOneWidget);
    await tap(tester, t('continue'));
    expect(find.text(t('radioReview').toUpperCase()), findsNothing);
    await tester.enterText(find.byType(TextField), 'Salut');
    await tester.pumpAndSettle();
    await tap(tester, t('continue'));
    radio.session = 'another-radio';
    radio.radioEvent!({});
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pumpAndSettle();
    expect(find.text(t('radioSession')), findsOneWidget);
    expect(find.text(t('send')), findsNothing);
    expect(radio.sent, isEmpty);
  });
  testWidgets('automatic connection hides radio chat', (tester) async {
    await _open(tester, own: false);
    expect(find.text(t('radioOwn')), findsOneWidget);
    expect(find.text(t('continue')), findsNothing);
  });
  testWidgets('telemetry by node and filter by name', (tester) async {
    await _open(tester, survey: true);
    expect(find.textContaining('RSSI -94 dBm'), findsOneWidget);
    expect(find.textContaining(t('radioPower')), findsOneWidget);
    await expectGolden(tester, 'meshtastic', 'nodes', Brightness.dark);
    await tester.enterText(find.byType(TextField), 'ioana');
    await tester.pumpAndSettle();
    expect(find.textContaining('RSSI -94 dBm'), findsOneWidget);
    expect(find.textContaining(t('radioPower')), findsNothing);
  });
}
