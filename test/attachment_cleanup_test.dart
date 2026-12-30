import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:ripplo/crypto/database_vault.dart';
import 'package:ripplo/data/app_database.dart';

class _Store extends MemoryRawStore {
  int messageReads = 0;
  bool failRemoval = false;
  void Function()? afterMarker;

  @override
  Future<Uint8List?> get(String store, String key) {
    if (store == 'messages') messageReads++;
    return super.get(store, key);
  }

  @override
  Future<void> put(String store, String key, Uint8List value, {String? idx}) async {
    await super.put(store, key, value, idx: idx);
    if (store == 'messages' && key == 'm1') afterMarker?.call();
  }

  @override
  Future<void> del(String store, String key) {
    if (store == 'blobs' && failRemoval) throw StateError('storage unavailable');
    return super.del(store, key);
  }
}

LocalAttachment _file(int n) =>
    (peer: 'chat${n % 2}', id: 'm$n', blob: 'b$n', size: 3);

HistoryRow _row(int n) => {
  'id': _file(n).id, 'chatId': _file(n).peer, 'ts': n, 'from': 'me',
  'text': 'caption $n', 'status': 'delivered',
  'att': {'kind': 'file', 'name': 'doc$n', 'size': 3, 'attId': _file(n).blob},
};

void main() {
  late _Store raw;
  late Db db;
  final payload = Uint8List.fromList([1, 2, 3]);
  final removed = <LocalAttachment>[];
  final hidden = <String>{};
  bool open = true;
  bool available(LocalAttachment file) => !hidden.contains(file.id);
  Future<DuplicateReview?> review(List<int> ids) => db.reviewDuplicates([
    for (final n in ids) (copy: _file(n), keep: _file(0)),
  ], current: () => open, available: available);
  Future<void> confirm(DuplicateReview plan) => db.removeReviewedCopies(plan,
      current: () => open, available: available, removed: removed.add);

  setUp(() async {
    raw = _Store();
    db = Db(raw, Vault(List.filled(32, 7)));
    removed.clear();
    hidden.clear();
    open = true;
    for (var n = 0; n < 3; n++) {
      await db.putMsg(_row(n));
      await db.putBin('blobs', 'b$n', payload);
    }
  });
  tearDown(() => db.close());

  test('228 manual review counts actual payload once and preserves both messages', () async {
    final plan = (await review([0, 1, 1, 2]))!;
    expect(plan.bytes, 6);
    expect(plan.entries.map((p) => p.copy.id), ['m1', 'm2']);
    for (var i = 0; i < 3; i++) {
      expect(await db.getBin('blobs', 'b$i'), payload);
    }
    await confirm(plan);
    expect(removed, [_file(1), _file(2)]);
    expect(await db.getBin('blobs', 'b0'), payload);
    for (final n in [1, 2]) {
      expect(await db.has('blobs', 'b$n'), isFalse);
      final row = await db.get('messages', 'm$n') as HistoryRow;
      expect(row['text'], 'caption $n');
      expect(row['duplicateRemoved'], isTrue);
      expect(row['attachmentMissing'], isTrue);
    }
    await confirm(plan);
    expect(removed, hasLength(2));
    final summary = await db.fileSummary('chat0', current: () => true, hidden: (_) => false);
    expect(summary!.recent.single.id, 'm0');
  });

  test('228 hidden reference outside the catalog and nonidentical data are excluded', () async {
    await db.putMsg({..._row(1), 'chatId': 'private', 'id': 'hidden'});
    db.hideDeleting({'hidden'});
    await db.put('kv', 'fileRefs220/private', []);
    await db.putBin('blobs', 'b2', Uint8List.fromList([1, 2, 4]));
    expect((await review([1, 2]))!.bytes, 0);
    expect(await db.has('blobs', 'b1'), isTrue);
    expect(await db.has('blobs', 'b2'), isTrue);
  });

  test('228 pending, failed, transfer parts and external copies are never proposed', () async {
    for (final change in <HistoryRow>[
      {'status': 'failed'}, {'deliveryRoute': 'sms'}, {'deliveryRoute': 'xftp'},
      {'xfPart': {'index': 0}}, {'localFile': 'external'}, {'localKey': 'token'},
      {'undelivered': ['peer']}, {'unsent': true}, {'attachmentMissing': true},
    ]) {
      await db.putMsg({..._row(1), ...change});
      expect((await review([1]))!.entries, isEmpty, reason: change.keys.first);
    }
    await db.putMsg(_row(1));
    for (final (store, key) in [
      ('kv', 'outbox/m1'), ('transfers', 'send/m1'), ('transfers', 'xf219/m1'),
      ('chunks', 'b1/0'),
    ]) {
      await db.put(store, key, true);
      expect((await review([1]))!.entries, isEmpty, reason: key);
      expect(await db.has(store, key), isTrue);
      await db.del(store, key);
    }
  });

  test('228 privacy, queue and reference changes invalidate the review', () async {
    final plan = (await review([1]))!;
    hidden.add('m0');
    await confirm(plan);
    hidden.clear();
    open = false;
    await confirm(plan);
    open = true;
    await db.put('transfers', 'send/m1', true);
    await confirm(plan);
    await db.del('transfers', 'send/m1');
    final again = (await review([1]))!;
    await db.putMsg({..._row(1), 'chatId': 'private', 'id': 'hidden'});
    await confirm(again);
    expect(removed, isEmpty);
    expect(await db.getBin('blobs', 'b1'), payload);
  });

  test('228 changed or missing file cancels removal', () async {
    final plan = (await review([1]))!;
    await db.putBin('blobs', 'b1', Uint8List(3));
    await confirm(plan);
    expect(await db.getBin('blobs', 'b1'), Uint8List(3));
    await db.del('blobs', 'b0');
    expect((await review([2]))!.entries, isEmpty);
    expect(removed, isEmpty);
  });

  test('228 lock during marker write restores the message without deleting bytes', () async {
    final plan = (await review([1]))!;
    raw.afterMarker = () => open = false;
    await confirm(plan);
    expect(removed, isEmpty);
    expect(await db.get('messages', 'm1'), _row(1));
    expect(await db.getBin('blobs', 'b1'), payload);
  });

  test('228 failed blob deletion restores the original metadata', () async {
    final plan = (await review([1]))!;
    raw.failRemoval = true;
    await expectLater(confirm(plan), throwsStateError);
    expect(removed, isEmpty);
    expect(await db.get('messages', 'm1'), _row(1));
    expect(await db.getBin('blobs', 'b1'), payload);
  });

  test('228 indexed pages recheck the owner, visibility and only requested IDs', () async {
    for (var n = 3; n < 150; n++) {
      await db.putMsg(_row(n));
    }
    final order = AttachmentOrder(oldestFirst: true);
    for (final peer in ['chat0', 'chat1']) {
      await db.fileSummary(peer, order: order, current: () => true,
          hidden: (_) => false, limit: 0, oldestFirst: true);
    }
    expect(order.finish(150), isTrue);
    final second = order.page(96, 96);
    final merged = AttachmentWindow(96, oldestFirst: true);
    raw.messageReads = 0;
    for (final entry in second.entries) {
      await db.fileSummary(entry.key, pageIds: entry.value, current: () => true,
          hidden: (id) => id == 'm100', merged: merged, limit: 0, oldestFirst: true);
    }
    expect(raw.messageReads, 54);
    expect(merged.ordered.map((item) => item.id),
        [for (var i = 96; i < 150; i++) if (i != 100) 'm$i']);
    final wrong = await db.fileSummary('chat0', pageIds: ['m1'],
        current: () => true, hidden: (_) => false);
    expect(wrong!.matches, 0);
  });

  test('229 deep gallery keeps sorted segments after crossing the RAM limit', () {
    final order = AttachmentOrder(largestFirst: true);
    for (var n = 0; n < 5000; n++) {
      order.add((peer: 'p', id: 'm${n.toString().padLeft(5, '0')}', size: 3, ts: n,
          incoming: false, repeated: false, blob: null, transfer: 'done',
          kind: 'file', name: 'private'));
    }
    expect(order.finish(5000), isTrue);
    expect(order.page(2048, 96)['p']!.first, 'm02048');
    expect(order.page(4992, 96)['p']!.last, 'm04999');
    for (var n = 5000; n <= AttachmentOrder.capacity; n++) {
      order.add((peer: 'p', id: 'm$n', size: 3, ts: n, incoming: false,
          repeated: false, blob: null, transfer: 'done', kind: 'file', name: ''));
    }
    expect(order.finish(AttachmentOrder.capacity + 1), isTrue);
    expect(order.page(0, 96)['p']!.first, 'm00000');
    expect(order.covers(AttachmentOrder.segment), isFalse);
    expect(order.page(AttachmentOrder.segment - 96, 96)['p'], hasLength(96));
  });
}
