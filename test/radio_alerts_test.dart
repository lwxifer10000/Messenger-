import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ripplo/core/app_state.dart';
import 'package:ripplo/mesh/meshtastic.dart';
import 'package:ripplo/mesh/native_mesh_bridge.dart';
import 'package:ripplo/navigation_stack.dart';
import 'package:ripplo/services/notification_open_intent.dart';
import 'package:ripplo/translations.dart';
import 'package:ripplo/ui/components/radio_alerts.dart';
import 'package:ripplo/ui/components/radio_layout.dart';
import 'package:ripplo/ui/shared_widgets.dart';
import 'services/sec_mesh.dart';
import 'support/pump_screen.dart';

class Station extends SecMesh implements AlertRadio, RadioTools {
  Map<String, Object?> policy = {
    'mode': 'direct',
    'quiet': true,
    'start': 1320,
    'end': 420,
    'photos': true,
  };
  bool enabled = true, offline = false;
  int saves = 0;
  final receipts = <String>[];
  @override
  Future<Map<String, Object?>> radioAlerts([
    Map<String, Object?>? change,
  ]) async {
    if (change != null) {
      saves++;
      policy = change;
    }
    return {...policy, 'enabled': enabled};
  }

  @override
  Future<void> radioNotificationSettings() async => calls.add('settings');
  @override
  Future<void> readRadio(String session, List<String> ids) async {
    expect(session, 'station');
    receipts.addAll(ids);
  }

  @override
  Future<Map<String, Object?>> radioArchive([int? node]) async => {'items': []};
  @override
  Future<LoraStatus> loraStatus() async => LoraStatus.off;
  @override
  Future<LoraInfo> loraInfo() async => LoraInfo.fromJson({
    'state': offline ? 'off' : 'connected',
    'meshtastic': {
      'self': 42,
      'enabled': true,
      'session': 'station',
      'channels': [
        {'index': 0, 'name': 'Munte', 'primary': true},
        {'index': 1, 'name': 'Refugiu'},
      ],
      'nodes': {
        '123': {'name': 'Mara'},
        '456': {'name': 'Andrei'},
      },
      'messages': [
        for (final (id, from, to, ch) in [
          (1, 123, 42, 0),
          (2, 123, 42, 0),
          (3, 456, 42, 1),
          (4, 456, broadcast, 1),
        ])
          {
            'id': id,
            'from': from,
            'to': to,
            'channel': ch,
            'unread': receipts.contains('local$id') ? '' : 'local$id',
            'time': 1750000000000,
            'text': 'Message $id',
            'state': 'rx',
          },
      ],
    },
  });
}

Future<void> tap(WidgetTester tester, Finder f) async {
  await tester.ensureVisible(f);
  await tester.tap(f);
  await tester.pumpAndSettle();
}

Future<void> settings(WidgetTester tester, Station radio) async {
  await pumpScreen(
    tester,
    RadioSheet(t('raTitle'), t('raInfo'), body: RadioAlertSettings(radio)),
    theme: Brightness.dark,
  );
  await tester.pumpAndSettle();
}

void main() {
  setUpAll(setUpGoldens);
  setUp(() => locale.value = 'ro');
  test('local clock limits and keyboard without a colon', () {
    expect(alertMinute('0705'), 425);
    expect(alertMinute('00:00'), 0);
    expect(alertMinute('23:59'), 1439);
    for (final value in ['24:00', '8:60', '-5', '10:0', '2:012', '']) {
      expect(alertMinute(value), isNull);
    }
  });
  test('radio tap cannot choose a chat or answer a call', () async {
    final mesh = Station(), router = RipploRouter(), state = RipploState();
    final intent = OpenIntent(
      mesh: mesh,
      state: state,
      acceptCall: () async => fail('call'),
      openChat: (_) => fail('chat'),
      openRadio: () => router.push('/radio'),
    );
    mesh.open = {'radio': true, 'answer': 'fake', 'chatId': 'ABCDEFGHJKMNPQRS'};
    await intent.take();
    expect(router.location, '/');
    mesh.open = {'radio': true};
    await intent.take();
    expect(router.full, isTrue);
    expect(router.location, '/radio');
    router.back();
    expect(router.location, '/');
    intent.dispose();
    router.dispose();
    state.dispose();
  });
  testWidgets('alert settings validate overnight ranges and save opt-in', (
    tester,
  ) async {
    final radio = Station();
    await settings(tester, radio);
    await expectGolden(tester, 'meshtastic', 'alerts', Brightness.dark);
    expect(find.byType(RSwitch), findsNWidgets(4));
    expect(find.byType(RIconFrame), findsNWidgets(5));
    final buttons = find.byType(RBtn);
    expect(buttons, findsNWidgets(2));
    expect(
      tester.getTopLeft(buttons.last).dy -
          tester.getBottomLeft(buttons.first).dy,
      greaterThanOrEqualTo(12),
    );
    final fields = find.byType(EditableText);
    await tester.enterText(fields.last, '22:00');
    await tap(tester, find.text(t('save')));
    expect(find.text(t('raTimeError')), findsOneWidget);
    expect(radio.saves, 0);
    await tester.enterText(fields.last, '0800');
    await tap(tester, find.byType(RSwitch).at(1));
    await tap(tester, find.text(t('save')));
    expect(radio.policy['end'], 480);
    expect(radio.policy['mode'], 'all');
    expect(find.text(t('raSaved')), findsOneWidget);
    await tap(tester, find.byType(RSwitch).first);
    await tap(tester, find.text(t('save')));
    expect(radio.policy['mode'], 'off');
  });
  testWidgets('Android notification permission is separate from opt-in', (
    tester,
  ) async {
    locale.value = 'en';
    final radio = Station()..enabled = false;
    await settings(tester, radio);
    expect(find.text(t('raBlocked')), findsOneWidget);
    await tap(tester, find.text(t('raSettings')));
    expect(radio.calls, ['settings']);
    expect(radio.saves, 0);
  });
  testWidgets('unread badge updates only for a connected selected station', (
    tester,
  ) async {
    final radio = Station();
    var opens = 0;
    await pumpScreen(
      tester,
      RPage(children: [RadioShortcut(radio, () => opens++)]),
      theme: Brightness.light,
    );
    void event(bool own) => radio.handlers['lora']!({
      'selected': true,
      'state': 'connected',
      'own': own,
      'unread': 4,
    });
    event(false);
    await tester.pump();
    expect(find.text(t('radioChat')), findsNothing);
    event(true);
    await tester.pumpAndSettle();
    expect(find.text('4'), findsOneWidget);
    await tap(tester, find.text(t('radioChat')));
    expect(opens, 1);
    await tester.pumpWidget(const SizedBox());
    expect(radio.handlers, isEmpty);
  });
  testWidgets(
    'only explicitly viewed messages are marked and history retains draft',
    (tester) async {
      final radio = Station();
      await pumpScreen(
        tester,
        RadioArrivalView(radio, () {}),
        theme: Brightness.dark,
      );
      await tester.pumpAndSettle();
      expect(find.text('NECITITE · 4'), findsOneWidget);
      await expectGolden(tester, 'meshtastic', 'unread', Brightness.dark);
      await tap(tester, find.text('#0  /  Mara · !0000007b'));
      expect(radio.receipts, isEmpty);
      await tap(tester, find.text(t('raRead', {'n': 2})));
      expect(radio.receipts, unorderedEquals(['local1', 'local2']));
      expect(find.text('NECITITE · 2'), findsOneWidget);
      await tester.enterText(find.byType(EditableText), 'Plec acum');
      await tap(tester, find.text(t('raArchive')));
      expect(find.text(t('archiveEmpty')), findsOneWidget);
      await tap(tester, find.text(t('close')));
      expect(find.text('Plec acum'), findsOneWidget);
    },
  );
  testWidgets('disconnected tap still offers encrypted history', (
    tester,
  ) async {
    final radio = Station()..offline = true;
    await pumpScreen(
      tester,
      RadioArrivalView(radio, () {}),
      theme: Brightness.light,
    );
    await tester.pumpAndSettle();
    expect(find.text(t('loraOff')), findsOneWidget);
    await tap(tester, find.text(t('raArchive')));
    expect(find.text(t('archiveEmpty')), findsOneWidget);
  });
}
