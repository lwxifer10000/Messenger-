// Run separately with flutter test tool/network_handover_test.dart.
// Real Messenger routing/receipt logic, in-memory transports and dev Signal.
// A new mobile generation models Android replacing the route. No RAT speeds
// or RF conditions are implied by the mobile generation names.
import 'package:flutter/foundation.dart' show debugPrint;
import 'package:flutter_test/flutter_test.dart';

import '../test/core_msgs_test.dart' hide main;
import '../test/simplex_test.dart' show Mailbox, pair, path;

void main() {
  for (final (source, target) in [
    ('wifi', 'mobile'),
    ('bt', 'mobile'),
    ('wifi+bt', 'mobile'),
    ('mobile', 'wifi'),
    ('mobile', 'bt'),
    ('wifi', 'bt'),
    ('bt', 'wifi'),
    ('wifi', 'offline-mobile'),
    ('bt', 'offline-mobile'),
    ('mobile', 'offline-mobile'),
    ('2G', '3G'),
    ('3G', '4G'),
    ('4G', '5G'),
    ('5G', '4G'),
    ('wifiA', 'wifiB'),
    ('mobileA', 'mobileB'),
    ('wifi', 'burst'),
  ]) {
    test('route $source to $target', () async {
      nodes.clear();
      // Independent, uniquely addressed phone pairs. Only events for the
      // endpoint being moved advance its Android network generation.
      Future<void> run(int side) async {
        final x = Mailbox(), y = Mailbox();
        x.other = y;
        y.other = x;
        final (a, b) = await pair(x, y);
        for (final u in [a, b]) {
          u.core.timing.addAll({
            'smpPoll': 12,
            'smpBackground': 24,
            'resendGap': 10,
            'resend': 120,
            'smpReview': 400,
          });
          await u.core.saveSettings({'readReceipts': true});
        }
        var epoch = 1;
        Future<void> move(String name, int side) async {
          final local = name.startsWith('wifi') || name == 'bt';
          final kind = name == 'bt' || name == 'none'
              ? 'none'
              : local
              ? 'wifi'
              : 'mobile';
          for (final (u, other) in [(a, b), (b, a)]) {
            u.mesh.offline = !local;
            if (local) {
              u.mesh.neighbors.add(other.mesh.node);
            } else {
              u.mesh.neighbors.remove(other.mesh.node);
            }
            u.core.onNeighbor({
              'node': other.mesh.node,
              'up': local,
              'medium': name == 'bt' ? 'ble' : 'lan',
              'kbps': name == 'bt' ? 300 : 1000,
            });
          }
          final moving = [if (side != 1) a, if (side != 0) b];
          if (name == 'wifi+bt') {
            for (final u in [a, b]) {
              u.state.neighbors.single['links'] = [
                {'medium': 'lan'},
                {'medium': 'ble'},
              ];
            }
          }
          if (name == 'burst') {
            for (final k in ['none', 'wifi', 'mobile', 'none']) {
              epoch++;
              for (final u in moving) {
                path(u, k, epoch);
              }
            }
          }
          epoch++;
          for (final u in moving) {
            path(u, kind, epoch);
          }
          await waitFor(
            () => moving.every((u) => u.core.internet.generation == epoch),
            2500,
          );
          if (local) {
            await waitFor(
              () => [
                a,
                b,
              ].every((u) => u.state.neighbors.any((n) => n['card'] != null)),
              2500,
            );
          }
        }

        // After the initial Wi-Fi setup, 51 alternating rounds exercise
        // 101 Wi-Fi/mobile switches for each moving endpoint.
        final rounds = source == 'wifi' && target == 'mobile' ? 51 : 20;
        final delays = <int>[];
        for (var i = 0; i < rounds; i++) {
          // Stationary endpoint keeps validated Wi-Fi when the local link drops.
          if (i == 0 && side != 2) {
            path(side == 0 ? b : a, 'wifi', ++epoch);
          }
          await move(source, side);
          final gap = target == 'offline-mobile';
          if (gap) await move('none', side);
          final label = 'test-$i';
          final m = gap ? await a.core.sendText(b.id, label) : null;
          if (m != null) {
            expect(m.status, isNot('delivered'));
            expect(await a.core.db.isQueued(m.id), isTrue);
          }
          final sw = Stopwatch()..start();
          await move(gap ? 'mobile' : target, side);
          final msg = m ?? await a.core.sendText(b.id, label);
          await waitFor(() => msg.status == 'delivered', 4500).catchError((
            Object error,
            StackTrace trace,
          ) {
            debugPrint(
              'round $i, delivery timeout, saved ${b.state.msgs(a.id)?.length}, state ${msg.status}',
            );
            Error.throwWithStackTrace(error, trace);
          });
          delays.add(sw.elapsedMilliseconds);
          expect(await b.core.db.hasMsg('${a.id}.${msg.id}'), isTrue);
          expect(await a.core.db.isQueued(msg.id), isFalse);
          expect(msg['readByPeer'], isNot(true));
          b.core.markRead(a.id);
          await waitFor(() => msg['readByPeer'] == true, 4000).catchError((
            Object error,
            StackTrace trace,
          ) {
            debugPrint('round $i, read timeout, route ${msg['deliveryRoute']}');
            Error.throwWithStackTrace(error, trace);
          });
        }
        // Flush delayed SMP copies after BLE delivery and verify that the
        // local row and the relay row did not produce two conversation items.
        await move('mobile', 2);
        await waitFor(
          () => a.core.mobile.available(b.id) && b.core.mobile.available(a.id),
        );
        for (final u in [a, b]) {
          await u.core.mobile.sync();
          await u.core.queue;
        }
        expect(
          b.state
              .msgs(a.id)!
              .where((m) => m.from == a.id && m.text!.startsWith('test-'))
              .map((m) => m.text),
          [for (var i = 0; i < rounds; i++) 'test-$i'],
        );
        expect(a.state.outbox, isEmpty);
        debugPrint(
          '$source -> $target side=$side saved=$rounds delivered=$rounds read=$rounds ms=$delays',
        );
      }

      await Future.wait([run(0), run(1), run(2)]);
    }, timeout: const Timeout(Duration(seconds: 90)));
  }
}
