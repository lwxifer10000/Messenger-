import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'core_msgs_test.dart' hide main;

void main() {
  setUp(nodes.clear);
  test(
    'two callers share history and media loads only when requested',
    () async {
      final a = await user('Ana'), b = await user('Dan');
      await a.core.addContactFromLink(b.link);
      a.core.ensureChat(b.id, 'direct', 'Dan');
      final db = a.core.db;
      for (final (i, kind) in ['video', 'voice', 'image'].indexed) {
        await db.putBin('blobs', 'blob$i', Uint8List.fromList([i, 1, 2]));
        await db.putMsg({
          'id': 'id$i',
          'from': b.id,
          'chatId': b.id,
          'ts': i,
          'att': {'kind': kind, 'attId': 'blob$i', 'size': 3},
        });
      }
      final first = a.core.loadMessages(b.id);
      final second = a.core.loadMessages(b.id);
      expect(identical(first, second), isTrue);
      final rows = await second;
      expect(rows.length, 3);
      expect(rows.last.att!.bytes, [2, 1, 2]);
      for (final i in [0, 1]) {
        final att = rows[i].att!;
        expect(att.bytes, isNull);
        expect(await a.core.readMedia(att), [i, 1, 2]);
        expect(att.bytes, isNull);
      }
    },
  );

  test('old images remain accessible without eager decryption', () async {
    final a = await user('Ana'), b = await user('Dan');
    await a.core.addContactFromLink(b.link);
    a.core.ensureChat(b.id, 'direct', 'Dan');
    final db = a.core.db;
    await db.putBin('blobs', 'picture', Uint8List.fromList([1, 2]));
    for (var i = 0; i <= 50; i++) {
      await db.putMsg({
        'id': 'id$i',
        'from': b.id,
        'chatId': b.id,
        'ts': i,
        if (i == 0) 'att': {'kind': 'image', 'attId': 'picture', 'size': 2},
      });
    }
    final rows = await a.core.loadMessages(b.id);
    expect(rows.length, 51);
    final att = rows.first.att!;
    expect(att.bytes, isNull);
    expect(await a.core.readMedia(att), [1, 2]);
  });
}
