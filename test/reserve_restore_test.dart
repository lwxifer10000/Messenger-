import 'package:flutter/services.dart';
import 'package:ripplo/core/app_state.dart' show Neighbor;
import 'package:flutter_test/flutter_test.dart';
import 'package:ripplo/data/app_database.dart';
import 'package:ripplo/core/messenger_core.dart';
import 'package:ripplo/routing/private_routes.dart';
import 'simplex_test.dart' show Mailbox, phone, path;
import 'internet_routes_test.dart' show StableMesh;
import 'core_msgs_test.dart' hide main;

class _VerifiedMesh extends StableMesh {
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
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(nodes.clear);
  test(
    'asynchronous SimpleX rejection uses the authorized Nostr reserve once and waits for proof',
    () async {
      const channel = MethodChannel('messenger/nativeRoutes');
      final binary =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      final frames = <Uint8List>[], receipts = <Uint8List>[];
      binary.setMockMethodCallHandler(channel, (call) async {
        switch (call.method) {
          case 'open':
            return call.arguments['own'];
          case 'read':
            return [
              ...(call.arguments['handle'] == 'b' * 64 ? receipts : frames),
            ];
          case 'consume':
            (call.arguments['handle'] == 'b' * 64 ? receipts : frames).removeAt(
              0,
            );
            return true;
          case 'close':
            return null;
          case 'send':
            (call.arguments['handle'] == 'b' * 64 ? frames : receipts).add(
              call.arguments['frame'] as Uint8List,
            );
            return true;
          default:
            throw StateError(call.method);
        }
      });
      addTearDown(() => binary.setMockMethodCallHandler(channel, null));
      final x = Mailbox(), y = Mailbox();
      x.other = y;
      y.other = x;
      final a = await phone('Ana', x, device: _VerifiedMesh());
      final b = await phone('Dan', y, device: _VerifiedMesh());
      connect(a.mesh, b.mesh);
      await a.core.addContactFromLink(b.link);
      await unlock(a, b);
      a.mesh.offline = b.mesh.offline = true;
      a.state.neighbors.clear();
      x.linked = y.linked = true;
      await a.core.db.put('kv', 'smpFallback/${a.id}/${b.id}', {'conn': 1});
      await a.core.mobile.enable(await a.core.mobile.policy());
      await waitFor(() => a.core.mobile.available(b.id));
      await a.core.setVerified(b.id, 'manual');
      await a.core.mobile.connectNostr(
        b.id,
        'b' * 64,
        'wss://relay.invalid',
        'c' * 64,
        true,
        () => true,
      );
      x.failUpload = true;
      final m = await a.core.sendText(b.id, 'mesaj');
      await waitFor(() => m.privateSubmitted, 4000);
      x.failUpload = false;
      a.state.neighbors.add(
        Neighbor(a.state.map({'node': a.core.nodeOf(b.id), 'medium': 'lan'})),
      );
      a.core.resendFor(b.id);
      await pause(900);
      expect(y.frames, isEmpty);
      a.state.neighbors.clear();
      expect(frames, hasLength(1));
      expect(x.submissions, hasLength(1));
      expect(m.status, isNot('delivered'));
      expect(await a.core.db.isQueued(m.id), isTrue);
      await b.core.mobile.enable(await b.core.mobile.policy());
      await b.core.setVerified(a.id, 'manual');
      await b.core.mobile.connectNostr(
        a.id,
        'c' * 64,
        'wss://relay.invalid',
        'b' * 64,
        true,
        () => true,
      );
      await waitFor(() => receipts.isNotEmpty, 4000);
      expect(
        b.state.msgs(a.id)!.where((row) => row.text == m.text),
        hasLength(1),
      );
      expect(await b.core.db.hasMsg('${a.id}.${m.id}'), isTrue);
      path(a, 'mobile', 2);
      await waitFor(() => m.status == 'delivered', 4000);
      expect(await a.core.db.isQueued(m.id), isFalse);
      expect(m['deliveryRoute'], 'nostr');
      expect(m['nostrRetryAt'], isNull);
    },
  );
  test(
    'Nostr restart preserves retry deadline until expiry and disconnect revokes opt-in',
    () async {
      const channel = MethodChannel('messenger/nativeRoutes');
      final binary =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      final opens = <Map>[];
      final sends = <Uint8List>[];
      binary.setMockMethodCallHandler(channel, (call) async {
        switch (call.method) {
          case 'open':
            opens.add(call.arguments as Map);
            return 'handle-${opens.length}';
          case 'send':
            sends.add(call.arguments['frame'] as Uint8List);
            return true;
          case 'read':
            return <Uint8List>[];
          case 'close':
            return null;
          default:
            throw StateError(call.method);
        }
      });
      addTearDown(() => binary.setMockMethodCallHandler(channel, null));
      final store = MemoryRawStore(),
          mesh = _VerifiedMesh(),
          x = Mailbox(),
          y = Mailbox();
      x.other = y;
      y.other = x;
      Core start() => Core(
        mesh: mesh,
        raw: store,
        timing: timing,
        mobileFactory: () async => x,
        notifier: (_) {},
      );
      final first = start();
      await first.init();
      await first.createProfile('Ana');
      final id = first.state.profile!.ripploId;
      User user(Core core) => User(mesh, core, id, core.myInviteLink());
      final a = user(first);
      path(a, 'wifi', 1);
      final b = await phone('Dan', y, device: _VerifiedMesh());
      connect(a.mesh, b.mesh);
      await first.addContactFromLink(b.link);
      await unlock(a, b);
      await first.mobile.enable(await first.mobile.policy());
      await first.setVerified(b.id, 'manual');
      expect(first.state.contact(b.id)!.identityVerified, isTrue);
      await first.mobile.connectNostr(
        b.id,
        'b' * 64,
        'wss://relay.invalid',
        'c' * 64,
        true,
        () => true,
      );
      expect(first.mobile.privateRoutes(b.id), 'nostr');
      expect(
        await first.db.keysByPrefix('kv', 'nostr-reserve-v1'),
        hasLength(1),
      );
      a.mesh.offline = b.mesh.offline = true;
      a.state.neighbors.clear();
      final pending = await first.sendText(b.id, 'pending before restart');
      await waitFor(() => pending.privateSubmitted);
      await waitFor(() => pending.status == 'out_of_range');
      expect(sends, hasLength(1));
      await first.close();
      final next = start();
      await next.init();
      addTearDown(next.close);
      path(user(next), 'mobile', 2);
      await waitFor(() => next.mobile.privateRoutes(b.id) == 'nostr');
      expect(opens, hasLength(2));
      expect(opens.last, opens.first);
      await waitFor(
        () => next.state.outbox[pending.id]?.privateSubmitted == true,
      );
      next.resendFor(b.id);
      path(user(next), 'wifi', 3);
      await pause(700);
      expect(sends, hasLength(1));
      expect(await next.db.isQueued(pending.id), isTrue);
      final restored = next.state.outbox[pending.id]!;
      expect(restored['nostrRetryAt'], isA<int>());
      restored['nostrRetryAt'] = 1;
      mesh.emit('relayVisibility', {'background': true});
      mesh.emit('relayVisibility', {'background': false});
      await waitFor(() => sends.length == 2, 4000);
      expect(await next.db.isQueued(pending.id), isTrue);
      await next.mobile.disconnectRoute(b.id, PrivateRoute.nostr);
      next.mobile.clearPrivateRoutes();
      await next.mobile.sync();
      expect(next.mobile.privateRoutes(b.id), isNull);
      expect(await next.db.keysByPrefix('kv', 'nostr-reserve-v1'), isEmpty);
      expect(opens, hasLength(2));
    },
  );
}
