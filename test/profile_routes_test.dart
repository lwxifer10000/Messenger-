import 'package:flutter_test/flutter_test.dart';
import 'package:ripplo/core/app_state.dart' show SecurityProfile;
import 'package:ripplo/core/messenger_core.dart';
import 'package:ripplo/data/app_database.dart';
import 'package:ripplo/routing/delivery_speed.dart';
import 'internet_routes_test.dart' show StableMesh;
import 'simplex_test.dart' show MailboxGateway, Mailbox, phone, pair;
import 'core_msgs_test.dart' show nodes, waitFor, pause;

void main() {
  setUp(nodes.clear);
  test(
    'all off queues even with a local peer, another profile restores SMP',
    () async {
      final x = Mailbox(), y = Mailbox();
      x.other = y;
      y.other = x;
      final (a, b) = await pair(x, y);
      final m = a.core.mobile;
      for (final path in DeliveryPath.values) {
        await m.configureProfile(
          SecurityProfile.balanced,
          path: path,
          on: false,
        );
      }
      expect(m.allOff, true);
      final msg = await a.core.sendText(b.id, 'queued while all disabled');
      await waitFor(() => msg.waiting);
      await pause(250);
      expect(await a.core.db.isQueued(msg.id), true);
      expect(b.state.msgs(a.id)?.any((v) => v.text == msg.text), isNot(true));
      a.mesh.offline = b.mesh.offline = true;
      a.state.neighbors.clear();
      b.state.neighbors.clear();
      await a.core.changeSecurityProfile(SecurityProfile.performance);
      await waitFor(() => msg.status == 'delivered', 12000);
      expect(msg['deliveryRoute'], 'smp');
      expect(
        b.state.msgs(a.id)!.where((v) => v.text == msg.text),
        hasLength(1),
      );
      await a.core.changeSecurityProfile(SecurityProfile.balanced);
      expect(m.allOff, true);
      expect(x.running, false);
    },
  );
  const paths = DeliveryPath.values;
  test('all 24 selections round-trip through the encrypted database', () async {
    final a = await phone('Ana', Mailbox());
    final core = a.core;
    final mobile = core.mobile;
    for (final profile in SecurityProfile.values) {
      await core.changeSecurityProfile(profile);
      for (var mask = 0; mask < 8; mask++) {
        for (final path in paths) {
          await mobile.configureProfile(
            profile,
            path: path,
            on: (mask & (1 << path.index)) != 0,
          );
        }
        final rows =
            await core.db.get('kv', 'smpFallback/${a.id}/profileRoutes2')
                as Map;
        expect(mobile.allOff, mask == 0);
        expect(mobile.simplexOn, mask.isOdd);
        expect(mobile.nostrEnabled, mask & 2 != 0);
        expect(mobile.brambleEnabled, mask & 4 != 0);
        for (final p in SecurityProfile.values) {
          for (final path in paths) {
            final expected = p != profile || (mask & (1 << path.index)) != 0;
            expect(mobile.protocolOn(p, path), expected);
            expect(rows[p.name][path.name], expected);
          }
        }
      }
    }
  });
  for (final p in SecurityProfile.values) {
    for (var mask = 0; mask < 8; mask++) {
      final on = {
        for (final path in paths)
          if (mask & (1 << path.index) != 0) path,
      };
      test('${p.name} mask $mask, eligibility before scoring', () {
        final policy = RoutePolicy(p, on);
        final speed = DeliverySpeed();
        final strict = p == SecurityProfile.maximum;
        List<DeliveryPath> eligible(
          Set<DeliveryPath> available, {
          bool tor = true,
          bool ready = true,
        }) => speed.rank(
          'peer',
          paths.where(
            (path) => policy.allows(
              path,
              authorized: available.contains(path),
              viaTor: tor,
              torReady: ready,
            ),
          ),
          1000,
          profile: p,
        );
        for (final path in paths) {
          speed.start('peer', 'm', path, 0);
          speed.confirmed('peer', 'm', path, 900 - 350 * path.index);
          expect(eligible({path}), on.contains(path) ? [path] : isEmpty);
        }
        expect(eligible(paths.toSet()), on.toList().reversed.toList());
        expect(eligible({}), isEmpty);
        expect(eligible(paths.toSet(), ready: false), isEmpty);
        expect(
          eligible(paths.toSet(), tor: false),
          strict ? isEmpty : hasLength(on.length),
        );
      });
    }
  }
  test(
    'fresh install, independent changes, restart, reset and migration',
    () async {
      final mesh = StableMesh(), store = MemoryRawStore();
      final a = await phone('Ana', Mailbox(), device: mesh, storage: store);
      final m = a.core.mobile;
      const balanced = SecurityProfile.balanced,
          performance = SecurityProfile.performance,
          maximum = SecurityProfile.maximum;
      expect(a.state.settings.profile, balanced);
      final key = 'smpFallback/${a.id}/profileRoutes2';
      final rows = await a.core.db.get('kv', key) as Map;
      for (final p in SecurityProfile.values) {
        expect((rows[p.name] as Map).values, everyElement(true));
        for (final path in paths) {
          expect(m.protocolOn(p, path), true);
        }
      }
      await m.configureProfile(maximum, path: DeliveryPath.nostr, on: false);
      await m.configureProfile(balanced, path: DeliveryPath.briar, on: false);
      await m.configureProfile(
        performance,
        path: DeliveryPath.simplex,
        on: false,
      );
      expect(m.nostrEnabled, true);
      expect(m.brambleEnabled, false);
      await a.core.close();
      Future<Core> restart() async {
        final core = Core(
          mesh: mesh,
          raw: store,
          notifier: (_) {},
          mobileFactory: () async => Mailbox(),
          torGateway: MailboxGateway(),
        );
        await core.init();
        addTearDown(core.close);
        return core;
      }

      final b = await restart();
      expect(b.mobile.protocolOn(maximum, DeliveryPath.nostr), false);
      expect(b.mobile.brambleEnabled, false);
      expect(b.mobile.simplexOn, true);
      await b.changeSecurityProfile(performance);
      expect(b.mobile.simplexOn, false);
      expect(b.mobile.brambleEnabled, true);
      await b.mobile.configureProfile(performance);
      expect(b.mobile.simplexOn, true);
      expect(b.mobile.protocolOn(balanced, DeliveryPath.briar), false);
      expect(b.mobile.protocolOn(maximum, DeliveryPath.nostr), false);
      await b.db.del('kv', key);
      await b.db.put('kv', 'smpFallback/${a.id}/autoRoutesV1', {
        'nostr': false,
      });
      await b.db.put('kv', 'smpFallback/${a.id}', false);
      await b.close();
      final c = await restart();
      for (final p in SecurityProfile.values) {
        expect(c.mobile.protocolOn(p, DeliveryPath.simplex), false);
        expect(c.mobile.protocolOn(p, DeliveryPath.nostr), false);
        expect(c.mobile.protocolOn(p, DeliveryPath.briar), true);
      }
    },
  );
  test(
    'near ties sticky, large advantage wins, deadlines depend on profile',
    () {
      final s = DeliverySpeed();
      void receipt(DeliveryPath p, int ms) {
        s.start('peer', 'm', p, 0);
        s.confirmed('peer', 'm', p, ms);
      }

      receipt(DeliveryPath.nostr, 960);
      receipt(DeliveryPath.simplex, 1000);
      expect(s.rank('peer', paths.take(2), 1500).first, DeliveryPath.simplex);
      expect(
        s
            .rank(
              'peer',
              paths.take(2),
              1500,
              profile: SecurityProfile.performance,
            )
            .first,
        DeliveryPath.nostr,
      );
      final times = [
        for (final p in SecurityProfile.values)
          s.deadline('peer', DeliveryPath.nostr, 1500, p),
      ];
      expect(times[0], lessThan(times[1]));
      expect(times[1], lessThan(times[2]));
      expect(s.estimate('peer', DeliveryPath.nostr, 400000), isNull);
    },
  );
}
