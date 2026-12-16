import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ripplo/mesh/native_mesh_bridge.dart';
import 'package:ripplo/mesh/meshtastic.dart';
import 'package:ripplo/translations.dart';
import 'package:ripplo/ui/components/radio_survey.dart';
import 'package:ripplo/ui/components/radio_channels.dart';
import 'package:ripplo/ui/components/radio_chat.dart';
import 'package:ripplo/ui/shared_widgets.dart';
import 'support/pump_screen.dart';
import 'support/fonts.dart';

class _Station implements Mesh, TextRadio, ChannelRadio {
  final edits = <(String, int, String, bool)>[];
  String outcome = 'verified';
  @override
  Future<String> editChannel(
    String token,
    int index,
    String name,
    bool stopUplink,
  ) async {
    edits.add((token, index, name, stopUplink));
    return token == session ? outcome : 'unchanged';
  }

  String session = 'station-1';
  bool own = true;
  int? delayMs;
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
        'canEdit': own,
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
          {
            'channel': 0,
            'from': 42,
            'to': 123,
            'state': delayMs == null ? 'unconfirmed' : 'ack',
            'ackMs': delayMs,
            'time': time,
            'text': 'Recepție A',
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
  bool channels = false,
  bool own = true,
}) async {
  locale.value = 'ro';
  final mesh = _Station()..own = own;
  await pumpScreen(
    tester,
    RSheet(
      onDismiss: () {},
      children: [
        RSheetTitle(
          channels
              ? t('channelsTitle')
              : survey
              ? 'Meshtastic'
              : t('radioChat'),
        ),
        RSheetText(
          t(
            channels
                ? 'channelsInfo'
                : survey
                ? 'nodeHint'
                : 'radioPrivacy',
          ),
        ),
        if (channels)
          RadioChannels(mesh)
        else if (survey)
          RadioSurvey(mesh)
        else
          RadioChat(mesh),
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

  testWidgets('secondary change requires review and explicit save', (
    tester,
  ) async {
    final radio = await _open(tester, channels: true);
    await tap(tester, '#0 · Munte');
    expect(find.byType(TextField), findsNothing);
    await tap(tester, '#2 · Prieteni');
    for (final n in ['Munte', 'admin', 'ș' * 6]) {
      await tester.enterText(find.byType(TextField), n);
      await tester.pumpAndSettle();
      await tap(tester, t('continue'));
      expect(find.text(t('save')), findsNothing);
    }
    await tester.enterText(find.byType(TextField), 'Potecă');
    await tester.pumpAndSettle();
    await tester.tap(find.byType(RSwitch));
    await tester.pumpAndSettle();
    await tap(tester, t('continue'));
    expect(radio.edits, isEmpty);
    expect(find.text(t('channelStop')), findsOneWidget);
    expect(find.text(t('channelRisk')), findsOneWidget);
    await expectGolden(tester, 'meshtastic', 'channels', Brightness.dark);
    await tap(tester, t('back'));
    expect(radio.edits, isEmpty);
    await tap(tester, t('continue'));
    await tap(tester, t('save'));
    expect(radio.edits, [('station-1', 2, 'Potecă', true)]);
    expect(find.text(t('channelOK')), findsOneWidget);
  });

  testWidgets('uncertain write is not reported as success', (tester) async {
    final radio = await _open(tester, channels: true);
    radio.outcome = 'unverified';
    await tap(tester, '#2 · Prieteni');
    await tester.tap(find.byType(RSwitch));
    await tester.pumpAndSettle();
    await tap(tester, t('continue'));
    await tap(tester, t('save'));
    expect(find.text(t('channelUnknown')), findsOneWidget);
    expect(radio.edits, [('station-1', 2, 'Prieteni', true)]);
    expect(find.text(t('save')), findsNothing);
  });

  testWidgets('automatic radio is read only', (tester) async {
    await _open(tester, channels: true, own: false);
    expect(find.text(t('channelRead')), findsOneWidget);
    await tap(tester, '#2 · Prieteni');
    expect(find.byType(TextField), findsNothing);
  });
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
  testWidgets('late ACK replaces timeout with elapsed milliseconds', (
    tester,
  ) async {
    final radio = await _open(tester);
    await tap(tester, '#0  /  Ioana · !0000007b');
    expect(find.text(t('radioTimeout')), findsOneWidget);
    radio.delayMs = 121077;
    radio.radioEvent!({});
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pumpAndSettle();
    expect(find.text(t('radioTimeout')), findsNothing);
    expect(find.text('${t("radioAck")} · 121077 ms'), findsOneWidget);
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
