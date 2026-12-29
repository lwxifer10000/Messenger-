import 'package:ripplo/simplex/onion.dart';
import 'support/retired/onion_link.dart';
import 'dart:async';
import 'dart:convert' as codec;
import 'dart:io';
import 'package:ripplo/util/byte_encoding.dart' show hex, random;
import 'package:ripplo/simplex/chat.dart';
import 'support/retired/native_simplex.dart';
import 'package:ripplo/core/app_state.dart' show SecurityProfile;
import 'package:ripplo/simplex/tor.dart' show TorExtensions, TorBinding;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ripplo/core/messenger_core.dart';
import 'package:ripplo/routing/private_routes.dart';
import 'support/retired/native_routes.dart';
import 'simplex_test.dart' show LocalEngine, Mailbox, phone;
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

// Reuse the proxy readback stub for the end-to-end call and message test.
({SimplexChat client, Mailbox box, TorExtensions gateway, int? Function() port})
torCallHarness() {
  final client = _TorMailbox(_ProxyTransport());
  return (
    client: client,
    box: client.box,
    gateway: _LocalTor(),
    port: () {
      final addr = client.transport.config['socksProxy'];
      return addr == '127.0.0.1:9150' ? 9150 : null;
    },
  );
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
  Future<void> reconnect() => box.reconnect();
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

class _LocalTor implements TorExtensions, TorBinding {
  @override
  LegacyLink createLink(LegacyReceiver receive) => OnionLink(receive);

  int generation = 0;
  int polls = 0;
  bool bound = true;
  @override
  Future<int?> bindingId(int verifiedPort) async =>
      bound && verifiedPort == port ? generation : null;
  int port = 9150;
  @override
  Future<int?> poll() async {
    polls++;
    return port > 0 ? port : null;
  }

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
    'an unresolved native upload keeps SOCKS even after the server confirms it',
    () async {
      nodes.clear();
      final engine = _TorMailbox(_ProxyTransport());
      final a = await phone(
        'Ada',
        engine,
        device: _VerifiedMesh(),
        gateway: _LocalTor(),
        legacy: false,
      );
      final b = await phone(
        'Nia',
        Mailbox(),
        device: _VerifiedMesh(),
        legacy: false,
      );
      connect(a.mesh, b.mesh);
      await a.core.addContactFromLink(b.link);
      await unlock(a, b);
      await waitFor(() => a.state.outbox.isEmpty);
      a.mesh.offline = b.mesh.offline = true;
      engine.box
        ..linked = true
        ..other = Mailbox()
        ..stalled = true;
      await a.core.db.put('kv', 'smpFallback/${a.id}/${b.id}', {'conn': 1});
      await a.core.changeSecurityProfile(SecurityProfile.maximum);
      await a.core.mobile.enable(await a.core.mobile.policy());
      await waitFor(() => a.core.mobile.available(b.id));
      final msg = await a.core.sendText(b.id, 'protected pending upload');
      await waitFor(() => msg['smpItems'] is Map && !a.core.profileBusy);
      final item = (msg['smpItems'] as Map)[b.id] as int;
      expect(item, greaterThan(0));
      await a.core.changeSecurityProfile(SecurityProfile.balanced);
      await waitFor(() => a.core.mobile.available(b.id));
      expect(engine.transport.config['socksProxy'], '127.0.0.1:9150');
      engine.box.submissions[item] = 'sndSent';
      await waitFor(() => (msg['smpItems'] as Map)[b.id] == 0);
      await waitFor(
        () => engine.running && engine.transport.config['socksProxy'] == '127.0.0.1:9150',
      );
      expect(msg['torRequired'], true);
      expect(msg.waiting, true);
    },
  );
  final library = Platform.environment['TEST_SIMPLEX_LIB'];
  if (library != null) {
    test('Native SMP loopback group file with test Signal adapter', () async {
      nodes.clear();
      final smp = File(
        Platform.environment['TEST_SMP_FILE']!,
      ).readAsStringSync().trim();
      if (!RegExp(r'^smp://[^@]+@127\.0\.0\.1:[0-9]+$').hasMatch(smp)) {
        fail('Local SMP only');
      }
      final dir = await Directory.systemTemp.createTemp('adaptive-smp-');
      addTearDown(() => dir.delete(recursive: true));
      Future<User> make(String name) async => phone(
        name,
        LocalEngine(
          await NativeSimplex.open(
            '${dir.path}/$name',
            hex(random(32)),
            library: library,
          ),
          smp,
        ),
        device: _VerifiedMesh(),
      );
      final a = await make('Ana'), b = await make('Dan');
      await a.core.addContactFromLink(b.link);
      await unlock(a, b);
      connect(a.mesh, b.mesh);
      await waitFor(() => a.state.neighbors.any((n) => n['card'] != null));
      final chat = (await a.core.createGroup('Loopback', [b.id])).id;
      await waitFor(() => b.core.chatOf(chat) != null);
      for (final u in [a, b]..sort((x, y) => x.id.compareTo(y.id))) {
        await u.core.mobile.setTransports(bramble: false, nostr: false);
        await u.core.mobile.enable(await u.core.mobile.policy());
      }
      await waitFor(
        () => a.core.mobile.available(b.id) && b.core.mobile.available(a.id),
        45000,
      );
      for (final u in [a, b]) {
        u.mesh.offline = true;
        u.state.neighbors.clear();
      }
      final bytes = Uint8List.fromList(List.generate(25900, (i) => i % 239));
      final m = await a.core.sendAttachment(
        chat,
        file(bytes, 'application/octet-stream'),
        'file',
        name: 'test.bin',
      );
      await waitFor(() => m.status == 'delivered', 45000);
      expect(m['deliveryRoute'], 'smp');
      final row = await b.core.db.get('messages', '${a.id}.${m.id}') as Map;
      expect(row['chatId'], chat);
      expect(await b.core.db.getBin('blobs', row['att']['attId']), bytes);
    }, timeout: const Timeout(Duration(minutes: 2)));
  }
  for (final profile in SecurityProfile.values) {
    test('$profile refuses retired relay settings and retains Tor', () async {
      nodes.clear();
      final client = Mailbox();
      final user = await phone('Ada', client, legacy: false);
      final core = user.core;
      await core.changeSecurityProfile(profile);
      final mobile = core.mobile;
      await mobile.enable(await mobile.policy());
      await waitFor(() => mobile.torReady);
      await expectLater(mobile.setAutomaticRoutes(true), throwsStateError);
      await expectLater(mobile.setTransports(nostr: true), throwsStateError);
      await expectLater(mobile.setTransports(bramble: true), throwsStateError);
      expect(mobile.nostrEnabled || mobile.brambleEnabled, false);
      expect(mobile.privateRouteCount, 0);
      expect(client.proxy, 9150);
    });
  }
  test(
    'LAN upgrade requires optional Tor and both authenticated pins',
    () async {
      const channel = MethodChannel('messenger/peerRoutes');
      final binary =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      var seq = 0;
      binary.setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'open') return 'peer-${seq++}';
        return true;
      });
      addTearDown(() => binary.setMockMethodCallHandler(channel, null));
      Future<NativeNostr> open(String a, String b, {bool tor = true}) {
        final suffix = tor ? '.${'g' * 56}' : '';
        return NativeNostr.pair(
          '0' * 64,
          PrivateRoute.briar,
          "${'a' * 64}.${'b' * 64}$suffix",
          '${a * 64}.${b * 64}$suffix',
          tor ? '' : '192.168.1.3',
          tor: tor,
          automatic: true,
        );
      }

      final lan = await open('c', 'd', tor: false);
      final routes = NativeRouteSet(lan);
      expect(lan.beginPoll(true), isTrue);
      lan.endPoll(false, superseded: true);
      expect(lan.beginPoll(true), isTrue);
      final previous = Completer<List<Uint8List>>();
      binary.setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'read') return previous.future;
        if (call.method == 'open') return 'peer-${seq++}';
        return true;
      });
      var received = 0;
      final reading = lan.read(PrivateRoute.briar, () => !lan.closed, (
        _,
      ) async {
        received++;
        return true;
      });
      for (final candidate in [await open('e', 'd'), await open('c', 'e')]) {
        expect(
          () => routes.add(candidate, optionalOnion: true, upgradeLan: true),
          throwsFormatException,
        );
        expect(lan.closed, isFalse);
        candidate.close();
      }
      final onion = await open('c', 'd');
      expect(() => routes.add(onion, upgradeLan: true), throwsFormatException);
      expect(lan.closed, isFalse);
      routes.add(onion, optionalOnion: true, upgradeLan: true);
      expect(lan.closed, isTrue);
      previous.complete([
        Uint8List.fromList([1, 2]),
      ]);
      await expectLater(reading, throwsFormatException);
      lan.endPoll(false);
      expect(received, 0);
      expect(routes.inboxes.single, same(onion));
      expect(onion.beginPoll(true), isTrue);
      onion.endPoll(true);
      expect(routes.usesTor(PrivateRoute.briar), isTrue);
      expect(onion.closed, isFalse);
      routes.close();
    },
  );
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
}
