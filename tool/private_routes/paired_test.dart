import 'dart:convert';
import 'package:ripplo/core/app_state.dart';
import 'dart:io';
import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:ripplo/routing/private_routes.dart';
import 'laboratory_routes.dart';
import '../../test/simplex_test.dart' show Mailbox, phone;
import '../../test/internet_routes_test.dart' show StableMesh;
import '../../test/core_msgs_test.dart' hide main;

// Two cores, real TLS, real local Nostr relay, two simulated adapters and synthetic Signal bridge.
// Never use credentials, production transports or private data in this test.
class _TestMesh extends StableMesh {
  @override
  bool get devCrypto => false;
  @override
  Future<Uint8List> signalSeal(String tag, Uint8List plaintext) async {
    final b = await super.signalSeal(tag, plaintext);
    b[0] = 1;
    return b;
  }

  @override
  Future<({String tag, Uint8List ik, Uint8List plaintext})> signalOpen(
    Uint8List payload,
  ) => super.signalOpen(Uint8List.fromList(payload)..[0] = 0xee);
}

void main() {
  setUp(nodes.clear);
  for (var round = 1; round <= 3; round++) {
    test(
      'round $round · transport submission, receipt, queue and disconnect',
      () async {
        final fixture = await Process.start('python3', [
          '-B',
          'tool/private_routes/fixture.py',
        ]);
        addTearDown(() {
          fixture.kill();
        });
        final pin = await fixture.stdout
            .transform(utf8.decoder)
            .transform(const LineSplitter())
            .first;
        String code(String token, String routes) =>
            'mr1/$pin/${token * 64}/$routes';
        final p = LaboratoryRoutes.parse(code('a', 'session,briar,nostr'));
        final q = LaboratoryRoutes.parse(code('b', 'session,briar,nostr'));
        addTearDown(p.close);
        addTearDown(q.close);
        for (final route in PrivateRoute.values) {
          final data = Uint8List.fromList([42, route.index]);
          expect(await p.submit(data, () => true, offset: route.index), route);
          var count = 0;
          for (var i = 0; i < 2; i++) {
            await q.read(route, () => true, (bytes) async {
              expect(bytes, data);
              count++;
              return true;
            });
          }
          expect(count, 1);
        }
        final wrong = LaboratoryRoutes.parse(
          code('a', 'session').replaceFirst(pin, '0' * 64),
        );
        expect(await wrong.submit(Uint8List(1), () => true), isNull);
        wrong.close();
        final stalled = LaboratoryRoutes.parse(code('c', 'session,briar'));
        final waiting = Future.wait([
          for (final route in stalled.routes)
            stalled.submit(Uint8List(1), () => true, reply: route),
        ]);
        await fixture.stderr
            .transform(utf8.decoder)
            .transform(const LineSplitter())
            .asBroadcastStream()
            .where((line) => line == 'stalled')
            .take(2)
            .drain<void>()
            .timeout(const Duration(seconds: 5));
        stalled.close();
        expect(await waiting.timeout(const Duration(seconds: 3)), [null, null]);
        final x = Mailbox(), y = Mailbox();
        x.other = y;
        y.other = x;
        final a = await phone('A', x, device: _TestMesh()),
            b = await phone('B', y, device: _TestMesh());
        await a.core.addContactFromLink(b.link);
        await unlock(a, b);
        connect(a.mesh, b.mesh);
        await waitFor(() => a.state.neighbors.any((n) => n['card'] != null));
        for (final u in [a, b]..sort((x, y) => x.id.compareTo(y.id))) {
          await u.core.mobile.enable(await u.core.mobile.policy());
        }
        await waitFor(
          () => a.core.mobile.available(b.id) && b.core.mobile.available(a.id),
        );
        a.mesh.offline = b.mesh.offline = true;

        a.state.contact(b.id)!.verification = 'none';
        expect(
          () => a.core.mobile.setPrivateRoutes(
            b.id,
            LaboratoryRoutes.parse(code('a', 'nostr')),
          ),
          throwsStateError,
        );
        a.state.contact(b.id)!.verification = 'manual';
        b.state.contact(a.id)!.verification = 'manual';
        a.core.mobile.setPrivateRoutes(
          b.id,
          LaboratoryRoutes.parse(
            code('a', round == 3 ? 'nostr' : 'session,briar,nostr'),
          ),
        );
        final first = await a.core.sendText(b.id, 'primary');
        await waitFor(() => first.status == 'delivered', 20000);
        expect(first.privateSubmitted, isFalse);
        expect(
          b.state.msgs(a.id)!.where((v) => v.text == 'primary'),
          hasLength(1),
        );
        x.reject = y.reject = true;
        final m = await a.core.sendText(b.id, 'transport test');
        await waitFor(() => m.waiting);
        expect(m.delivered, 0);
        expect(m.privateSubmitted, isTrue);
        expect(m.awaitingRelay, isTrue);
        b.core.mobile.setPrivateRoutes(
          a.id,
          LaboratoryRoutes.parse(code('b', 'nostr')),
        );
        await waitFor(
          () => b.state.msgs(a.id)?.any((v) => v.text == 'transport test'),
          35000,
        );
        await waitFor(() => m.status == 'delivered', 35000);
        expect(m['deliveryRoute'], 'nostr');
        expect(
          b.state.msgs(a.id)!.where((v) => v.text == 'transport test'),
          hasLength(1),
        );
        await a.core.mobile.select(b.id, false);
        expect(a.core.mobile.privateRoutes(b.id), isNull);
        await b.core.changeSecurityProfile(SecurityProfile.maximum);
        expect(b.core.mobile.privateRoutes(a.id), isNull);
        expect(
          () => b.core.mobile.setPrivateRoutes(
            a.id,
            LaboratoryRoutes.parse(code('b', 'nostr')),
          ),
          throwsStateError,
        );
      },
      timeout: const Timeout(Duration(minutes: 2)),
    );
  }
}
