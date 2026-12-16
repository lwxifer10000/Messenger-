import 'dart:async';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ripplo/mesh/native_mesh_bridge.dart';
import 'package:ripplo/translations.dart';
import 'package:ripplo/ui/components/radio_health.dart';
import 'package:ripplo/ui/shared_widgets.dart';
import 'support/pump_screen.dart';

class _Station implements Mesh {
  final last = DateTime(2026, 1, 14, 15, 20).millisecondsSinceEpoch;
  late LoraStatus status = waiting();
  void Function(Map<String, Object?>)? radioEvent;
  LoraStatus waiting({bool paused = false}) => LoraStatus.fromJson({
    'state': 'waiting',
    'selected': true,
    'recovery': {
      'failures': 1,
      'drops': 3,
      'reconnects': 2,
      'searchProfile': 'saver',
      'lastIssue': 'bluetooth_off',
      'issueAt': last,
      'retryAt': last + (paused ? 1800000 : 300000),
      'ticket': paused ? '13' : '12',
      'paused': paused,
    },
  });
  @override
  Future<LoraStatus> loraStatus() async => status;
  @override
  Unsub on(String event, void Function(Map<String, Object?>) cb) {
    expect(event, 'lora');
    radioEvent = cb;
    return () => radioEvent = null;
  }

  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

Future<void> _showHealth(
  WidgetTester tester,
  _Station station,
  Future<bool> Function(String) pause,
  Future<bool> Function(String) retry,
) async {
  await pumpScreen(
    tester,
    RSheet(
      onDismiss: () {},
      children: [
        RSheetTitle(t('radioHealth')),
        RSheetText(t('radioHealthInfo')),
        RadioHealthView(station, retry, station.status, pause: pause),
        RSheetActions(
          children: [
            RBtn(text: t('close'), kind: RBtnKind.ghost, onTap: () {}),
          ],
        ),
      ],
    ),
    theme: Brightness.dark,
  );
  await tester.pumpAndSettle();
}

void main() {
  setUpAll(setUpGoldens);
  setUp(() => locale.value = 'ro');
  test('native pause sends only a valid recovery ticket, once', () async {
    const channel = MethodChannel('ripplo/mesh', JSONMethodCodec());
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final calls = <MethodCall>[];
    messenger.setMockMethodCallHandler(channel, (c) async {
      calls.add(c);
      return {'accepted': c.arguments['ticket'] == '12'};
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    final bridge = MeshBridge();
    for (final key in ['', 'bad', '-2', '0']) {
      expect(await bridge.pauseConnection(key), isFalse);
    }
    expect(calls, isEmpty);
    expect(await bridge.pauseConnection('12'), isTrue);
    expect(calls.single.method, 'loraPauseConnection');
    expect(calls.single.arguments, {'ticket': '12'});
    expect(await bridge.pauseConnection('11'), isFalse);
  });
  test('missing and malformed power status stay compatible', () {
    for (final raw in [
      null,
      {},
      {'reconnects': -1, 'searchProfile': true, 'paused': true, 'retryAt': -50},
    ]) {
      final data = RadioHealth.parse(raw);
      expect(data.searchProfile, isEmpty);
      expect(data.reconnects, 0);
      expect(data.paused, isFalse);
    }
  });

  testWidgets('automatic search profile, pause and immediate resume', (
    tester,
  ) async {
    final station = _Station();
    final actions = <String>[];
    await _showHealth(
      tester,
      station,
      (key) async {
        actions.add('pause/$key');
        station.status = station.waiting(paused: true);
        return true;
      },
      (key) async {
        actions.add('resume/$key');
        station.status = const LoraStatus(state: 'scanning');
        return true;
      },
    );
    expect(actions, isEmpty);
    expect(find.text(t('radioProfile_saver')), findsOneWidget);
    expect(find.text(t('radioRestored')), findsOneWidget);
    expect(find.text(t('radioBluetoothHint')), findsOneWidget);
    await expectGolden(tester, 'meshtastic', 'power', Brightness.dark);
    await tester.tap(find.text(t('radioPause')));
    await tester.pumpAndSettle();
    expect(actions, ['pause/12']);
    expect(find.textContaining('15:50:00'), findsOneWidget);
    expect(find.text(t('radioPause')), findsNothing);
    expect(find.text(t('radioPauseHint')), findsOneWidget);
    await tester.tap(find.text(t('radioResume')));
    await tester.pumpAndSettle();
    expect(actions, ['pause/12', 'resume/13']);
    expect(find.text(t('loraSearching')), findsOneWidget);
    expect(find.text(t('radioResume')), findsNothing);
  });
  testWidgets('a late response cannot overwrite a live connection', (
    tester,
  ) async {
    final station = _Station();
    final pending = Completer<bool>();
    var calls = 0;
    await _showHealth(tester, station, (ticket) {
      calls++;
      return pending.future;
    }, (ticket) async => false);
    await tester.tap(find.text(t('radioPause')));
    await tester.pump();
    await tester.tap(find.text(t('radioPause')));
    await tester.pump();
    expect(calls, 1);
    station.radioEvent!({
      'state': 'connected',
      'recovery': {'searchProfile': 'quiet', 'drops': 1, 'reconnects': 1},
    });
    pending.complete(false);
    await tester.pumpAndSettle();
    expect(find.text(t('radioProfile_quiet')), findsOneWidget);
    expect(find.text(t('loraConnected')), findsOneWidget);
    expect(find.text(t('radioPause')), findsNothing);
    expect(find.text(t('radioTryChanged')), findsNothing);
  });
}
