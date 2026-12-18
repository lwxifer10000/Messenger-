import 'package:flutter/services.dart';
import 'package:ripplo/ui/components/radio_history.dart';
import 'package:ripplo/ui/components/radio_health.dart';
import 'package:ripplo/ui/components/location_sheet.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ripplo/mesh/native_mesh_bridge.dart';
import 'package:ripplo/mesh/meshtastic.dart';
import 'package:ripplo/translations.dart';
import 'package:ripplo/ui/components/radio_survey.dart';
import 'package:ripplo/ui/components/radio_channels.dart';
import 'package:ripplo/ui/components/radio_chat.dart';
import 'package:ripplo/ui/components/radio_layout.dart';
import 'package:ripplo/ui/components/radar.dart';
import 'package:ripplo/ui/shared_widgets.dart';
import 'support/pump_screen.dart';
import 'support/fonts.dart';

class _Station implements Mesh, TextRadio, ChannelRadio, RadioTools {
  final retries = <(String, int, int, int)>[];
  final points = <(String, int, int, int, int)>[];
  LoraStatus status = LoraStatus.off;
  @override
  Future<LoraStatus> loraStatus() async => status;
  bool cleared = false;
  bool showPoint = false;
  @override
  Future<void> retryRadioText(String session, int index, int to, int id) async {
    retries.add((session, index, to, id));
  }

  @override
  Future<void> sendRadioPoint(
    String session,
    int index,
    int to,
    int lat,
    int lon,
  ) async {
    points.add((session, index, to, lat, lon));
  }

  @override
  Future<void> clearRadioArchive(int node) async {
    expect(node, 42);
    cleared = true;
  }

  @override
  Future<Map<String, Object?>> radioArchive([int? node]) async => node == null
      ? {
          'items': [
            if (!cleared) {'self': 42, 'count': 2},
          ],
        }
      : {
          'messages': [
            {
              'id': 12,
              'channel': 0,
              'from': 123,
              'to': 42,
              'state': 'rx',
              'time': DateTime(2026, 1, 14, 15, 20).millisecondsSinceEpoch,
              'text': 'Ai ajuns la cabană?',
            },
            {
              'id': 13,
              'channel': 0,
              'from': 42,
              'to': 123,
              'state': 'ack',
              'time': DateTime(2026, 1, 14, 15, 21).millisecondsSinceEpoch,
              'text': 'Da. Pornim spre refugiu la ora patru.',
            },
          ],
        };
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
          if (showPoint)
            {
              'id': 188,
              'channel': 0,
              'from': 123,
              'to': 42,
              'state': 'rx',
              'time': time,
              'text': 'geo:44.0000000,26.0000000',
              'point': true,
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
            'id': 129,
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
  String language = 'ro',
}) async {
  locale.value = language;
  final mesh = _Station()..own = own;
  await pumpScreen(
    tester,
    RadioSheet(
      channels
          ? t('channelsTitle')
          : survey
          ? 'Meshtastic'
          : t('radioChat'),
      t(
        channels
            ? 'channelsInfo'
            : survey
            ? 'nodeHint'
            : 'radioPrivacy',
      ),
      body: channels
          ? RadioChannels(mesh)
          : survey
          ? RadioSurvey(mesh)
          : RadioChat(mesh),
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

  testWidgets(
    'connection health follows radio events and reopens only on explicit retry',
    (tester) async {
      locale.value = 'ro';
      final last = DateTime(2026, 1, 14, 15, 20).millisecondsSinceEpoch;
      final radio = _Station()
        ..status = LoraStatus.fromJson({
          'state': 'waiting',
          'selected': true,
          'recovery': {
            'ticket': '9',
            'failures': 3,
            'drops': 2,
            'lastIssue': 'radio_dropped',
            'issueAt': last,
            'retryAt': last + 60000,
          },
        });
      final actions = <String>[];
      Future<bool> retry(String ticket) async {
        actions.add(ticket);
        if (actions.length == 1) return false;
        radio.status = const LoraStatus(state: 'scanning');
        return true;
      }

      await pumpScreen(
        tester,
        RadioSheet(
          t('radioHealth'),
          t('radioHealthInfo'),
          body: RadioHealthView(radio, retry, radio.status),
        ),
        theme: Brightness.dark,
      );
      await tester.pumpAndSettle();
      expect(actions, isEmpty);
      expect(find.textContaining('15:21:00'), findsOneWidget);
      expect(find.text('2'), findsOneWidget);
      expect(find.text('3'), findsOneWidget);
      await expectGolden(tester, 'meshtastic', 'health', Brightness.dark);
      await tap(tester, t('radioTryNow'));
      expect(find.text(t('radioTryChanged')), findsOneWidget);
      await tap(tester, t('radioTryNow'));
      expect(actions, ['9', '9']);
      expect(find.text(t('loraSearching')), findsOneWidget);
      expect(find.text(t('radioTryNow')), findsNothing);
      radio.radioEvent!({
        'state': 'connected',
        'recovery': {'onlineSince': last, 'drops': 2},
      });
      await tester.pumpAndSettle();
      expect(find.text(t('radioOnlineSince')), findsOneWidget);
      expect(find.text(t('loraConnected')), findsOneWidget);
      expect(radio.sent, isEmpty);
      expect(radio.retries, isEmpty);
      await tester.pumpWidget(const SizedBox());
      expect(radio.radioEvent, isNull);
    },
  );

  testWidgets(
    'archive is readable offline and requires confirmation for deletion',
    (tester) async {
      locale.value = 'ro';
      final radio = _Station();
      await pumpScreen(
        tester,
        RadioSheet(
          t('archiveTitle'),
          t('archiveInfo'),
          body: RadioHistoryView(radio),
        ),
        theme: Brightness.dark,
      );
      await tester.pumpAndSettle();
      await tap(tester, '!0000002a');
      expect(find.text('Ai ajuns la cabană?'), findsOneWidget);
      await expectGolden(tester, 'meshtastic', 'history', Brightness.dark);
      await tap(tester, t('archiveDelete'));
      await tap(tester, t('cancel'));
      expect(radio.cleared, isFalse);
      await tap(tester, t('archiveDelete'));
      await tap(tester, t('delete'));
      expect(radio.cleared, isTrue);
      expect(find.text(t('archiveEmpty')), findsOneWidget);
    },
  );

  testWidgets('retry confirms exact packet and never submits a new draft', (
    tester,
  ) async {
    final radio = await _open(tester);
    await tap(tester, '#0  /  Ioana · !0000007b');
    await tap(tester, t('radioResend'));
    expect(radio.retries, isEmpty);
    await tap(tester, t('cancel'));
    expect(radio.retries, isEmpty);
    await tap(tester, t('radioResend'));
    await tap(tester, t('confirm'));
    expect(radio.retries, [('station-1', 0, 123, 129)]);
    expect(radio.sent, isEmpty);
  });

  testWidgets(
    'position packet is one-shot and rounded to the reviewed precision',
    (tester) async {
      final radio = await _open(tester);
      const gps = MethodChannel('messenger/chat_location');
      final calls = <String>[];
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(gps, (
        call,
      ) async {
        calls.add(call.method);
        return [44.426812, 26.10251, 8];
      });
      final pin = find.byWidgetPredicate(
        (w) => w is RIconBtn && w.label == t('radioPoint'),
      );
      await tester.ensureVisible(pin);
      await tester.tap(pin);
      await tester.pumpAndSettle();
      expect(calls, isEmpty);
      expect(find.text(t('attach')), findsNothing);
      await tap(tester, t('sharePoint'));
      expect(find.text('44.42681,26.10251'), findsOneWidget);
      expect(find.text(t('radioPointWarning')), findsOneWidget);
      expect(radio.points, isEmpty);
      await expectGolden(tester, 'meshtastic', 'gps', Brightness.dark);
      await tap(tester, t('send'));
      expect(radio.points, [('station-1', 0, broadcast, 444268100, 261025100)]);
      expect(radio.sent, isEmpty);
      expect(calls, ['current']);
    },
  );

  testWidgets(
    'received radio position opens compass without sharing our position',
    (tester) async {
      final radio = await _open(tester);
      radio.showPoint = true;
      radio.radioEvent!({});
      await tester.pump(const Duration(milliseconds: 500));
      await tester.pumpAndSettle();
      await tap(tester, '#0  /  Ioana · !0000007b');
      expect(find.byType(LocationBubble), findsOneWidget);
      const gps = MethodChannel('messenger/chat_location');
      final calls = <String>[];
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(gps, (
        call,
      ) async {
        calls.add(call.method);
        if (call.method == 'current') return [44.001, 26, 8];
        if (call.method == 'startCompass') return true;
        return null;
      });
      await tap(tester, t('radar'));
      expect(calls, ['startCompass']);
      expect(find.text(t('radioBearing')), findsOneWidget);
      await tap(tester, t('localFix'));
      expect(find.text('111 m'), findsOneWidget);
      expect(radio.points, isEmpty);
      await expectGolden(tester, 'meshtastic', 'compass', Brightness.dark);
      final closeRadar = find.descendant(
        of: find.byType(ChatRadar),
        matching: find.text(t('close')),
      );
      await tester.ensureVisible(closeRadar);
      await tester.tap(closeRadar);
      await tester.pumpAndSettle();
      expect(find.byType(ChatRadar), findsNothing);
      expect(find.byType(RadioChat), findsOneWidget);
      expect(calls, ['startCompass', 'current', 'startCompass', 'stopCompass']);
    },
  );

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

  testWidgets('secondary channels have a chevron only when editable', (
    tester,
  ) async {
    final radio = await _open(tester, channels: true);
    final rows = tester.widgetList<REntry>(find.byType(REntry)).toList();
    expect(rows.map((r) => r.opens), [false, false, true]);
    expect(rows[1].onTap, isNull);
    expect(rows[2].onTap, isNotNull);
    await expectGolden(tester, 'meshtastic', 'channel-list', Brightness.dark);
    expect(radio.edits, isEmpty);
  });

  for (final language in ['ro', 'en']) {
    testWidgets(
      'narrow radio chat, enlarged text, preview then cancel $language',
      (tester) async {
        final radio = await _open(tester, language: language);
        tester.view.physicalSize = const Size(640, 1340);
        tester.platformDispatcher.textScaleFactorTestValue = 1.4;
        await tester.pumpAndSettle();
        await tap(tester, t('radioPeer'));
        await tap(tester, 'Ioana · !0000007b');
        await tester.enterText(find.byType(TextField), 'Salut');
        await tester.pumpAndSettle();
        await tap(tester, t('continue'));
        expect(find.text(t('send')), findsOneWidget);
        await tap(tester, t('cancel'));
        expect(find.text('Salut'), findsOneWidget);
        expect(radio.sent, isEmpty);
        expect(tester.takeException(), isNull);
      },
    );
  }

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
    final first = tester.getCenter(find.text('#0 · Munte'));
    final second = tester.getCenter(find.text('#2 · Prieteni'));
    expect(first.dy, closeTo(second.dy, 1));
    expect(first.dx, lessThan(second.dx));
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
