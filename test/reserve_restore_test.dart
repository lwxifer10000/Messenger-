import 'package:flutter/services.dart';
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
    'Nostr opt-in survives a core restart but disconnect revokes it',
    () async {
      const channel = MethodChannel('messenger/nativeRoutes');
      final binary =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      final opens = <Map>[];
      binary.setMockMethodCallHandler(channel, (call) async {
        switch (call.method) {
          case 'open':
            opens.add(call.arguments as Map);
            return 'handle-${opens.length}';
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
      await first.close();
      final next = start();
      await next.init();
      addTearDown(next.close);
      path(user(next), 'mobile', 2);
      await waitFor(() => next.mobile.privateRoutes(b.id) == 'nostr');
      expect(opens, hasLength(2));
      expect(opens.last, opens.first);
      await next.mobile.disconnectRoute(b.id, PrivateRoute.nostr);
      next.mobile.clearPrivateRoutes();
      await next.mobile.sync();
      expect(next.mobile.privateRoutes(b.id), isNull);
      expect(await next.db.keysByPrefix('kv', 'nostr-reserve-v1'), isEmpty);
      expect(opens, hasLength(2));
    },
  );
}
