import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:ripplo/data/app_database.dart';
import 'package:ripplo/crypto/database_vault.dart';
import 'core_msgs_test.dart' hide main;

class _Paused extends MemoryRawStore {
  final read = Completer<void>();
  final resume = Completer<void>();
  @override
  Future<List<(String, Uint8List)>> byIdx(String idx) async {
    final rows = await super.byIdx(idx);
    if (!read.isCompleted) {
      read.complete();
      await resume.future;
    }
    return rows;
  }
}

Map<String, Object?> row(int i, {String chat = 'c'}) => {
  'id': 'm$i',
  'chatId': chat,
  'ts': i ~/ 2,
  'from': chat,
  'text': 'message $i',
  'status': 'received',
};

void main() {
  test('229 concurrent reply, reaction and transfer edits survive a compact history scan', () async {
    final raw = _Paused();
    final db = Db(raw, Vault(Uint8List(32)));
    addTearDown(db.close);
    for (var n = 0; n < 180; n++) {
      await db.putMsg(row(n));
    }
    final opening = db.history('c');
    await raw.read.future;
    await db.putMsg({...row(1), 'text': 'old' * 1024, 'status': 'xftpSending'});
    await db.putMsg({...row(175), 're': {'mid': 'm2'}});
    await db.putMsg({...row(190), 'reaction': 1, 're': {'mid': 'm175'}});
    await db.delMsg('m179');
    raw.resume.complete();
    final cursor = await opening;
    addTearDown(cursor.close);
    final latest = await cursor.read();
    expect(latest.ids, hasLength(HistoryCursor.size));
    expect(latest.ids.last, 'm178');
    expect(latest.rows.map((r) => r['id']), containsAll(['m1', 'm2', 'm175', 'm190']));
    expect(latest.rows.where((r) => r['id'] == 'm1').single['text'], 'old' * 1024);
    expect(cursor.contains('m179'), isFalse);
  });

  test('211 history indexes follow reaction edits, transfers and deletion', () async {
    final db = Db(MemoryRawStore(), Vault(Uint8List(32)));
    addTearDown(db.close);
    for (var i = 0; i < 110; i++) {
      await db.putMsg(row(i));
    }
    await db.putMsg({...row(112), 'reaction': 1, 're': {'mid': 'm1'}});
    final cursor = await db.history('c');
    addTearDown(cursor.close);
    Future<Set<String>> window([String? anchor]) async =>
        (await cursor.read(around: anchor)).rows.map((r) => r['id'] as String).toSet();
    expect(await window(), isNot(contains('m112')));
    expect(await window('m1'), contains('m112'));
    await db.putMsg({...row(112), 'reaction': 2, 're': {'mid': 'm108'}});
    expect(await window(), contains('m112'));
    expect(await window('m1'), isNot(contains('m112')));
    await db.putMsg({...row(1), 'xfDownloading': true});
    expect(await window(), contains('m1'));
    await db.putMsg(row(1));
    await db.delMsg('m112');
    expect(await window(), isNot(contains('m1')));
    expect(await window(), isNot(contains('m112')));
  });

  setUp(nodes.clear);
  for (final full in [false, true]) {
    test(
      'concurrent delete, insert and replacement win over a stale scan full=$full',
      () async {
        final raw = _Paused(), db = Db(raw, Vault(Uint8List(32)));
        addTearDown(db.close);
        await db.putMsg(row(1));
        await db.putMsg(row(2));
        final read = full
            ? db.msgs('c')
            : db.history('c').then((index) async {
                addTearDown(index.close);
                return (await index.read()).rows;
              });
        await raw.read.future;
        await Future.wait([
          db.delMsg('m1'),
          db.putMsg(row(3)),
          db.putMsg({...row(2), 'text': 'updated'}),
        ]);
        raw.resume.complete();
        final result = await read;
        expect(result.map((r) => r['text']), ['updated', 'message 3']);
      },
    );
  }
  test(
    'window navigation keeps replies, pins, active transfers and latest reactions',
    () async {
      final a = await user('Ana'), b = await user('Dan');
      await a.core.addContactFromLink(b.link);
      final owner = a.core.ensureChat(b.id, 'direct', 'Dan');
      owner['pinnedMessage'] = 'm2';
      final db = a.core.db;
      for (var i = 0; i < 420; i++) {
        await db.putMsg({
          ...row(i, chat: b.id),
          if (i == 414) 're': {'mid': 'm1', 'who': b.id},
        });
      }
      for (var i = 1; i <= 128; i++) {
        await db.putMsg({
          ...row(500 + i, chat: b.id),
          'reaction': i,
          're': {'mid': 'm415', 'who': b.id},
        });
      }
      final cursor = await db.history(b.id);
      final latest = (await a.core.showHistory(cursor, current: () => true))!;
      expect(latest.ids, hasLength(HistoryCursor.size));
      expect(latest.ids.last, 'm419');
      final cached = a.state.msgs(b.id)!;
      expect(
        cached.map((r) => r.id),
        containsAll(['m1', 'm2', 'm414', 'm415', 'm628']),
      );
      expect(cached.length, HistoryCursor.size + 3);
      expect(cached.where((r) => r['reaction'] != null), hasLength(1));
      expect(a.core.loaded, isNot(contains(b.id)));
      final older = (await a.core.showHistory(
        cursor,
        before: latest.ids.first,
        current: () => true,
      ))!;
      expect(older.later, true);
      expect(older.earlier, true);
      expect(older.ids.intersection(latest.ids).length, 12);
      final back = (await a.core.showHistory(
        cursor,
        after: older.ids.last,
        current: () => true,
      ))!;
      expect(back.ids, latest.ids);
      final first = (await a.core.showHistory(
        cursor,
        around: 'm1',
        current: () => true,
      ))!;
      expect(first.ids.first, 'm0');
      expect(first.earlier, false);
      final hits = await cursor.matches(
        (r) => r['text'] == 'message 306',
        40,
        current: () => true,
      );
      expect(hits.single['id'], 'm306');
      await db.delMsg('m306');
      expect(cursor.contains('m306'), false);
      expect(await a.core.showHistory(cursor, current: () => false), isNull);
      expect(a.state.msgs(b.id)!.first.id, 'm0');
      a.core.releaseHistory(cursor);
      expect(cursor.closed, true);
      expect(a.state.msgs(b.id), isEmpty);
      expect(await db.hasMsg('m1'), true);
      expect(await a.core.loadMessages(b.id), hasLength(547));
    },
  );
}
