import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:ripplo/core/app_state.dart';
import 'package:ripplo/crypto/database_vault.dart';
import 'package:ripplo/data/app_database.dart';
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

  for (final paged in [true, false]) {
    test(
      'authenticated image prefetch follows the live attachment paged=$paged',
      () async {
        final a = await user('Ana');
        addTearDown(a.core.close);
        a.core.ensureChat('dan', 'direct', 'Dan');
        final db = a.core.db;
        final live = a.state.list<Msg>();
        a.state.messages['dan'] = live;
        for (final name in ['same', 'changed']) {
          await db.putBin('blobs', name, Uint8List.fromList([4, 5]));
          final row = {
            'id': name,
            'chatId': 'dan',
            'from': 'dan',
            'ts': 1,
            'status': 'received',
            'att': {'kind': 'image', 'attId': name, 'size': 2},
          };
          await db.putMsg(row);
          live.add(
            Msg(
              a.state.map({
                ...row,
                if (name == 'changed')
                  'att': {'kind': 'image', 'attId': 'replacement', 'size': 2},
              }),
            ),
          );
        }
        if (paged) {
          final cursor = await db.history('dan');
          addTearDown(cursor.close);
          await a.core.showHistory(cursor, current: () => true);
        } else {
          await a.core.loadMessages('dan');
        }
        final rows = a.state.msgs('dan')!;
        expect(rows.singleWhere((r) => r.id == 'same').att!.bytes, [4, 5]);
        expect(rows.singleWhere((r) => r.id == 'changed').att!.bytes, isNull);
      },
    );

    test(
      'damaged preview does not block authenticated history paged=$paged',
      () async {
        final a = await user('Ana');
        addTearDown(a.core.close);
        a.core.ensureChat('dan', 'direct', 'Dan');
        final raw = MemoryRawStore();
        final previous = a.core.db;
        final db = Db(raw, Vault(Uint8List(32)));
        a.core.dbOrNull = db;
        addTearDown(() async {
          a.core.dbOrNull = previous;
          await db.close();
        });
        await raw.put('blobs', 'bad', Uint8List(35));
        await db.putMsg({
          'id': 'pic',
          'chatId': 'dan',
          'from': 'dan',
          'ts': 1,
          'att': {'kind': 'image', 'attId': 'bad', 'size': 7},
        });
        await db.putMsg({
          'id': 'text',
          'chatId': 'dan',
          'from': 'dan',
          'ts': 2,
          'text': 'salut',
        });
        if (paged) {
          final cursor = await db.history('dan');
          addTearDown(cursor.close);
          await a.core.showHistory(cursor, current: () => true);
        } else {
          await a.core.loadMessages('dan');
        }
        final rows = a.state.msgs('dan')!;
        expect(rows.last.text, 'salut');
        expect(rows.first.att!.bytes, isNull);
        expect(
          await codeOf(a.core.readMedia(rows.first.att!)),
          'decrypt_failed',
        );
      },
    );
  }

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
