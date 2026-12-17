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

  test(
    'withdrawal clears an unopened reply and does not restore a later quote',
    () async {
      final a = await user('Ana'), b = await user('Dan');
      await a.core.addContactFromLink(b.link);
      await unlock(a, b);
      final first = await a.core.sendText(b.id, 'private');
      final local = '${a.id}.${first.id}';
      await waitFor(() => b.state.msgs(a.id)?.any((m) => m.id == local));
      final reply = await b.core.sendText(a.id, 'reply', local);
      await waitFor(() => reply.status == 'delivered');
      await b.core.db.waitForMessage(reply.id);
      final quote = Map.of(reply.re!);
      b.state.messages.clear();
      b.core.loaded.clear();
      await b.core.onAppMessage(a.id, {'t': 'unsend', 'id': first.id});
      final stored = await b.core.db.get('messages', reply.id) as Map;
      expect(stored['re'], isNot(contains('text')));
      expect(stored['text'], 'reply');
      expect(b.core.parseRe(quote), isNot(contains('text')));
      expect(await b.core.db.hasMsg(local), false);
    },
  );
}
