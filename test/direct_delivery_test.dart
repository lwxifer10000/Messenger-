import 'dart:io';
import 'package:ripplo/crypto/contact_card_codec.dart' show RipploError;
import 'support/relay_fixture.dart';
import 'simplex_test.dart' show Mailbox;
import 'package:ripplo/routing/mqtt_relay.dart';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:ripplo/core/messenger_core.dart';
import 'package:ripplo/data/app_database.dart';
import 'package:ripplo/crypto/database_vault.dart';
import 'package:ripplo/routing/direct_peer.dart';
import 'package:ripplo/util/byte_encoding.dart';

import 'core_msgs_test.dart' hide main;
import 'internet_routes_test.dart' show StableMesh;

// Android Signal is not available in flutter_tester. Exercise the core,
// authenticated invitations and TCP stream with a test-only record codec.
class _TestLink extends StableMesh {
  _TestLink(this.keyForRecords);
  final Uint8List keyForRecords;
  @override
  bool get isNative => true;
  @override
  bool get devCrypto => false;
  @override
  Future<Uint8List> signalSeal(String tag, Uint8List plaintext) async {
    final nonce = random(12);
    return concat([
      [1],
      nonce,
      await gcmSeal(
        keyForRecords,
        nonce,
        [],
        await super.signalSeal(tag, plaintext),
      ),
    ]);
  }

  void Function()? onOpen;
  @override
  Future<({String tag, Uint8List ik, Uint8List plaintext})> signalOpen(
    Uint8List payload,
  ) async {
    onOpen?.call();
    return super.signalOpen(
      await gcmOpen(
        keyForRecords,
        payload.sublist(1, 13),
        [],
        payload.sublist(13),
      ),
    );
  }
}

void main() {
  test(
    'native restart retains maximum, Tor policy and private alerts without SMP',
    () async {
      final raw = MemoryRawStore();
      final mesh = _TestLink(random(32));
      Core open() => Core(mesh: mesh, raw: raw, notifier: (_) {});
      final old = open();
      await old.init();
      await old.createProfile('Ada');
      await old.db.put('kv', 'settings', {
        'securityProfile': 'maximum',
        'torOnion': true,
        'readReceipts': true,
        'privateAlerts': false,
        'language': 'ro',
      });
      await old.close();
      final current = open();
      addTearDown(current.close);
      await current.init();
      final settings = await current.db.get('kv', 'settings') as Map;
      expect(settings['securityProfile'], 'maximum');
      expect(current.state.settings.maximum, isTrue);
      expect(settings['torOnion'], isTrue);
      expect(settings['publicRelays'], isFalse);
      await expectLater(current.setPublicRelays(true), throwsA(isA<RipploError>()));
      expect(settings['language'], 'ro');
      expect(current.state.settings.readReceipts, false);
      expect(current.state.settings.privateAlerts, true);
      expect(current.mobile.supported, false);
    },
  );

  Future<(User, User)> pair({
    RelayDial? dial,
    bool smpCapable = false,
    int ack = 1500,
    int resend = 150,
  }) async {
    nodes.clear();
    final key = random(32);
    Future<User> make(String name) async {
      final mesh = _TestLink(key)..offline = true;
      final core = Core(
        mesh: mesh,
        relayDial: dial,
        mobileFactory: smpCapable ? () async => Mailbox() : null,
        raw: MemoryRawStore(),
        timing: {...timing, 'ack': ack, 'radioGrace': 100, 'resend': resend},
        notifier: (_) {},
      );
      addTearDown(core.close);
      await core.init();
      await core.createProfile(name);
      return User(
        mesh,
        core,
        core.state.profile!.ripploId,
        core.myInviteLink(),
      );
    }

    final a = await make('Ada'), b = await make('Ioana');
    await a.core.addContactFromLink(b.link);
    await b.core.addContactFromLink(a.link);
    final addr = (await DirectPeer.addresses()).first;
    await expectLater(a.core.pairDirect(b.id, host: addr), throwsStateError);
    a.state.contact(b.id)!.verification = 'manual';
    b.state.contact(a.id)!.verification = 'manual';
    return (a, b);
  }

  test('SMP capable build uses MQTT only by choice and stops on withdrawal', () async {
    final server = RelayFixture();
    await server.start();
    addTearDown(server.close);
    var attempts = 0;
    final (a, b) = await pair(smpCapable: true, dial: (url) {
      attempts++;
      return server.connect();
    });
    for (final u in [a, b]) {
      u.core.internet.networkChanged({'generation': 1, 'kind': 'wifi'});
    }
    await Future<void>.delayed(const Duration(milliseconds: 450));
    expect(attempts, 0);
    for (final u in [a, b]) {
      await u.core.setPublicRelays(true);
    }
    await waitFor(() => a.core.relayConnected(b.id) && b.core.relayConnected(a.id), 5000);
    final msg = await a.core.sendText(b.id, 'opt-in test');
    await waitFor(() => msg.status == 'delivered', 5000);
    expect(b.state.msgs(a.id)!.where((m) => m.text == msg.text), hasLength(1));
    await a.core.setPublicRelays(false);
    expect(a.core.relayConnected(b.id), isFalse);
    expect((await a.core.db.get('kv', 'settings') as Map)['publicRelays'], false);
  });

  test(
    'automatic relay failover, tamper rejection and authenticated storage',
    () async {
      final primary = RelayFixture()..tamper = true;
      final secondary = RelayFixture()..duplicate = true;
      await primary.start();
      await secondary.start();
      addTearDown(primary.close);
      addTearDown(secondary.close);
      final (a, b) = await pair(
        ack: 500,
        dial: (url) =>
            (url == relayServers.first ? primary : secondary).connect(),
      );
      for (final user in [a, b]) {
        user.core.internet.networkChanged({
          'generation': 1,
          'kind': 'wifi',
          'validated': false,
        });
      }
      await Future<void>.delayed(const Duration(milliseconds: 450));
      expect(a.core.relayConnected(b.id), false);
      for (final user in [a, b]) {
        user.core.internet.networkChanged({'generation': 2, 'kind': 'wifi'});
      }
      await waitFor(
        () => a.core.relayConnected(b.id) && b.core.relayConnected(a.id),
        4000,
      );
      await Future<void>.delayed(const Duration(milliseconds: 150));
      final msg = await a.core.sendText(b.id, 'synthetic 001');
      await waitFor(() => msg.status == 'delivered', 4000);
      expect(msg['relayReceipt'], 'HiveMQ');
      final saved = await a.core.db.get('messages', msg.id) as Map;
      expect(saved['relayReceipt'], 'HiveMQ');
      expect(primary.messages, greaterThan(0));
      expect(secondary.messages, greaterThan(0));
      expect(primary.leaked || secondary.leaked, isFalse);
      expect(
        b.state.msgs(a.id)!.where((m) => m.text == msg.text),
        hasLength(1),
      );
      secondary.drop = true;
      final stuck = await a.core.sendText(b.id, 'synthetic 002');
      await waitFor(() => stuck.status == 'out_of_range', 4000);
      expect(a.state.outbox.containsKey(stuck.id), true);
      expect(b.state.msgs(a.id)!.any((m) => m.text == stuck.text), false);
      secondary.drop = false;
      a.core.internet.networkChanged({'generation': 3, 'kind': 'mobile'});
      await waitFor(() => stuck.status == 'delivered', 6000);
      expect(
        b.state.msgs(a.id)!.where((m) => m.text == stuck.text),
        hasLength(1),
      );
    },
  );

  test(
    'late EMQX receipt cannot be attributed to the pending HiveMQ retry',
    () async {
      final primary = RelayFixture()..holdNumber = 2;
      final secondary = RelayFixture()..drop = true;
      await primary.start();
      await secondary.start();
      addTearDown(primary.close);
      addTearDown(secondary.close);
      final (a, b) = await pair(
        ack: 600,
        dial: (url) =>
            (url == relayServers.first ? primary : secondary).connect(),
      );
      for (final user in [a, b]) {
        user.core.internet.networkChanged({'generation': 1, 'kind': 'wifi'});
      }
      await waitFor(
        () => a.core.relayConnected(b.id) && b.core.relayConnected(a.id),
        4000,
      );
      await Future<void>.delayed(const Duration(milliseconds: 200));
      final msg = await a.core.sendText(b.id, 'synthetic lost receipt');
      await waitFor(
        () => primary.release != null && secondary.messages > 0,
        4000,
      );
      expect(msg.status, isNot('delivered'));
      primary.release!();
      await waitFor(() => msg.status == 'delivered', 5000);
      expect(msg['relayReceipt'], 'EMQX');
      expect(
        (await a.core.db.get('messages', msg.id) as Map)['relayReceipt'],
        'EMQX',
      );
      expect(primary.messages, greaterThanOrEqualTo(2));
      expect(secondary.messages, greaterThanOrEqualTo(1));
      expect(
        b.state.msgs(a.id)!.where((m) => m.text == msg.text),
        hasLength(1),
      );
      expect(a.state.outbox.containsKey(msg.id), false);
    },
  );

  test(
    'lost storage receipt retries on alternate broker without a second copy',
    () async {
      final primary = RelayFixture()..dropNumber = 2;
      final secondary = RelayFixture();
      await primary.start();
      await secondary.start();
      addTearDown(primary.close);
      addTearDown(secondary.close);
      final (a, b) = await pair(
        ack: 600,
        dial: (url) =>
            (url == relayServers.first ? primary : secondary).connect(),
      );
      for (final user in [a, b]) {
        user.core.internet.networkChanged({'generation': 1, 'kind': 'wifi'});
      }
      await waitFor(
        () => a.core.relayConnected(b.id) && b.core.relayConnected(a.id),
        4000,
      );
      await Future<void>.delayed(const Duration(milliseconds: 200));
      final msg = await a.core.sendText(b.id, 'synthetic lost receipt');
      await waitFor(() => msg.status == 'delivered', 5000);
      expect(primary.messages, greaterThanOrEqualTo(2));
      expect(secondary.messages, greaterThanOrEqualTo(2));
      expect(
        b.state.msgs(a.id)!.where((m) => m.text == msg.text),
        hasLength(1),
      );
      expect(a.state.outbox.containsKey(msg.id), false);
    },
  );

  test(
    'offline broker and unverified contact never authorize delivery',
    () async {
      final secondary = RelayFixture();
      await secondary.start();
      addTearDown(secondary.close);
      var attempts = 0;
      final (a, b) = await pair(
        dial: (url) async {
          attempts++;
          if (url == relayServers.first) {
            throw const SocketException('unavailable');
          }
          return secondary.connect();
        },
      );
      a.state.contact(b.id)!.verification = 'none';
      a.core.internet.networkChanged({'generation': 1, 'kind': 'mobile'});
      await Future<void>.delayed(const Duration(milliseconds: 500));
      expect(attempts, 0);
      a.state.contact(b.id)!.verification = 'manual';
      b.core.internet.networkChanged({'generation': 1, 'kind': 'wifi'});
      await waitFor(
        () => a.core.relayConnected(b.id) && b.core.relayConnected(a.id),
        4000,
      );
      final msg = await a.core.sendText(b.id, 'synthetic secondary');
      await waitFor(() => msg.status == 'delivered', 4000);
      a.core.internet.restrictToRadio(true);
      expect(a.core.relayConnected(b.id), false);
      b.state.contact(a.id)!.verification = 'none';
      expect(b.core.relayConnected(a.id), false);
    },
  );

  const port = int.fromEnvironment('LOCAL_MQTT_PORT');
  if (port > 0) {
    for (final server in relayServers) {
      final label = server == relayServers.first ? 'EMQX' : 'HiveMQ';
      test(
        'MQTT: local $label slot, delayed peer, encrypted text, receipt, handover and radio isolation',
        () async {
          final (a, b) = await pair(
            dial: (url) {
              if (url != server) {
                throw const SocketException(
                  'other provider disabled in local test',
                );
              }
              return WebSocket.connect(
                'ws://127.0.0.1:$port/mqtt',
                protocols: ['mqtt'],
              );
            },
          );
          a.core.internet.networkChanged({'generation': 1, 'kind': 'wifi'});
          final msg = await a.core.sendText(b.id, 'synthetic relay test');
          await waitFor(() => msg.status == 'out_of_range', 3000);
          await Future<void>.delayed(const Duration(milliseconds: 700));
          b.core.internet.networkChanged({'generation': 1, 'kind': 'mobile'});
          await waitFor(
            () => a.core.relayConnected(b.id) && b.core.relayConnected(a.id),
            5000,
          );
          await waitFor(() => msg.status == 'delivered', 5000);
          expect(msg['deliveryRoute'], 'mqttRelay');
          expect(msg['relayReceipt'], label);
          expect(
            b.state.msgs(a.id)!.where((m) => m.text == msg.text),
            hasLength(1),
          );
          a.core.internet.networkChanged({'generation': 2, 'kind': 'mobile'});
          expect(a.core.relayConnected(b.id), false);
          await waitFor(
            () => a.core.relayConnected(b.id) && b.core.relayConnected(a.id),
            5000,
          );
          b.core.internet.networkChanged({'generation': 2, 'kind': 'wifi'});
          await waitFor(
            () => a.core.relayConnected(b.id) && b.core.relayConnected(a.id),
            5000,
          );
          final reply = await b.core.sendText(a.id, 'synthetic reply');
          await waitFor(() => reply.status == 'delivered', 5000);
          expect(reply['relayReceipt'], label);
          expect(
            a.state.msgs(b.id)!.where((m) => m.text == reply.text),
            hasLength(1),
          );
          final data = random(100 * 1024);
          final attachment = await a.core.sendAttachment(
            b.id,
            file(data, 'image/png'),
            'image',
          );
          await waitFor(() => attachment.status == 'delivered', 8000);
          final got = b.state.msgs(a.id)!.firstWhere((m) => m.att != null);
          expect(await b.core.db.getBin('blobs', got.att!.attId!), data);
          final group = await a.core.createGroup('Example', [b.id]);
          await waitFor(() => b.core.chatOf(group.id) != null, 4000);
          final groupMessage = await a.core.sendText(
            group.id,
            'synthetic group',
          );
          await waitFor(() => groupMessage.status == 'delivered', 5000);
          expect(
            (groupMessage['groupRoutes'] as Map)[b.id]['relayReceipt'],
            label,
          );
          expect(
            b.state.msgs(group.id)!.where((m) => m.text == groupMessage.text),
            hasLength(1),
          );
          a.core.internet.restrictToRadio(true);
          expect(a.core.relayConnected(b.id), false);
          b.state.contact(a.id)!.verification = 'none';
          expect(b.core.relayConnected(a.id), false);
        },
      );
    }
  }
  test(
    'radio-only cancels invitations and never revives old sockets',
    () async {
      final (a, b) = await pair();
      final addr = (await DirectPeer.addresses()).first;
      final invite = await a.core.pairDirect(b.id, host: addr);
      await b.core.pairDirect(a.id, token: invite);
      await waitFor(() => a.core.p2pConnected(b.id), 2000);
      final pending = await a.core.pairDirect(b.id, host: addr);
      expect(a.core.p2pPending(b.id), true);
      a.core.internet.restrictToRadio(true);
      expect(a.core.p2pPending(b.id), false);
      expect(a.core.p2pConnected(b.id), false);
      await waitFor(() => !b.core.p2pConnected(a.id), 2000);
      a.core.internet.restrictToRadio(false);
      expect(a.core.p2pConnected(b.id), false);
      await expectLater(
        b.core.pairDirect(a.id, token: pending),
        throwsA(anything),
      );
      expect(b.core.canPairDirect(a.id), true);
    },
  );

  test(
    'group roster and first chat message both retry on the paired Bluetooth link',
    () async {
      final (a, b) = await pair();
      final sender = a.mesh as _TestLink;
      final node = a.core.nodeOf(b.id)!;
      a.core.onNeighbor({
        'node': node,
        'medium': 'lan',
        'up': true,
        'kbps': 100,
      });
      a.state.neighbors.firstWhere((n) => n.node == node)['links'] = [
        {'medium': 'lan'},
        {'medium': 'ble'},
      ];
      sender.offline = b.mesh.offline = false;
      sender.vias.clear();
      sender.sendHook = (_) async =>
          sender.vias.last == 'localWifi/$node' ? 0 : null;
      final group = await a.core.createGroup('Test', [b.id]);
      await waitFor(() => b.core.chatOf(group.id) != null, 3000);
      expect(sender.vias.take(2), ['localWifi/$node', 'bluetooth/$node']);
      sender.vias.clear();
      final msg = await a.core.sendText(group.id, 'group fallback');
      await waitFor(() => msg.status == 'delivered', 4000);
      expect(sender.vias.take(2), ['localWifi/$node', 'bluetooth/$node']);
      expect(
        b.state.msgs(group.id)!.where((m) => m.text == msg.text),
        hasLength(1),
      );
    },
  );

  test(
    'a returning direct peer preempts only its pending Meshtastic transmission',
    () async {
      final (a, b) = await pair(ack: 8000);
      final sender = a.mesh as _TestLink;
      a.core.onNeighbor({
        'node': 'station',
        'medium': 'lora',
        'up': true,
        'kbps': 1,
      });
      sender.vias.clear();
      sender.sendHook = (_) async => 1; // accepted by radio, no link ACK
      final msg = await a.core.sendText(b.id, 'handover from radio');
      await waitFor(() => sender.vias.contains('radio'), 2000);
      a.core.onNeighbor({
        'node': 'unrelated',
        'medium': 'lan',
        'up': true,
        'kbps': 100,
      });
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(msg.status, isNot('out_of_range'));
      final addr = (await DirectPeer.addresses()).first;
      final invite = await a.core.pairDirect(b.id, host: addr);
      await b.core.pairDirect(a.id, token: invite);
      await waitFor(() => msg.status == 'delivered', 3500);
      expect(sender.vias, ['radio']);
      expect(
        b.state.msgs(a.id)!.where((m) => m.text == msg.text),
        hasLength(1),
      );
      expect(a.state.outbox.containsKey(msg.id), false);
    },
  );

  test(
    'station returning during cooldown retries once after the cooldown',
    () async {
      final (a, b) = await pair(resend: 700);
      final sender = a.mesh as _TestLink;
      a.state.contact(b.id)!.cardAck = true;
      void station(bool up) => a.core.onNeighbor({
        'node': 'station',
        'medium': 'lora',
        'up': up,
        'kbps': 1,
      });
      station(true);
      sender.sendHook = (_) async => 0;
      final msg = await a.core.sendText(b.id, 'short outage');
      await waitFor(() => msg.status == 'out_of_range', 2000);
      expect(sender.vias, ['radio']);
      station(false);
      sender.offline = b.mesh.offline = false;
      sender.sendHook = null;
      station(true);
      await Future<void>.delayed(const Duration(milliseconds: 250));
      expect(sender.vias, ['radio']);
      await waitFor(() => msg.status == 'delivered', 1800);
      expect(sender.vias, ['radio', 'radio']);
      expect(
        b.state.msgs(a.id)!.where((m) => m.text == msg.text),
        hasLength(1),
      );
    },
  );

  test(
    'a deferred station retry respects pause and resumes only once',
    () async {
      final (a, b) = await pair(resend: 700);
      final sender = a.mesh as _TestLink;
      a.state.contact(b.id)!.cardAck = true;
      void station(bool up) => a.core.onNeighbor({
        'node': 'station',
        'medium': 'lora',
        'up': up,
        'kbps': 1,
      });
      station(true);
      sender.sendHook = (_) async => 0;
      final msg = await a.core.sendText(b.id, 'paused radio');
      await waitFor(() => msg.status == 'out_of_range', 2000);
      station(false);
      sender.offline = b.mesh.offline = false;
      sender.sendHook = null;
      station(true);
      await Future<void>.delayed(const Duration(milliseconds: 250));
      await a.core.setRetryPaused(msg.id, true);
      await Future<void>.delayed(const Duration(milliseconds: 650));
      expect(sender.vias, ['radio']);
      expect(a.state.outbox.containsKey(msg.id), true);
      await a.core.setRetryPaused(msg.id, false);
      await waitFor(() => msg.status == 'delivered', 2000);
      expect(sender.vias, ['radio', 'radio']);
      expect(
        b.state.msgs(a.id)!.where((m) => m.text == msg.text),
        hasLength(1),
      );
    },
  );

  test(
    'peer storage proof finishes Bluetooth even when the link ACK is lost',
    () async {
      final (a, b) = await pair(ack: 8000);
      final sender = a.mesh as _TestLink;
      final node = a.core.nodeOf(b.id)!;
      a.state.contact(b.id)!['savedV1'] = true;
      a.core.onNeighbor({
        'node': node,
        'medium': 'ble',
        'up': true,
        'kbps': 100,
      });
      sender.offline = b.mesh.offline = false;
      sender.sendHook = (pkt) async {
        b.mesh.emit('packet', {'packet': pkt, 'from': sender.node});
        return 1;
      };
      final msg = await a.core.sendText(b.id, 'lost link ack');
      await waitFor(() => msg.status == 'delivered', 2000);
      await waitFor(() => msg['deliveryRoute'] == 'bluetooth', 1200);
      expect(sender.vias, ['bluetooth/$node']);
      expect(
        b.state.msgs(a.id)!.where((m) => m.text == msg.text),
        hasLength(1),
      );
    },
  );

  test(
    'lost TCP while awaiting storage proof immediately retries over Bluetooth',
    () async {
      final (a, b) = await pair(ack: 8000);
      final addr = (await DirectPeer.addresses()).first;
      final invite = await a.core.pairDirect(b.id, host: addr);
      await b.core.pairDirect(a.id, token: invite);
      await waitFor(() => a.core.p2pConnected(b.id), 2000);
      a.core.internet.networkChanged({'generation': 1, 'kind': 'mobile'});
      final node = a.core.nodeOf(b.id)!;
      a.core.onNeighbor({
        'node': node,
        'medium': 'ble',
        'up': true,
        'kbps': 100,
      });
      final sender = a.mesh as _TestLink, receiver = b.mesh as _TestLink;
      sender.offline = receiver.offline = false;
      sender.vias.clear();
      var dropped = false;
      receiver.onOpen = () {
        receiver.onOpen = null;
        dropped = b.core.p2pConnected(a.id);
        b.core.disconnectPeer(a.id);
      };
      final msg = await a.core.sendText(b.id, 'handover');
      await waitFor(() => msg.status == 'delivered', 3500);
      expect(dropped, true);
      expect(sender.vias, ['bluetooth/$node']);
      expect(
        b.state.msgs(a.id)!.where((m) => m.text == msg.text),
        hasLength(1),
      );
      expect(a.state.outbox.containsKey(msg.id), false);
    },
  );

  test(
    'two cores drain an offline message and receive a saved receipt over direct TCP',
    () async {
      final (a, b) = await pair();
      final addr = (await DirectPeer.addresses()).first;
      final msg = await a.core.sendText(b.id, 'saved after pairing');
      await waitFor(() => msg.status == 'out_of_range', 3000);
      final invite = await a.core.pairDirect(b.id, host: addr);
      await b.core.pairDirect(a.id, token: invite);
      await waitFor(() => msg.status == 'delivered', 5000);
      expect(
        b.state.msgs(a.id)!.where((x) => x.text == msg.text),
        hasLength(1),
      );
      expect(a.core.p2pConnected(b.id), true);
      final second = await b.core.sendText(a.id, 'reply');
      await waitFor(() => second.status == 'delivered', 5000);
      expect(
        a.state.msgs(b.id)!.where((x) => x.text == second.text),
        hasLength(1),
      );
      expect(
        await a.core.sharePosition(
          b.id,
          a.state.contact(b.id)!.ik!,
          active: () => true,
          timestamp: DateTime.now().millisecondsSinceEpoch,
          point: (lat: 44.01, lon: 26.0, accuracy: 4),
        ),
        true,
      );
      final data = random(100 * 1024);
      final attachment = await a.core.sendAttachment(
        b.id,
        file(data, 'image/png'),
        'image',
      );
      await waitFor(() => attachment.status == 'delivered', 8000);
      final got = b.state.msgs(a.id)!.firstWhere((m) => m.att != null);
      expect(await b.core.db.getBin('blobs', got.att!.attId!), data);
      a.core.disconnectPeer(b.id);
      await waitFor(() => !b.core.p2pConnected(a.id), 2000);
      final node = a.core.nodeOf(b.id)!;
      for (final pair in [(node, 'ble'), ('station', 'lora')]) {
        a.core.onNeighbor({
          'node': pair.$1,
          'medium': pair.$2,
          'up': true,
          'kbps': 100,
        });
      }
      final link = a.mesh as _TestLink;
      link.vias.clear();
      link.sendHook = (_) async => 0;
      final queued = await a.core.sendText(b.id, 'offline');
      await waitFor(() => queued.status == 'out_of_range', 3000);
      expect(link.vias, ['bluetooth/$node', 'radio']);
      expect(a.state.outbox.containsKey(queued.id), true);

      // Change the available medium during the first attempt, without
      // issuing another send or generating a second logical message.
      final neighbor = a.state.neighbors.firstWhere((n) => n.node == node);
      neighbor['medium'] = 'lan';
      link.vias.clear();
      link.offline = b.mesh.offline = false;
      link.sendHook = (_) async {
        if (link.vias.last == 'localWifi/$node') {
          neighbor['medium'] = 'ble';
          return 0;
        }
        return null;
      };
      await a.core.retry(queued.id);
      await waitFor(() => queued.status == 'delivered', 4000);
      expect(link.vias, ['localWifi/$node', 'bluetooth/$node']);
      expect(
        b.state.msgs(a.id)!.where((m) => m.text == queued.text),
        hasLength(1),
      );
      expect(a.state.outbox.containsKey(queued.id), false);

      link.vias.clear();
      link.sendHook = (_) async => link.vias.last == 'radio' ? null : 0;
      final last = await a.core.sendText(b.id, 'radio fallback');
      await waitFor(() => last.status == 'delivered', 4000);
      expect(link.vias, ['bluetooth/$node', 'radio']);
      expect(
        b.state.msgs(a.id)!.where((m) => m.text == last.text),
        hasLength(1),
      );

      a.core.onNeighbor({'node': node, 'up': false});
      a.core.onNeighbor({'node': 'station', 'up': false});
      final contact = a.state.contact(b.id)!;
      contact.cardAck = true;
      contact['loraAt'] = 0;
      final waiting = await a.core.sendText(b.id, 'station returns');
      await waitFor(() => waiting.status == 'out_of_range', 3000);
      await Future<void>.delayed(const Duration(milliseconds: 200));
      link.vias.clear();
      a.core.onNeighbor({
        'node': 'station',
        'up': true,
        'medium': 'lora',
        'kbps': 1,
      });
      await waitFor(() => waiting.status == 'delivered', 4000);
      expect(link.vias, ['radio']);
    },
  );
}
