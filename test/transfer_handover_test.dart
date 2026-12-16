import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:ripplo/core/app_state.dart';
import 'package:ripplo/core/messenger_core.dart';
import 'package:ripplo/crypto/attachment_encryption.dart';
import 'package:ripplo/data/app_database.dart';
import 'package:ripplo/mesh/mesh_packet.dart';
import 'package:ripplo/util/byte_encoding.dart';

import 'core_msgs_test.dart' hide main;
import 'internet_routes_test.dart' show StableMesh;

void main() {
  late User a, b;
  late StableMesh mesh;
  final data = Uint8List.fromList(
    List.generate(8 * chunkSize + 39, (i) => i % 233),
  );

  void link(String medium, {bool up = true, User? peer}) {
    a.core.onNeighbor({
      'node': a.core.nodeOf((peer ?? b).id)!,
      'medium': medium,
      'kbps': 100,
      'up': up,
    });
  }

  Future<Msg> send(String kind, [String? chat]) {
    final mime = switch (kind) {
      'image' => 'image/jpeg',
      'video' => 'video/mp4',
      'voice' => 'audio/webm',
      _ => 'application/octet-stream',
    };
    return a.core.sendAttachment(
      chat ?? b.id,
      file(data, mime),
      kind,
      name: 'traseu.bin',
      caption: 'Traseu',
    );
  }

  Future<void> checkSaved(Msg m) async {
    await waitFor(() => m.status == 'delivered', 4000);
    expect(m.progress, 1);
    expect(m.delivered, 1);
    final files = b.state.msgs(a.id)!.where((x) => x.att != null);
    expect(files, hasLength(1));
    expect(files.single.text, 'Traseu');
    expect(await b.core.readMedia(files.single.att!), data);
    expect(await a.core.db.isQueued(m.id), false);
  }

  setUp(() async {
    nodes.clear();
    mesh = StableMesh();
    final core = Core(
      mesh: mesh,
      raw: MemoryRawStore(),
      notifier: (_) {},
      timing: {...timing, 'tries': 1, 'fileCheck': 6000, 'chunkAck': 6000},
    );
    await core.init();
    await core.createProfile('Ana');
    a = User(mesh, core, core.state.profile!.ripploId, core.myInviteLink());
    b = await user('Mara');
    await a.core.addContactFromLink(b.link);
    await unlock(a, b);
    mesh.vias.clear();
  });

  tearDown(() async {
    await a.core.close();
    await b.core.close();
  });

  for (final kind in ['file', 'video', 'image', 'voice']) {
    test(
      '$kind switches Wi-Fi to BLE without resending stored chunks',
      () async {
        link('lan');
        final old = <Uint8List>[];
        final replacement = <int>[];
        final ids = <String>{};
        var switched = false;
        Uint8List? held;
        mesh.sendHook = (bytes) async {
          final p = decodePacket(bytes);
          if (p.payload.first != 2) return null;
          final chunk = parseChunk(p.payload);
          ids.add(hex(chunk.attId));
          if (!switched) {
            old.add(bytes);
            if (chunk.index < 2) {
              // The recipient saved the data but its Wi-Fi ACK was lost.
              b.mesh.emit('packet', {'packet': bytes, 'from': mesh.node});
            }
            return 1;
          }
          replacement.add(chunk.index);
          if (held == null) {
            held = bytes;
            return 1;
          }
          return null;
        };
        final m = await send(kind);
        await waitFor(
          () =>
              old.length == 4 &&
              b.core.pending.values.firstOrNull?['count'] == 2,
        );
        switched = true;
        link('ble');
        await waitFor(() => held != null, 2500);
        // A delayed Wi-Fi ACK cannot release the first Bluetooth packet.
        mesh.emit('packet', {
          'packet': encodePacket(
            type: PacketType.ack,
            dest: decodePacket(old[2]).id,
          ),
          'from': 'self',
        });
        await pause(40);
        expect(replacement, [2]);
        expect(pktId(held!), isNot(pktId(old[2])));
        expect(m.progress, closeTo(2 / 9, .00001));
        await mesh.rawSend(held!);
        await checkSaved(m);
        expect(ids, hasLength(1));
        expect(replacement, [2, 3, 4, 5, 6, 7, 8]);
        expect(m['reusedChunks'], 2);
        expect(m['deliveryRoute'], 'bluetooth');
        expect(mesh.vias.toSet(), {a.core.nodeOf(b.id)});
      },
    );
  }

  test('L2CAP has two outstanding chunks and Wi-Fi restores four', () async {
    link('l2cap');
    final held = <Uint8List>[];
    var block = true;
    mesh.sendHook = (bytes) async {
      if (block && decodePacket(bytes).payload.first == 2) {
        held.add(bytes);
        return 1;
      }
      return null;
    };
    final m = await send('video');
    await waitFor(() => held.length >= 2);
    await pause(25);
    expect(held, hasLength(2));
    held.clear();
    link('wifi-direct');
    await waitFor(() => held.length >= 4, 2500);
    expect(held, hasLength(4));
    block = false;
    for (final bytes in held.reversed) {
      await mesh.rawSend(bytes);
    }
    await checkSaved(m);
    expect(m['deliveryRoute'], 'localWifi');
  });

  for (final interruptedReply in [1, 2]) {
    test(
      'switch while waiting for storage response $interruptedReply replaces the challenge',
      () async {
        link('lan');
        var replies = 0;
        var chunks = 0;
        Uint8List? old;
        mesh.sendHook = (bytes) async {
          if (decodePacket(bytes).payload.first == 2) chunks++;
          return null;
        };
        b.mesh.sendHook = (bytes) async {
          if (decodePacket(bytes).payload.first == 3 &&
              ++replies == interruptedReply) {
            old = bytes;
            return 1;
          }
          return null;
        };
        final m = await send('file');
        await waitFor(() => old != null);
        expect(m.status, 'sending');
        link('ble');
        await waitFor(() => replies > interruptedReply, 2500);
        await b.mesh.rawSend(old!);
        await checkSaved(m);
        expect(chunks, 9);
        expect(replies, 3);
      },
    );
  }

  test(
    'no direct path means no spill onto radio or unrelated phones',
    () async {
      link('lan');
      a.core.onNeighbor({'node': 'station', 'medium': 'lora', 'up': true});
      a.core.onNeighbor({'node': 'other', 'medium': 'ble', 'up': true});
      var stopped = true;
      var parts = 0;
      mesh.sendHook = (bytes) async {
        if (decodePacket(bytes).payload.first == 2) {
          parts++;
          if (stopped) return 1;
        }
        return null;
      };
      final m = await send('image');
      await waitFor(() => parts == 4);
      link('lan', up: false);
      await waitFor(() => m.waiting, 2000);
      expect(await a.core.db.isQueued(m.id), true);
      expect(mesh.vias.toSet(), {a.core.nodeOf(b.id)});
      stopped = false;
      link('ble');
      await checkSaved(m);
      expect(mesh.vias.toSet(), {a.core.nodeOf(b.id)});
    },
  );

  test(
    'a stalled group member does not delay a saved copy for another',
    () async {
      final c = await user('Dan');
      addTearDown(c.core.close);
      await a.core.addContactFromLink(c.link);
      await unlock(a, c);
      final group = await a.core.createGroup('Drum', [b.id, c.id]);
      await waitFor(
        () => [
          b,
          c,
        ].every((u) => u.state.chats.any((chat) => chat.id == group.id)),
      );
      link('wifi-direct');
      link('ble', peer: c);
      Uint8List? held;
      mesh.sendHook = (bytes) async {
        final p = decodePacket(bytes);
        if (p.payload.first == 2 && hex(p.dest) == c.mesh.tag && held == null) {
          held = bytes;
          return 1;
        }
        return null;
      };
      final m = await send('file', group.id);
      await waitFor(() => held != null && m.delivered == 1, 4000);
      expect(m.undelivered, [c.id]);
      expect(m.status, 'sending');
      expect(await b.core.readMedia(withAtt(b, group.id)!.att!), data);
      await mesh.rawSend(held!);
      await waitFor(() => m.status == 'delivered', 4000);
      expect(m.delivered, 2);
      expect(await c.core.readMedia(withAtt(c, group.id)!.att!), data);
      expect(m.progress, 1);
    },
  );
  test(
    'repair an ACKed but missing fragment without retransmitting the rest',
    () async {
      link('lan');
      final sent = <int>[];
      mesh.sendHook = (bytes) async {
        final p = decodePacket(bytes);
        if (p.payload.first != 2) return null;
        final index = parseChunk(p.payload).index;
        if (index == 3 && !sent.contains(index)) {
          sent.add(index);
          mesh.emit('packet', {
            'packet': encodePacket(type: PacketType.ack, dest: p.id),
            'from': 'self',
          });
          return 1;
        }
        sent.add(index);
        return null;
      };
      final m = await send('video');
      await checkSaved(m);
      expect(sent, unorderedEquals([0, 1, 2, 3, 4, 5, 6, 7, 8, 3]));
      expect(m['reusedChunks'], 8);
    },
  );

  test('a late chunk cannot reopen a completed transfer', () async {
    link('ble');
    Uint8List? held;
    mesh.sendHook = (bytes) async {
      if (decodePacket(bytes).payload.first == 2) held ??= bytes;
      return null;
    };
    final m = await send('image');
    await checkSaved(m);
    final old = decodePacket(held!);
    await b.core.onChunk(old);
    expect(b.core.pending, isEmpty);
    expect(
      await b.core.db.keysByPrefix(
        'chunks',
        hex(parseChunk(old.payload).attId),
      ),
      isEmpty,
    );
  });

  test(
    'sealed storage state can arrive even if the request ACK is lost',
    () async {
      link('lan');
      mesh.sendHook = (bytes) async {
        if (decodePacket(bytes).payload.first != 3) return null;
        b.mesh.emit('packet', {'packet': bytes, 'from': mesh.node});
        return 1;
      };
      final m = await send('file');
      await checkSaved(m);
      expect(a.core.waits, isEmpty);
    },
  );
}
