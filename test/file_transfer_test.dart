import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:ripplo/core/app_state.dart';
import 'package:ripplo/crypto/attachment_encryption.dart';
import 'package:ripplo/crypto/contact_card_codec.dart' show parseLink;
import 'package:ripplo/mesh/mesh_packet.dart';
import 'package:ripplo/util/byte_encoding.dart';
import 'package:ripplo/util/document_name.dart';

import 'core_msgs_test.dart' hide main;

void main() {
  late User a, b;
  final data = Uint8List.fromList(
    List.generate(8 * chunkSize + 80, (i) => i % 251),
  );
  final parts = <int>[];
  final ids = <String>{};
  Future<Msg> document([String? chat]) => a.core.sendAttachment(
    chat ?? b.id,
    file(data, 'application/pdf'),
    'file',
    name: '../Traseu.pdf',
    caption: 'Harta',
  );
  void cutLink() {
    a.mesh.sendHook = (bytes) async {
      final p = decodePacket(bytes);
      if (p.type == PacketType.data && p.payload.first == 2) {
        final part = parseChunk(p.payload);
        parts.add(part.index);
        ids.add(hex(part.attId));
        if (part.index == 2) b.mesh.offline = true;
        return a.mesh.rawSend(bytes);
      }
      return null;
    };
  }

  setUp(() async {
    nodes.clear();
    parts.clear();
    ids.clear();
    a = await user('Ana', {
      ...timing,
      'tries': 1,
      'fileCheck': 750,
      'chunkAck': 800,
    });
    b = await user('Mara');
    await a.core.addContactFromLink(b.link);
    await unlock(a, b);
  });

  test(
    'document is acknowledged only after storage, with a safe name',
    () async {
      final m = await document();
      await waitFor(() => m.waiting || m.status == 'delivered', 4000);
      expect(m.status, 'delivered');
      final got = withAtt(b, a.id)!;
      expect(got.att!.kind, 'file');
      expect(got.att!['name'], 'Traseu.pdf');
      expect(got.att!.mime, 'application/octet-stream');
      expect(got.text, 'Harta');
      expect(await b.core.readMedia(got.att!), data);
      expect(await a.core.readMedia(m.att!), data);
      expect(await a.core.db.pendingMessages(), isEmpty);
      await waitFor(() => a.state.outbox.isEmpty);
      await pause(30);
      expect(await a.core.db.keysByPrefix('transfers', 'send'), isEmpty);
    },
  );

  test('a document can be the first reply to an incoming message', () async {
    final c = await user('Ion');
    // A public card has no invitation token.
    await c.core.addCard(parseLink(a.link).card, 'people');
    await c.core.sendText(a.id, 'Hi');
    await waitFor(() => a.state.contact(c.id)?.card, 4000);
    expect(a.state.contact(c.id)!.addedVia, 'incoming');
    final m = await document(c.id);
    await waitFor(() => m.waiting || m.status == 'delivered', 4000);
    expect(m.status, 'delivered');
    expect(withAtt(c, a.id)!.att!['name'], 'Traseu.pdf');
  });

  test('recover after interruption between chunk and index writes', () async {
    cutLink();
    final m = await document();
    await waitFor(() => m.waiting, 4000);
    await waitFor(() => b.core.pending.values.firstOrNull?['count'] == 2, 4000);
    b.core.pending.values.first['count'] = 1;
    b.mesh.offline = false;
    a.mesh.sendHook = null;
    await a.core.retry(m.id);
    expect(m.status, 'delivered');
    expect(m['reusedChunks'], isNull);
    expect(await b.core.readMedia(withAtt(b, a.id)!.att!), data);
  });
  test('only missing fragments are sent after outbox recovery', () async {
    cutLink();
    final m = await document();
    await waitFor(() => m.waiting);
    await waitFor(() => b.core.pending.values.firstOrNull?['count'] == 2);
    expect(await a.core.db.has('transfers', 'send/${m.id}'), isTrue);
    a.state.messages.clear();
    await a.core.recoverOutbox();
    final restored = a.state.outbox[m.id]!;
    parts.clear();
    b.mesh.offline = false;
    a.mesh.sendHook = (bytes) async {
      final p = decodePacket(bytes);
      if (p.type == PacketType.data && p.payload.first == 2) {
        final part = parseChunk(p.payload);
        parts.add(part.index);
        ids.add(hex(part.attId));
      }
      return null;
    };
    await a.core.retry(m.id);
    expect(restored.status, 'delivered');
    expect(restored['reusedChunks'], 2);
    expect(ids, hasLength(1));
    expect(parts, unorderedEquals([2, 3, 4, 5, 6, 7, 8]));
    expect(await b.core.readMedia(withAtt(b, a.id)!.att!), data);
    expect(b.core.pending, isEmpty);
    expect(await a.core.db.keysByPrefix('transfers', 'send'), isEmpty);
  });

  test(
    'media uses the same resume protocol and falls back on expiration',
    () async {
      cutLink();
      final m = await a.core.sendAttachment(
        b.id,
        file(data, 'image/jpeg'),
        'image',
      );
      await waitFor(() => m.waiting);
      await waitFor(() => b.core.pending.values.firstOrNull?['count'] == 2);
      b.core.pending.values.first['ts'] = 0;
      b.mesh.offline = false;
      a.mesh.sendHook = null;
      await a.core.retry(m.id);
      expect(m.status, 'delivered');
      expect(m['reusedChunks'], isNull);
      await waitFor(() => withAtt(b, a.id) != null);
      expect(withAtt(b, a.id)!.att!.bytes, data);
    },
  );

  test(
    'lost final receipt is recovered without duplicating the file',
    () async {
      var replies = 0;
      b.mesh.sendHook = (bytes) async {
        final p = decodePacket(bytes);
        if (p.type == PacketType.data &&
            p.payload.first == 3 &&
            ++replies == 2) {
          return 1;
        }
        return null;
      };
      final m = await document();
      await waitFor(() => m.waiting, 4000);
      expect(withAtt(b, a.id), isNotNull);
      expect(await a.core.db.isQueued(m.id), isTrue);
      b.mesh.sendHook = null;
      int count = 0;
      a.mesh.sendHook = (bytes) async {
        if (decodePacket(bytes).payload.first == 2) count++;
        return null;
      };
      await a.core.retry(m.id);
      expect(m.status, 'delivered');
      expect(count, 0);
      expect(b.state.msgs(a.id)!.where((x) => x.att != null), hasLength(1));
    },
  );

  test('no document chunks without reply from a compatible peer', () async {
    b.mesh.sendHook = (bytes) async =>
        decodePacket(bytes).payload.first == 3 ? 1 : null;
    final m = await document();
    await waitFor(() => m.waiting, 4000);
    expect(b.core.pending, isEmpty);
    expect(withAtt(b, a.id), isNull);
    await a.core.removeMessage(b.id, m.id);
    expect(await a.core.db.keysByPrefix('transfers', 'send'), isEmpty);
  });

  test('corrupt data does not produce a document receipt', () async {
    a.mesh.sendHook = (bytes) async {
      final p = decodePacket(bytes);
      if (p.type == PacketType.data && p.payload.first == 2) {
        bytes[bytes.length - 1] ^= 1;
      }
      return null;
    };
    final m = await document();
    await waitFor(() => m.waiting, 4000);
    expect(withAtt(b, a.id), isNull);
    a.mesh.sendHook = null;
    await a.core.retry(m.id);
    expect(m.status, 'delivered');
    expect(await b.core.readMedia(withAtt(b, a.id)!.att!), data);
  });
  test('group retry transfers only to the missing member', () async {
    final c = await user('Ion');
    await a.core.addContactFromLink(c.link);
    await unlock(a, c);
    final g = await a.core.createGroup('Grup', [b.id, c.id]);
    await waitFor(
      () => [b, c].every((u) => u.state.chats.any((chat) => chat.id == g.id)),
      4000,
    );
    c.mesh.offline = true;
    final m = await document(g.id);
    await waitFor(() => m.waiting, 4000);
    expect(m.undelivered, [c.id]);
    expect(withAtt(b, g.id), isNotNull);
    c.mesh.offline = false;
    final targets = <String>{};
    a.mesh.sendHook = (bytes) async {
      final p = decodePacket(bytes);
      if (p.type == PacketType.data && p.payload.first == 2) {
        targets.add(hex(p.dest));
      }
      return null;
    };
    await a.core.retry(m.id);
    expect(m.status, 'delivered');
    expect(m.delivered, 2);
    expect(targets, {c.mesh.tag});
    expect(await c.core.readMedia(withAtt(c, g.id)!.att!), data);
    expect(b.state.msgs(g.id)!.where((x) => x.att != null), hasLength(1));
  });
  test('file names cannot escape a path or hide an extension', () {
    expect(documentName('C:\\folder\\file\u202e.pdf'), 'file.pdf');
    expect(documentName('../..'), 'attachment.bin');
    expect(documentName(null), 'attachment.bin');
    expect(documentName('a' * 300 + '.txt'), endsWith('.txt'));
  });
}
