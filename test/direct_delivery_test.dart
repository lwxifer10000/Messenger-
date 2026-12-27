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
    'migration retires profiles without silently loosening alert or receipt settings',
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
      expect(settings.containsKey('securityProfile'), false);
      expect(settings.containsKey('torOnion'), false);
      expect(settings['language'], 'ro');
      expect(current.state.settings.readReceipts, false);
      expect(current.state.settings.privateAlerts, true);
      expect(current.mobile.supported, false);
    },
  );

  Future<(User, User)> pair({int ack = 1500, int resend = 150}) async {
    nodes.clear();
    final key = random(32);
    Future<User> make(String name) async {
      final mesh = _TestLink(key)..offline = true;
      final core = Core(
        mesh: mesh,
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
