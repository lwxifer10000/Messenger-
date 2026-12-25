import 'package:flutter_test/flutter_test.dart';
import 'package:ripplo/core/app_state.dart';
import 'package:ripplo/core/live_position.dart';
import 'package:ripplo/ui/components/location_sensors.dart';
import 'package:ripplo/ui/views/find_friend_view.dart';
import 'package:ripplo/util/js_compat.dart' as js;
import 'core_msgs_test.dart' hide main;

void main() {
  setUp(nodes.clear);
  testWidgets('receiver clock changes preserve age and duplicate ACK', (
    tester,
  ) async {
    const epoch = 10000000;
    const point = {'ts': epoch, 'lat': 45.0, 'lon': 27.0, 'accuracy': 6};
    for (final jump in [-3600000, 3600000]) {
      var ticks = 0;
      final pins = LivePositions(() {}, elapsedMs: () => ticks);
      expect(pins.receive('a', 'i', point, epoch + 5000), true);
      ticks = 1000;
      final local = epoch + jump + 6000;
      expect(pins.get('a', 'i', local)?.timestamp, local - 6000);
      expect(pins.receive('a', 'i', point, local, clockOffset: -jump), false);
      expect(pins.matches('a', 'i', point, local), true);
      ticks = 25000;
      expect(pins.matches('a', 'i', point, local), false);
      pins.clear();
    }
  });
  test('wall clock rollback uses elapsed time until Android resyncs', () {
    final clock = LiveClock();
    expect(clock.offset(10000000, null), 0);
    expect(clock.offset(6400000, null), closeTo(3600000, 1000));
    expect(clock.offset(6400000, 5000), 5000);
  });
  testWidgets('a duplicate cannot renew an expired or withdrawn fix', (
    tester,
  ) async {
    int ticks = 0;
    final pins = LivePositions(() {}, elapsedMs: () => ticks);
    final body = {'ts': 1000, 'lat': 45, 'lon': 27, 'accuracy': 6};
    expect(pins.receive('a', 'i', body, 1000), true);
    expect(pins.receive('a', 'i', body, 2000), false);
    expect(pins.matches('a', 'i', body, 2000), true);
    expect(pins.matches('a', 'i', {...body, 'lon': 28}, 2000), false);
    expect(pins.matches('a', 'other', body, 2000), false);
    ticks = 30000;
    expect(pins.matches('a', 'i', body, 31000), false);
    pins.receive('a', 'i', {'ts': 2000, 'stop': true}, 2000);
    expect(pins.matches('a', 'i', body, 2001), false);
    pins.clear();
  });
  test(
    'LAN shares a fresh encrypted fix only with the selected chat then removes it',
    () async {
      final a = await user('Ari'), b = await user('Ben');
      addTearDown(a.core.close);
      addTearDown(b.core.close);
      connect(a.mesh, b.mesh);
      await a.core.addContactFromLink(b.link);
      await unlock(a, b);
      await waitFor(() => a.state.neighbors.any((n) => n['card'] != null));
      final id = a.state.contact(b.id)!.ik!;
      final peer = b.state.contact(a.id)!.ik!;
      final rows = (await b.core.db.msgs(a.id)).length;
      final ts = js.now();
      const point = (lat: 44.01, lon: 26.0, accuracy: 4);
      expect(
        await a.core.sharePosition(
          b.id,
          'wrong',
          active: () => true,
          timestamp: ts,
          point: point,
        ),
        false,
      );
      expect(
        await a.core.sharePosition(
          b.id,
          id,
          active: () => false,
          timestamp: ts,
          point: point,
        ),
        false,
      );
      expect(
        await a.core.sharePosition(
          b.id,
          id,
          active: () => true,
          timestamp: ts,
          point: point,
        ),
        true,
      );
      final fix = await waitFor(
        () => b.state.livePositions.get(a.id, peer, js.now()),
        4000,
      );
      expect(fix.lat, point.lat);
      expect(
        await a.core.sharePosition(
          b.id,
          id,
          active: () => true,
          timestamp: ts + 1,
        ),
        true,
      );
      await waitFor(
        () => b.state.livePositions.get(a.id, peer, js.now()) == null,
        4000,
      );
      expect((await b.core.db.msgs(a.id)).length, rows);
    },
  );
  testWidgets('fix deadline, identity, order, invalid samples and stop', (
    tester,
  ) async {
    final pins = LivePositions(() {});
    const ts = 12345678;
    void sample(int time, double x) => pins.receive('a', 'identity', {
      'ts': time,
      'lat': x,
      'lon': 12,
      'accuracy': 7,
    }, ts);
    sample(ts - 30000, 1);
    sample(ts + 3001, 1);
    sample(ts, 91);
    sample(ts, double.nan);
    expect(pins.get('a', 'identity', ts), isNull);
    sample(ts, 10);
    sample(ts - 1, 12);
    expect(pins.get('a', 'other', ts), isNull);
    expect(pins.get('a', 'identity', ts)?.lat, 10);
    pins.receive('a', 'identity', {'ts': ts, 'stop': true}, ts);
    sample(ts, 2);
    expect(pins.get('a', 'identity', ts), isNull);
    sample(ts + 2, 3);
    await tester.pump(const Duration(seconds: 31));
    expect(pins.get('a', 'identity', ts), isNull);
    pins.clear();
  });
  test(
    'direct contacts sorted by distance, hidden and pending peers excluded',
    () {
      final s = RipploState();
      addTearDown(s.dispose);
      final chats = <Chat>[];
      for (final (i, id) in [
        'far',
        'near',
        'hidden',
        'pending',
        'archived',
      ].indexed) {
        s.contacts[id] = {
          'id': id,
          'ik': id,
          'name': id,
          if (id == 'pending') 'request': 'in',
        };
        chats.add(
          Chat(
            s.map({
              'id': id,
              'type': 'direct',
              'vaultHidden': id == 'hidden',
              'archived': id == 'archived',
            }),
          ),
        );
        s.livePositions.receive(id, id, {
          'lat': i == 0 ? 44.1 : 44.001,
          'lon': 26,
          'accuracy': 4,
          'ts': js.now(),
        }, js.now());
      }
      expect(livePins(s, chats, ChatPoint.checked(44, 26)).map((p) => p.name), [
        'near',
        'far',
      ]);
    },
  );
}
