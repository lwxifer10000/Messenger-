import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ripplo/crypto/database_vault.dart';
import 'package:ripplo/data/app_database.dart';
import 'package:ripplo/data/bluetooth_references.dart';
import 'package:ripplo/translations.dart';
import 'package:ripplo/ui/components/bluetooth_radar.dart';
import 'package:ripplo/ui/components/friend_dial.dart';
import 'proximity_test.dart' show proximity, gps, nearbyScene;
import 'support/fixtures.dart';
import 'support/pump_screen.dart';

void main() {
  setUpAll(setUpGoldens);
  const key = (profile: 'alice', peer: 'bob', addedAt: 2);
  const ref = (automatic: true, dbm: -70);
  Db database(MemoryRawStore raw) => Db(raw, Vault(List.filled(32, 7)));

  test(
    'encrypted reference survives a restart and is isolated by profile and contact',
    () async {
      final raw = MemoryRawStore();
      final refs = BluetoothReferences(database(raw));
      await refs.save(key, ref);
      final rows = await raw.all('kv');
      expect(rows, hasLength(1));
      expect(String.fromCharCodes(rows.single.$2), isNot(contains('alice')));
      final reopened = BluetoothReferences(database(raw));
      expect(await reopened.load(key), ref);
      expect(
        await reopened.load((profile: 'other', peer: 'bob', addedAt: 2)),
        isNull,
      );
      expect(
        await reopened.load((profile: 'alice', peer: 'bob', addedAt: 5)),
        isNull,
      );
      expect(
        await reopened.load((profile: 'alice', peer: 'carol', addedAt: 2)),
        isNull,
      );
      await reopened.forget('bob');
      expect(await refs.load(key), isNull);
    },
  );

  test(
    'forget follows unfinished writes, corrupt references are never applied',
    () async {
      final raw = MemoryRawStore();
      final refs = BluetoothReferences(database(raw));
      await Future.wait([refs.save(key, ref), refs.forget('bob')]);
      expect(await refs.load(key), isNull);
      await expectLater(
        refs.save(key, (dbm: 0, automatic: false)),
        throwsArgumentError,
      );
      await database(raw).put('kv', 'btReference/bob', {
        'v': 1,
        'profile': 'alice',
        'contact': 2,
        'dbm': -200,
        'automatic': true,
      });
      expect(await refs.load(key), isNull);
      await refs.save(key, ref);
      expect(await refs.load(key), ref);
    },
  );

  test(
    'constant Bluetooth power alone and duplicate RTT results never imply one metre',
    () {
      final r = SignalRange();
      for (var i = 1; i <= 12; i++) {
        r.add({'age': 1200, 'rssi': -81, 'sample': i}, allowRtt: true);
      }
      expect(r.reference, isNull);
      expect(r.meters, 10);
      for (var i = 0; i < 6; i++) {
        r.add({
          'age': 1000,
          'rssi': -81,
          'sample': 13,
          'distanceMm': 2000,
        }, allowRtt: true);
      }
      expect(r.reference, isNull);
      for (var i = 14; i < 20; i++) {
        r.add({'age': 1000, 'rssi': -81, 'sample': i, 'distanceMm': 2000});
      }
      expect(r.reference, isNull);
    },
  );

  test(
    'three consistent independent distances calibrate even while both phones move',
    () {
      final r = SignalRange();
      for (final (i, mm, db) in [
        (1, 2000, -77),
        (2, 3000, -80),
        (3, 5000, -85),
      ]) {
        r.add({
          'age': 1100,
          'rssi': db,
          'sample': i,
          'distanceMm': mm,
        }, allowRtt: true);
      }
      expect(r.reference, ref);
      expect(r.automatic, isTrue);
      r.clear();
      r.restore(ref);
      expect(r.meters, isNull);
      r.add({'age': 1000, 'rssi': -92, 'sample': 4});
      expect(r.meters, 10);
    },
  );

  test(
    'rejects unstable, stale and implausible distances, never overwrites manual power',
    () {
      var now = 0;
      final r = SignalRange(nowMs: () => now);
      void feed(int mm, int db) {
        now += 1200;
        r.add({
          'age': 500,
          'rssi': db,
          'sample': now,
          'distanceMm': mm,
        }, allowRtt: true);
      }

      for (final mm in [0, -5, 1000, 16000, 2000, 11000, 3000]) {
        feed(mm, -81);
      }
      expect(r.reference, isNull);
      now += 33000;
      feed(3000, -81);
      expect(r.reference, isNull);
      r.beginCalibration(3);
      for (var i = 0; i < 5; i++) {
        feed(6500, -81);
      }
      expect(r.reference, (dbm: -71, automatic: false));
      for (var i = 0; i < 5; i++) {
        feed(6500, -81);
      }
      expect(r.reference, (dbm: -71, automatic: false));
      expect(r.meters, closeTo(3, .2));
    },
  );

  testWidgets(
    'without tapping calibration, restart, restore and reset per known contact',
    (tester) async {
      final sc = scene('chats-list');
      final state = sc.state;
      nearbyScene(sc);
      state.contact(kBobId)!['ik'] = 'bobKey';
      state.neighbors.first['card'] = {'id': kBobId, 'ik': 'bobKey'};
      state.contact(kCarolId)!['ik'] = 'carolKey';
      state.neighbors[1]['card'] = {'id': kCarolId, 'ik': 'different'};
      state.insecureStorage = true;
      expect(referenceKey(state, 'one', kBobId), isNull);
      state.insecureStorage = false;
      final key = referenceKey(state, 'one', kBobId)!;
      expect(referenceKey(state, 'two', kCarolId), isNull);
      final raw = MemoryRawStore();
      final platform = tester.binding.defaultBinaryMessenger;
      var seq = 0, bursts = 0;
      platform.setMockMethodCallHandler(gps, (call) async {
        expect(call.method, isNot('current'));
        return true;
      });
      platform.setMockMethodCallHandler(proximity, (call) async {
        if (call.method != 'sample') return null;
        final calibrate = call.arguments['calibrate'] as List?;
        if (calibrate != null) {
          expect(calibrate, ['one']);
          bursts++;
        }
        return {
          'one': {
            'age': 1100,
            'sample': ++seq,
            'rssi': -77,
            if (calibrate != null) 'distanceMm': 2000,
          },
          'two': {
            'age': 1100,
            'sample': ++seq,
            'rssi': -97,
            'distanceMm': 3000,
          },
        };
      });
      Future<void> start() async {
        await pumpScreen(
          tester,
          SingleChildScrollView(
            child: BluetoothRadar(
              state: state,
              radar: true,
              active: true,
              showCompass: () {},
              references: BluetoothReferences(database(raw)),
            ),
          ),
          theme: Brightness.dark,
          scene: sc,
        );
        await tester.pumpAndSettle();
      }

      double? metres() =>
          tester.widget<FriendDial>(find.byType(FriendDial)).proximity;
      await start();
      for (var i = 0; i < 5; i++) {
        await tester.pump(const Duration(milliseconds: 1200));
      }
      await tester.pumpAndSettle();
      expect(bursts, 3);
      expect(metres(), closeTo(2, .1));
      expect(await BluetoothReferences(database(raw)).load(key), ref);
      await tester.pumpWidget(const SizedBox());
      await start();
      await tester.pump(const Duration(milliseconds: 1200));
      expect(bursts, 3);
      expect(metres(), closeTo(2, .1));
      final contact = find.text(state.contact(kBobId)!.name);
      await tester.ensureVisible(contact);
      await tester.tap(contact);
      await tester.pumpAndSettle();
      expect(find.text(t('btStored')), findsOneWidget);
      expect(find.text(t('btAutomatic')), findsOneWidget);
      final reset = find.text(t('btReset'));
      await tester.ensureVisible(reset);
      await tester.tap(reset);
      await tester.pumpAndSettle();
      expect(metres(), greaterThan(6));
      expect(await BluetoothReferences(database(raw)).load(key), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );
}
