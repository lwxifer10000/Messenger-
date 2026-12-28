import 'package:ripplo/simplex/onion.dart';
import 'support/retired/onion_link.dart';
import 'dart:async';
import 'dart:convert' as codec;
import 'dart:io';
import 'package:ripplo/util/byte_encoding.dart' show hex, random;
import 'package:ripplo/simplex/chat.dart';
import 'support/retired/native_simplex.dart';
import 'package:crypto/crypto.dart' show sha256;
import 'package:ripplo/core/app_state.dart' show SecurityProfile;
import 'package:ripplo/simplex/tor.dart' show TorExtensions, TorBinding;
import 'package:flutter/services.dart';
import 'package:ripplo/data/app_database.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ripplo/core/messenger_core.dart';
import 'package:ripplo/routing/private_routes.dart';
import 'simplex_test.dart' show LocalEngine, Mailbox, phone, path;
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
    'an unresolved native upload keeps SOCKS until the server confirms it',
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
        () => engine.running && engine.transport.config['socksProxy'] == null,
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
  for (final (profile, all) in [
    for (final p in SecurityProfile.values) (p, false),
    (SecurityProfile.maximum, true),
  ]) {
    final strict = profile == SecurityProfile.maximum;
    test(
      all
          ? 'Maximum fails over from SMP to Tor Nostr then Onion'
          : '$profile pairs Bramble over Onion without Wi-Fi or Nostr disclosure',
      () async {
        nodes.clear();
        const peers = MethodChannel('messenger/peerRoutes');
        const nostr = MethodChannel('messenger/nativeRoutes');
        final binary =
            TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
        final identities = <String, String>{};
        final opened = <Map>[];
        final gateway = _LocalTor();
        final rotated = <String>[];
        var rotateNext = false;
        final forbidden = <String>[];
        final boxes = <String, List<Uint8List>>{};
        final targets = <String, String>{};
        final keys = <String, String>{};
        final release = Completer<void>();
        addTearDown(() {
          if (!release.isCompleted) release.complete();
        });
        String? receiver;
        var slowReads = 0;
        var replayHandled = false;
        var reject = false;
        var attempts = 0;
        binary.setMockMethodCallHandler(nostr, (call) async {
          if (all) {
            final args = call.arguments as Map;
            if (call.method == 'public') {
              return keys.putIfAbsent(
                args['slot'],
                () => (keys.isEmpty ? 'c' : 'd') * 64,
              );
            }
            if (call.method == 'open') {
              expect(args['tor'], true);
              targets[args['own']] = args['peer'];
              boxes[args['own']] = [];
              return args['own'];
            }
            final h = args['handle'];
            if (call.method == 'send') {
              attempts++;
              if (reject) return false;
              receiver ??= targets[h];
              boxes[targets[h]]!.add(args['frame']);
            }
            if (call.method == 'read') {
              if (reject && h == receiver && !release.isCompleted) {
                slowReads++;
                await release.future;
              }
              return boxes[h]!.toList();
            }
            if (call.method == 'consume' || call.method == 'defer') {
              boxes[h]!.removeAt(0);
              if (reject && h == receiver && release.isCompleted) {
                replayHandled = true;
              }
            }
            return true;
          }
          forbidden.add(call.method);
          return null;
        });
        binary.setMockMethodCallHandler(peers, (call) async {
          final args = call.arguments as Map;
          if (call.method == 'wifiAddress') forbidden.add(call.method);
          if (call.method == 'public') {
            if (rotateNext) {
              rotateNext = false;
              final key = args['slot'];
              identities[key] =
                  '${identities[key]!.substring(0, 129)}.${'g' * 56}';
            }
            return identities.putIfAbsent(args['slot'], () {
              final c = identities.isEmpty ? 'a' : 'b';
              return '${c * 64}.${c * 64}.${c * 56}';
            });
          }
          if (call.method == 'open') {
            opened.add(args);
            targets[args['own']] = args['peer'];
            boxes[args['own']] = [];
            return args['own'];
          }
          final handle = args['handle'];
          if (call.method == 'moveOnion') {
            final old = targets[handle]!;
            targets[handle] = '${old.substring(0, 129)}.${args['host']}';
            rotated.add(args['host']);
          }
          if (call.method == 'send') {
            boxes[targets[handle]]!.add(args['frame']);
            if (all &&
                slowReads == 1 &&
                boxes[receiver]!.isEmpty &&
                !release.isCompleted) {
              boxes[receiver]!.add(args['frame']);
            }
          }
          if (call.method == 'read') return boxes[handle]!.toList();
          if (call.method == 'consume') boxes[handle]!.removeAt(0);
          return true;
        });
        addTearDown(() {
          binary.setMockMethodCallHandler(peers, null);
          binary.setMockMethodCallHandler(nostr, null);
        });
        final x = _TorMailbox(_ProxyTransport()),
            y = _TorMailbox(_ProxyTransport());
        x.box.other = y.box;
        y.box.other = x.box;
        final store = MemoryRawStore();
        final mesh = _VerifiedMesh();
        final a = await phone(
          'Ana',
          x,
          storage: store,
          device: mesh,
          gateway: gateway,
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
        final group = !strict
            ? (await a.core.createGroup('Shared', [b.id])).id
            : null;
        if (group != null) await waitFor(() => b.core.chatOf(group) != null);
        a.mesh.offline = b.mesh.offline = true;
        x.box.linked = y.box.linked = true;
        for (final (u, v) in [(a, b), (b, a)]) {
          await u.core.db.put('kv', 'smpFallback/${u.id}/${v.id}', {'conn': 1});
          await u.core.mobile.enable(await u.core.mobile.policy());
          await u.core.setVerified(v.id, 'manual');
          await u.core.changeSecurityProfile(profile, onion: strict && !all);
          await waitFor(() => u.core.mobile.available(v.id), 6000);
        }
        await a.core.mobile.setTransports(bramble: true, nostr: all);
        await b.core.mobile.setTransports(bramble: true, nostr: all);
        try {
          await waitFor(() => opened.length >= 2, 8000);
        } catch (_) {
          fail(
            'open=${opened.length}, identities=${identities.length}, forbidden=$forbidden, tor=${a.core.mobile.privateTorReady}/${b.core.mobile.privateTorReady}, ready=${a.core.mobile.available(b.id)}/${b.core.mobile.available(a.id)}',
          );
        }
        for (final client in [x, y]) {
          expect(
            client.transport.config['socksProxy'],
            strict ? '127.0.0.1:9150' : isNot('127.0.0.1:9150'),
          );
        }
        expect(forbidden, isEmpty);
        expect(opened, hasLength(2));
        expect(opened.first['peer'], opened.last['own']);
        for (final args in opened) {
          expect(args['tor'], true);
          expect(args['automatic'], true);
          expect(args['ip'], isEmpty);
        }
        if (all) {
          await waitFor(
            () =>
                a.core.mobile.nostrCount == 1 && b.core.mobile.nostrCount == 1,
          );
          x.box.failUpload = true;
          final msg = await a.core.sendText(b.id, 'Tor fallback');
          await waitFor(() => msg.privateSubmitted, 5000);
          expect(msg['privateSubmission'], 'nostr');
          for (final u in [b, a]) {
            u.mesh.emit('relayVisibility', {'background': true});
            u.mesh.emit('relayVisibility', {'background': false});
            await u.core.mobile.sync();
            await pause(100);
          }
          await waitFor(() => msg.status == 'delivered', 5000);
          expect(msg['deliveryRoute'], 'nostr');
          expect(msg['deliveredViaTor'], true);
          reject = true;
          attempts = 0;
        }
        Future<void> checkFile(String chat, String route) async {
          final data = Uint8List.fromList(List.generate(25345, (i) => i % 251));
          final m = await a.core.sendAttachment(
            chat,
            file(data, 'application/octet-stream'),
            'file',
            name: 'proof.bin',
          );
          await waitFor(() => m.status == 'delivered', 15000);
          expect(m['deliveryRoute'], route);
          final row = await b.core.db.get('messages', '${a.id}.${m.id}') as Map;
          expect(row['chatId'], chat == b.id ? a.id : chat);
          expect(await b.core.db.getBin('blobs', row['att']['attId']), data);
        }

        if (group != null) {
          await a.core.mobile.setTransports(bramble: false, nostr: false);
          await waitFor(() => a.core.mobile.available(b.id));
          await checkFile(group, 'smp');
          await a.core.mobile.setTransports(bramble: true, nostr: false);
          await waitFor(() => a.core.mobile.brambleCount == 1, 12000);
        }
        for (final u in [a, b]) {
          u.state.neighbors.clear();
          await u.core.mobile.disable();
          await waitFor(() => u.core.mobile.privateTorReady, 9000);
        }
        final count = opened.length;
        final restart = !all && profile != SecurityProfile.performance;
        if (restart) {
          gateway.generation++;
          if (!strict) gateway.port = 9151;
          rotateNext = true;
        }
        path(a, 'mobile', 2);
        await waitFor(() => a.core.mobile.privateTorReady);
        if (restart) {
          await waitFor(
            () => opened.length > count && rotated.contains('g' * 56),
            12000,
          );
          expect(opened.last['tor'], true);
          expect(opened.last['own'], endsWith('g' * 56));
        } else {
          expect(opened.length, count);
        }
        expect(a.core.mobile.brambleCount, 1);
        if (all) {
          b.mesh.emit('relayVisibility', {'background': true});
          b.mesh.emit('relayVisibility', {'background': false});
          await waitFor(() => slowReads == 1, 6000);
        }
        final text = await a.core.sendText(b.id, 'Onion only');
        await waitFor(() => text.privateSubmitted, 5000);
        expect(text['privateSubmission'], 'briar');
        if (all) expect(attempts, 1);
        await waitFor(() => text.status == 'delivered', 40000);
        expect(text['deliveryRoute'], 'briar');
        if (all) {
          expect(slowReads, 1);
          release.complete();
          await waitFor(() => replayHandled, 5000);
          expect(
            b.state.msgs(a.id)!.where((m) => m.text == text.text),
            hasLength(1),
          );
          expect(text['deliveryRoute'], 'briar');
        }
        expect(text['deliveredViaTor'], true);
        expect(x.running || y.running, false);
        expect(forbidden, isEmpty);
        if (group != null) {
          final onionGroup = await a.core.createGroup('Onion group', [b.id]);
          await waitFor(() => b.core.chatOf(onionGroup.id) != null, 12000);
          final message = await a.core.sendText(
            onionGroup.id,
            'group via Bramble',
          );
          try {
            await waitFor(() => message.status == 'delivered', 16000);
          } catch (_) {
            fail(
              'group text status=${message.status}, pending roster=${a.core.chatOf(onionGroup.id)?["pendingRoster"]}, timer=${message["nostrGroupAt"]}, frames=${boxes.values.map((b) => b.length)}',
            );
          }
          expect(message['deliveryRoute'], 'briar');
          expect((message['groupRoutes'] as Map)[b.id], {
            'route': 'briar',
            'tor': true,
          });
          await checkFile(onionGroup.id, 'briar');
          return;
        }
        if (!all) {
          await a.core.close();
          final next = Core(
            mesh: mesh,
            raw: store,
            timing: timing,
            mobileFactory: () async => x,
            torGateway: _LocalTor(),
            notifier: (_) {},
          );
          await next.init();
          addTearDown(next.close);
          path(User(mesh, next, a.id, a.link), 'mobile', 3);
          await waitFor(() => next.mobile.brambleCount == 1, 7000);
          expect(next.mobile.enabled, false);
          expect(next.mobile.privateTorReady, true);
          await next.mobile.setAutomaticRoutes(false);
          expect(next.mobile.automaticContactCount, 0);
        } else {
          await a.core.mobile.setAutomaticRoutes(false);
          expect(a.core.mobile.automaticContactCount, 0);
          expect(a.core.mobile.privateRoutes(b.id), isNull);
        }
      },
      timeout: const Timeout(Duration(seconds: 90)),
    );
  }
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
      // Exercise mutual opt-in after both peers explicitly opt out.
      await a.core.mobile.setAutomaticRoutes(false);
      await b.core.mobile.setAutomaticRoutes(false);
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
      await a.core.mobile.disable();
      await b.core.mobile.disable();
      expect(a.core.mobile.privateRoutes(b.id), 'briar · nostr');
      await b.core.mobile.setTransports(bramble: false);
      await a.core.mobile.setTransports(bramble: false);
      final direct = await a.core.sendText(b.id, 'standalone Nostr');
      await waitFor(() => direct.privateSubmitted, 6000);
      path(b, 'mobile', 5);
      await waitFor(() => boxes[slots.values.first]!.isNotEmpty, 6000);
      path(a, 'mobile', 5);
      await waitFor(() => direct.status == 'delivered', 8000);
      expect(direct['deliveryRoute'], 'nostr');
      expect(x.running || y.running, false);
      expect(
        b.state.msgs(a.id)!.where((m) => m.text == direct.text),
        hasLength(1),
      );
      for (final u in [a, b]) {
        await u.core.mobile.setTransports(bramble: true);
        path(u, 'wifi', 6);
        await u.core.mobile.enable(await u.core.mobile.policy());
      }
      await waitFor(
        () =>
            a.core.mobile.brambleCount == 1 && b.core.mobile.brambleCount == 1,
        12000,
      );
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
  test(
    'verified local pairing and Tor Nostr restore without enabling SimpleX',
    () async {
      nodes.clear();
      const channel = MethodChannel('messenger/nativeRoutes');
      final binary =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      final keys = <String, String>{};
      final modes = <bool>[];
      binary.setMockMethodCallHandler(channel, (call) async {
        final args = call.arguments as Map;
        if (call.method == 'public') {
          return keys.putIfAbsent(
            args['slot'],
            () => (keys.isEmpty ? 'c' : 'd') * 64,
          );
        }
        if (call.method == 'open') {
          modes.add(args['tor'] == true);
          return args['own'];
        }
        if (call.method == 'read') return <Uint8List>[];
        return true;
      });
      addTearDown(() => binary.setMockMethodCallHandler(channel, null));
      final x = Mailbox(), y = Mailbox();
      final store = MemoryRawStore();
      final mesh = _VerifiedMesh();
      final a = await phone(
        'Ana',
        x,
        device: mesh,
        storage: store,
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
      for (final (u, v) in [(a, b), (b, a)]) {
        await u.core.setVerified(v.id, 'manual');
        await u.core.mobile.setTransports(nostr: true);
      }
      await waitFor(
        () => a.core.mobile.nostrCount == 1 && b.core.mobile.nostrCount == 1,
        8000,
      );
      expect(modes, [false, false]);
      await waitFor(() => !a.core.profileBusy);
      await a.core.changeSecurityProfile(SecurityProfile.maximum);
      await waitFor(() => a.core.mobile.nostrCount == 1, 7000);
      expect(modes.last, true);
      await a.core.close();
      final gateway = _LocalTor()..port = 0;
      final next = Core(
        mesh: mesh,
        raw: store,
        timing: timing,
        mobileFactory: () async => x,
        torGateway: gateway,
        notifier: (_) {},
      );
      await next.init();
      addTearDown(next.close);
      final restored = User(mesh, next, a.id, a.link);
      path(restored, 'mobile', 3);
      await next.mobile.sync();
      await waitFor(() => gateway.polls > 0);
      expect(next.mobile.privateTorReady, false);
      expect(modes, [false, false, true]);
      final queued = await next.sendText(b.id, 'wait for verified Tor');
      expect(next.state.outbox.containsKey(queued.id), true);
      expect(queued.privateSubmitted, false);
      final polls = gateway.polls;
      await next.mobile.sync();
      expect(gateway.polls, polls);
      gateway.port = 9150;
      gateway.bound = false;
      path(restored, 'wifi', 4);
      await next.mobile.sync();
      await waitFor(() => gateway.polls > polls);
      expect(next.mobile.privateTorReady, false);
      expect(modes, [false, false, true]);
      expect(next.state.outbox.containsKey(queued.id), true);
      expect(queued.privateSubmitted, false);
      gateway.bound = true;
      path(restored, 'mobile', 5);
      await waitFor(() => next.mobile.nostrCount == 1, 7000);
      expect(next.mobile.enabled, false);
      expect(next.mobile.privateTorReady, true);
      expect(modes, [false, false, true, true]);
      expect(x.running || y.running, false);
      await waitFor(() => queued.privateSubmitted, 15000);
      expect(queued['privateSubmission'], 'nostr');
      // A relay submission alone must not release the pending message.
      expect(next.state.outbox.containsKey(queued.id), true);
    },
  );
}
