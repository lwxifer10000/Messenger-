import 'dart:convert' as codec;
import 'package:ripplo/simplex/chat.dart';
import 'package:ripplo/simplex/native.dart';
import 'package:crypto/crypto.dart' show sha256;
import 'package:ripplo/core/app_state.dart' show SecurityProfile;
import 'package:ripplo/simplex/tor.dart' show TorExtensions;
import 'package:flutter/services.dart';
import 'package:ripplo/data/app_database.dart';
import 'package:flutter_test/flutter_test.dart';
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

class _ProxyTransport implements SimplexTransport {
  Map config = {};
  @override
  Future<bool> drain() async => false;
  @override
  Future<Map> command(String cmd) async {
    if (cmd == '/network') {
      return {
        'result': {'type': 'networkConfig', 'networkConfig': config},
      };
    }
    if (!cmd.startsWith('/_network ')) throw StateError('unexpected command');
    config = codec.jsonDecode(cmd.substring('/_network '.length)) as Map;
    return {
      'result': {'type': 'cmdOk'},
    };
  }
}

class _TorMailbox extends SimplexChat {
  _TorMailbox(this.transport) : super(transport);
  final _ProxyTransport transport;
  final box = Mailbox();
  @override
  Future<SxPolicy> prepare() => box.prepare();
  @override
  Future<void> accept(SxPolicy policy) async {}
  @override
  Future<void> create(String alias) async {
    name = alias;
  }

  @override
  Future<void> start() async {
    running = box.running = true;
  }

  @override
  Future<void> stop() async {
    running = box.running = false;
  }

  @override
  Future<bool> changed() => box.changed();
  @override
  Future<void> network(String transport, {required bool online}) async {}
  @override
  Future<List<SxContact>> contacts() => box.contacts();
  @override
  Future<bool?> subscription(int id, int connection) =>
      box.subscription(id, connection);
  @override
  Future<({int cursor, List<String> frames})> packets(int id, int after) =>
      box.packets(id, after);
  @override
  Future<int> send(int id, String text) => box.send(id, text);
  @override
  Future<String> submission(int id, int item) => box.submission(id, item);
}

class _LocalTor implements TorExtensions {
  @override
  Future<int?> poll() async => 9150;
  @override
  Future<int?> bridge(String kind, String line) async => null;
  @override
  Future<String?> publish(int port) async => null;
  @override
  Future<void> stop() async {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'Maximum pairs Bramble over Onion without Wi-Fi or Nostr disclosure',
    () async {
      nodes.clear();
      const peers = MethodChannel('messenger/peerRoutes');
      const nostr = MethodChannel('messenger/nativeRoutes');
      final binary =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      final identities = <String, String>{};
      final opened = <Map>[];
      final forbidden = <String>[];
      binary.setMockMethodCallHandler(nostr, (call) async {
        forbidden.add(call.method);
        return null;
      });
      binary.setMockMethodCallHandler(peers, (call) async {
        final args = call.arguments as Map;
        if (call.method == 'wifiAddress') forbidden.add(call.method);
        if (call.method == 'public') {
          return identities.putIfAbsent(args['slot'], () {
            final c = identities.isEmpty ? 'a' : 'b';
            return '${c * 64}.${c * 64}.${c * 56}';
          });
        }
        if (call.method == 'open') {
          opened.add(args);
          return args['own'];
        }
        if (call.method == 'read') return <String>[];
        return null;
      });
      addTearDown(() {
        binary.setMockMethodCallHandler(peers, null);
        binary.setMockMethodCallHandler(nostr, null);
      });
      final x = _TorMailbox(_ProxyTransport()),
          y = _TorMailbox(_ProxyTransport());
      x.box.other = y.box;
      y.box.other = x.box;
      final a = await phone(
        'Ana',
        x,
        device: _VerifiedMesh(),
        gateway: _LocalTor(),
      );
      final b = await phone(
        'Dan',
        y,
        device: _VerifiedMesh(),
        gateway: _LocalTor(),
      );
      connect(a.mesh, b.mesh);
      await a.core.addContactFromLink(b.link);
      await unlock(a, b);
      a.mesh.offline = b.mesh.offline = true;
      x.box.linked = y.box.linked = true;
      for (final (u, v) in [(a, b), (b, a)]) {
        await u.core.db.put('kv', 'smpFallback/${u.id}/${v.id}', {'conn': 1});
        await u.core.mobile.enable(await u.core.mobile.policy());
        await u.core.setVerified(v.id, 'manual');
        await u.core.changeSecurityProfile(
          SecurityProfile.maximum,
          useTor: true,
          onion: true,
        );
        await waitFor(() => u.core.mobile.available(v.id), 6000);
      }
      await a.core.mobile.setAutomaticRoutes(true);
      await b.core.mobile.setAutomaticRoutes(true);
      await waitFor(() => opened.length >= 2, 8000);
      for (final client in [x, y]) {
        expect(client.transport.config['socksProxy'], '127.0.0.1:9150');
      }
      expect(forbidden, isEmpty);
      expect(opened, hasLength(2));
      expect(opened.first['peer'], opened.last['own']);
      for (final args in opened) {
        expect(args['tor'], true);
        expect(args['automatic'], true);
        expect(args['ip'], isEmpty);
      }
      await a.core.mobile.setAutomaticRoutes(false);
      expect(a.core.mobile.automaticContactCount, 0);
      expect(a.core.mobile.privateRoutes(b.id), isNull);
    },
  );
  test('parallel reserve openings for two contacts stay independent', () async {
    nodes.clear();
    const channel = MethodChannel('messenger/nativeRoutes');
    final binary =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    var openings = 0;
    binary.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'open') {
        openings++;
        await waitFor(() => openings == 2);
        return (call.arguments as Map)['own'];
      }
      if (call.method == 'read') return <String>[];
      return true;
    });
    addTearDown(() => binary.setMockMethodCallHandler(channel, null));
    final x = Mailbox();
    final a = await phone('Ana', x, device: _VerifiedMesh());
    final b = await phone('Dan', Mailbox(), device: _VerifiedMesh());
    final c = await phone('Eva', Mailbox(), device: _VerifiedMesh());
    for (final u in [b, c]) {
      connect(a.mesh, u.mesh);
      await a.core.addContactFromLink(u.link);
      await unlock(a, u);
      await a.core.setVerified(u.id, 'manual');
    }
    await a.core.mobile.enable(await a.core.mobile.policy());
    await Future.wait([
      for (final (user, key) in [(b, 'b'), (c, 'c')])
        a.core.mobile.connectNostr(
          user.id,
          key * 64,
          'wss://relay.invalid',
          (user == b ? 'e' : 'f') * 64,
          false,
          () => true,
        ),
    ]);
    for (final u in [b, c]) {
      expect(a.core.mobile.privateRoutes(u.id), 'nostr');
    }
  });
  test(
    'Onion rotation keeps listener and rejects either pin changing',
    () async {
      const channel = MethodChannel('messenger/peerRoutes');
      final binary =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      final updates = <Map>[];
      binary.setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'open') return 'listener';
        if (call.method == 'moveOnion') updates.add(call.arguments as Map);
        return true;
      });
      addTearDown(() => binary.setMockMethodCallHandler(channel, null));
      String identity(String pin, String key, String host) =>
          '${pin * 64}.${key * 64}.${host * 56}';
      final routes = NativeRouteSet(
        await NativeNostr.pair(
          '0' * 64,
          PrivateRoute.briar,
          identity('a', 'b', 'c'),
          identity('d', 'e', 'f'),
          '',
          tor: true,
          automatic: true,
        ),
      );
      await routes.moveBriarOnion(identity('d', 'e', 'g'));
      for (final invalid in [
        identity('a', 'e', 'h'),
        identity('d', 'b', 'h'),
        identity('d', 'e', '1'),
        'bad',
      ]) {
        await expectLater(
          routes.moveBriarOnion(invalid),
          throwsFormatException,
        );
      }
      routes.close();
      await expectLater(
        routes.moveBriarOnion(identity('d', 'e', 'h')),
        throwsFormatException,
      );
      expect(updates, [
        {'handle': 'listener', 'route': 'briar', 'host': 'g' * 56},
      ]);
    },
  );
  test('LAN limits private destinations to another device on local prefix', () {
    expect(autoLanPeer('192.168.10.24', '192.168.10.23'), true);
    for (final ip in [
      '192.168.10.23',
      '192.168.11.24',
      '127.0.0.1',
      '192.168.10.255',
      '1.2.3.4',
      '192.168.10.null',
      '10.0.0.1',
      '192.168.10.24:80',
    ]) {
      expect(autoLanPeer(ip, '192.168.10.23'), false);
    }
  });
  test(
    'verified peers negotiate fixed Nostr relays over SimpleX after mutual consent',
    () async {
      nodes.clear();
      const channel = MethodChannel('messenger/nativeRoutes');
      final binary =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      final slots = <String, String>{};
      final opened = <Map>[];
      final boxes = <String, List<Uint8List>>{};
      final targets = <String, String>{};
      binary.setMockMethodCallHandler(channel, (call) async {
        final args = call.arguments as Map;
        if (call.method == 'public') {
          return slots.putIfAbsent(
            args['slot'],
            () => (slots.isEmpty ? 'a' : 'b') * 64,
          );
        }
        if (call.method == 'open') {
          opened.add(args);
          targets[args['own']] = args['peer'];
          boxes[args['own']] = [];
          return args['own'];
        }
        final handle = args['handle'];
        if (call.method == 'send') {
          boxes[targets[handle]]!.add(args['frame']);
        }
        if (call.method == 'read') return boxes[handle]!.toList();
        if (call.method == 'consume') boxes[handle]!.removeAt(0);
        return true;
      });
      addTearDown(() => binary.setMockMethodCallHandler(channel, null));
      const peers = MethodChannel('messenger/peerRoutes');
      final ips = <String, String>{};
      final local = <Map>[];
      binary.setMockMethodCallHandler(peers, (call) async {
        final args = call.arguments as Map;
        if (call.method == 'wifiAddress') {
          return ips.putIfAbsent(
            args['slot'],
            () => ips.isEmpty ? '192.168.10.11' : '192.168.10.12',
          );
        }
        if (call.method == 'public') {
          final key = ips[args['slot']] == '192.168.10.11' ? 'c' : 'd';
          return '${key * 64}.${key * 64}';
        }
        if (call.method == 'open') {
          local.add(args);
          return args['own'];
        }
        if (call.method == 'read') return <String>[];
        return true;
      });
      addTearDown(() => binary.setMockMethodCallHandler(peers, null));
      final x = Mailbox(), y = Mailbox();
      x.other = y;
      y.other = x;
      final store = MemoryRawStore(), mesh = _VerifiedMesh();
      final a = await phone('Ana', x, device: mesh, storage: store);
      final b = await phone('Dan', y, device: _VerifiedMesh());
      connect(a.mesh, b.mesh);
      await a.core.addContactFromLink(b.link);
      await unlock(a, b);
      a.mesh.offline = b.mesh.offline = true;
      x.linked = y.linked = true;
      for (final (u, v) in [(a, b), (b, a)]) {
        await u.core.db.put('kv', 'smpFallback/${u.id}/${v.id}', {'conn': 1});
        await u.core.mobile.enable(await u.core.mobile.policy());
        await waitFor(() => u.core.mobile.available(v.id));
        await u.core.setVerified(v.id, 'manual');
      }
      // Old manual routes must neither reconnect nor prevent fresh pairing.
      final legacySlot = sha256.convert(
        codec.utf8.encode(
          codec.jsonEncode([
            'nostr-v1',
            a.id,
            b.id,
            a.core.contactOf(b.id)!.ik,
          ]),
        ),
      );
      await a.core.db.put('kv', 'nostr-reserve-v1/$legacySlot', {
        'own': 'd' * 64,
        'peer': 'e' * 64,
        'auth': false,
        'relay': 'wss://legacy.invalid',
      });
      expect(slots, isEmpty);
      await a.core.mobile.setAutomaticRoutes(true);
      await waitFor(() => x.submissions.isNotEmpty);
      expect(slots, isEmpty);
      await b.core.mobile.sync();
      expect(opened, isEmpty);
      await b.core.mobile.setAutomaticRoutes(true);
      await waitFor(
        () =>
            a.core.mobile.privateRoutes(b.id) == 'briar · nostr' &&
            b.core.mobile.privateRoutes(a.id) == 'briar · nostr',
        10000,
      );
      expect(a.core.mobile.automaticContactCount, 1);
      expect(local.length, 2);
      for (final p in local) {
        expect(p['automatic'], true);
        expect(p['ip'], isNot(ips[p['slot']]));
        expect(ips.values, contains(p['ip']));
      }
      expect(opened.length, 2);
      for (final p in opened) {
        expect(p['own'], isNot(p['peer']));
        expect(p['relay'], 'wss://relay.damus.io;wss://nos.lol');
        expect(p['auth'], false);
      }
      for (final u in [a, b]) {
        path(u, 'mobile', 2);
      }
      await waitFor(
        () =>
            a.core.mobile.privateRoutes(b.id) == 'nostr' &&
            b.core.mobile.privateRoutes(a.id) == 'nostr',
      );
      a.state.neighbors.clear();
      b.state.neighbors.clear();
      x.failUpload = y.failUpload = true;
      final msg = await a.core.sendText(b.id, 'automatic reserve');
      await waitFor(() => msg.privateSubmitted, 8000);
      expect(msg.status, isNot('delivered'));
      expect(
        a.core.mobile.deliveryReport(),
        contains('nostrAccepted=1 nostrConfirmed=0'),
      );
      path(b, 'mobile', 3);
      await waitFor(
        () => b.state.msgs(a.id)?.any((m) => m.text == msg.text) == true,
        8000,
      );
      await waitFor(() => boxes[slots.values.first]!.isNotEmpty, 5000);
      expect(await b.core.db.hasMsg('${a.id}.${msg.id}'), isTrue);
      path(a, 'mobile', 3);
      await waitFor(() => msg.status == 'delivered', 10000);
      expect(msg['deliveryRoute'], 'nostr');
      final report = a.core.mobile.deliveryReport();
      expect(report, contains('nostrConfirmed=1'));
      expect(report, isNot(contains(b.id)));
      expect(report, isNot(contains('wss://')));
      expect(
        b.state.msgs(a.id)!.where((m) => m.text == msg.text),
        hasLength(1),
      );
      x.failUpload = y.failUpload = false;
      for (final u in [a, b]) {
        path(u, 'wifi', 4);
      }
      await waitFor(
        () =>
            a.core.mobile.privateRoutes(b.id) == 'briar · nostr' &&
            b.core.mobile.privateRoutes(a.id) == 'briar · nostr',
        10000,
      );
      expect(opened.length, 2);
      await a.core.mobile.setTransports(nostr: false);
      expect(a.core.mobile.privateRoutes(b.id), 'briar');
      expect(a.core.mobile.nostrCount, 0);
      expect(a.core.mobile.brambleCount, 1);
      await b.core.mobile.setTransports(bramble: false);
      expect(b.core.mobile.privateRoutes(a.id), 'nostr');
      expect(b.core.mobile.nostrCount, 1);
      expect(b.core.mobile.brambleCount, 0);
      await a.core.mobile.setTransports(bramble: false);
      expect(a.core.mobile.automaticContactCount, 0);
      expect(a.core.mobile.privateRoutes(b.id), isNull);
      expect(await a.core.db.keysByPrefix('kv', 'nostr-reserve-v1'), isEmpty);
      await b.core.mobile.disconnectRoute(a.id, PrivateRoute.nostr);
      expect(b.core.mobile.autoExcluded(a.id), true);
      await a.core.close();
      final next = Core(
        mesh: mesh,
        raw: store,
        timing: timing,
        mobileFactory: () async => x,
        notifier: (_) {},
      );
      await next.init();
      addTearDown(next.close);
      expect(next.mobile.enabled, true);
      expect(next.mobile.automaticRoutes, false);
      expect(next.mobile.privateRoutes(b.id), isNull);
    },
  );
}
