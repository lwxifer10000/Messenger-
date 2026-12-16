import 'dart:async';
import 'dart:typed_data';
import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart' show debugPrint;
import 'package:flutter_test/flutter_test.dart';
import 'package:ripplo/core/messenger_core.dart';
import 'package:ripplo/crypto/attachment_encryption.dart';
import 'package:ripplo/mesh/mesh_packet.dart';
import 'package:ripplo/util/byte_encoding.dart' show hex;
import '../test/core_msgs_test.dart' hide main;

void main() {
  test('maximum-size video with four connection changes', () async {
    nodes.clear();
    final a = await user('Ana', {
      ...timing,
      'tries': 1,
      'fileCheck': 60000,
      'ack': 60000,
    });
    final b = await user('Mara');
    addTearDown(a.core.close);
    addTearDown(b.core.close);
    await a.core.addContactFromLink(b.link);
    await unlock(a, b);
    void link(String medium) {
      a.core.onNeighbor({
        'node': a.core.nodeOf(b.id)!,
        'medium': medium,
        'up': true,
      });
    }

    link('lan');
    final changes = {80: 'ble', 180: 'wifi-direct', 310: 'l2cap', 470: 'lan'};
    final ids = <String>{};
    final accepted = <int>{};
    final data = Uint8List(maxFile);
    for (int i = 0; i < data.length; ++i) {
      data[i] = (i * 389 + (i >> 7)) & 255;
    }
    var blocked = false;
    var duplicates = 0;
    a.mesh.sendHook = (raw) async {
      final p = decodePacket(raw);
      if (p.payload.first == 2) {
        final part = parseChunk(p.payload);
        ids.add(hex(part.attId));
        final newMedium = changes.remove(part.index);
        if (newMedium != null) {
          blocked = true;
          scheduleMicrotask(() {
            link(newMedium);
            blocked = false;
          });
        }
        if (blocked) return 1;
        if (!accepted.add(part.index)) ++duplicates;
      }
      return null;
    };
    final m = await a.core.sendAttachment(
      b.id,
      file(data, 'video/mp4'),
      'video',
    );
    await waitFor(() => m.waiting || m.status == 'delivered', 155000);
    expect(m.status, 'delivered');
    expect(m.progress, 1);
    expect(ids.length, 1);
    expect(changes, isEmpty);
    expect(accepted.length, 641);
    expect(duplicates, 0);
    final media = b.state.msgs(a.id)!.where((x) => x.att != null).single;
    final bytes = await b.core.readMedia(media.att!);
    expect(sha256.convert(bytes!).toString(), sha256.convert(data).toString());
    expect(b.core.pending, isEmpty);
    debugPrint(
      'Matched ${bytes.length} bytes, ${accepted.length} unique parts, ${m["reusedChunks"]} reused, SHA-256 ${sha256.convert(data)}',
    );
  }, timeout: const Timeout(Duration(minutes: 3)));
}
