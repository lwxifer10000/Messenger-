import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:ripplo/crypto/database_vault.dart';
import 'package:ripplo/data/app_database.dart';
import 'package:ripplo/util/byte_encoding.dart' show utf8;

void main() {
  const file = (id: 'p.msg', peer: 'p', blob: 'file', size: 3);
  final payload = Uint8List.fromList([7, 8, 9]);
  final vault = Vault(List.filled(32, 3));
  final row = <String, Object?>{
    'id': file.id, 'chatId': file.peer, 'ts': 41, 'from': file.peer, 'status': 'received',
    'text': 'Original caption', 'att': {'kind': 'file', 'attId': file.blob, 'size': 3},
  };
  late Db db;
  late Uint8List sealed;
  bool active = true;
  bool current() => active;
  Future<AttachmentRecovery?> inspect() async {
    final request = await db.recoveryRequest(file, current: current);
    if (request == null) return null;
    return db.reviewRecovery(file, request, sealed, current: current);
  }

  setUp(() async {
    db = Db(MemoryRawStore(), vault);
    active = true;
    sealed = await vault.seal(payload, utf8('blobs/file'));
    await db.putMsg(row);
  });
  tearDown(() => db.close());

  test('229 review is read-only and confirmation recovers a single inline file', () async {
    await db.putMsg({...row, 'attachmentMissing': true, 'duplicateRemoved': true});
    await db.put('kv', 'profile', {'name': 'Alice'});
    final plan = (await inspect())!;
    expect(await db.has('blobs', file.blob), isFalse);
    expect(await db.restoreMissing(plan, current: current), isTrue);
    expect(await db.getBin('blobs', file.blob), payload);
    expect(await db.get('messages', file.id), row);
    expect(await db.get('kv', 'profile'), {'name': 'Alice'});
    expect(await db.restoreMissing(plan, current: current), isFalse);
    plan.discard();
    expect(await db.getBin('blobs', file.blob), payload);
    expect(await inspect(), isNull);
  });

  test('229 cancel, a lock or a competing download never overwrites data', () async {
    final cancelled = (await inspect())!..discard();
    expect(await db.restoreMissing(cancelled, current: current), isFalse);
    final locked = (await inspect())!;
    active = false;
    expect(await db.restoreMissing(locked, current: current), isFalse);
    active = true;
    final competing = (await inspect())!;
    await db.putBin('blobs', file.blob, Uint8List(3));
    expect(await db.restoreMissing(competing, current: current), isFalse);
    expect(await db.getBin('blobs', file.blob), Uint8List(3));
  });

  test('229 recovery rejects mismatched identity material, AAD, revision or message', () async {
    final match = (await db.recoveryRequest(file, current: current))!;
    expect(match.containsKey('text'), isFalse);
    expect(await db.reviewRecovery(file, {...match, 'ts': 42}, sealed, current: current), isNull);
    expect(await db.reviewRecovery(file, match, Uint8List(8), current: current), isNull);
    for (final invalid in [
      await vault.seal(payload, utf8('blobs/other')),
      await Vault(List.filled(32, 5)).seal(payload, utf8('blobs/file')),
    ]) {
      await expectLater(db.reviewRecovery(file, match, invalid, current: current), throwsA(anything));
    }
    final plan = (await inspect())!;
    await db.putMsg({...row, 'text': 'updated'});
    expect(await db.restoreMissing(plan, current: current), isFalse);
    expect(await db.has('blobs', file.blob), isFalse);
  });

  test('229 no recovery of transfers, external files or a privately shared blob', () async {
    for (final change in <HistoryRow>[
      {'deliveryRoute': 'xftp'}, {'localFile': 'external'}, {'status': 'sending'},
      {'xfPart': {'index': 0}}, {'unsent': true},
    ]) {
      await db.putMsg({...row, ...change});
      expect(await inspect(), isNull);
    }
    await db.putMsg(row);
    await db.put('transfers', 'send/${file.id}', true);
    expect(await inspect(), isNull);
    await db.del('transfers', 'send/${file.id}');
    await db.putMsg({...row, 'chatId': 'private', 'id': 'private.id'});
    db.hideDeleting({'private.id'});
    final plan = (await inspect())!;
    expect(await db.restoreMissing(plan, current: current), isFalse);
    expect(await db.has('blobs', file.blob), isFalse);
  });

  test('229 explicit missing filter excludes available, hidden, withdrawn and external rows', () async {
    await db.putMsg({...row, 'id': 'local', 'att': {'attId': 'b', 'size': 3}});
    await db.putBin('blobs', 'b', payload);
    await db.putMsg({...row, 'id': 'hidden'});
    await db.putMsg({...row, 'id': 'external', 'deliveryRoute': 'xftp'});
    await db.putMsg({...row, 'id': 'revoked', 'unsent': true});
    await db.putMsg({...row, 'id': 'removed', 'duplicateRemoved': true, 'attachmentMissing': true});
    final summary = await db.fileSummary('p', current: current,
        transfer: 'missing', hidden: (id) => id == 'hidden');
    expect(summary!.recent.map((item) => item.id), ['p.msg', 'removed']);
  });

  test('229 bounded index keeps late top entries and resumes across 32k for every sort', () {
    const total = 35033;
    final docs = <AttachmentInfo>[
      for (var n = 0; n < total; n++)
        (id: 'm$n', peer: 'p', size: n % 103, ts: n % 31, kind: 'file',
            name: 'file', incoming: false, repeated: false, blob: null, transfer: 'done'),
    ];
    for (final mode in ['oldest', 'largest', 'newest']) {
      final largest = mode == 'largest', oldest = mode == 'oldest';
      final sorted = docs.toList()..sort((a, b) => compareFilePosition(
          largest ? a.size : a.ts, a.id, largest ? b.size : b.ts, b.id, oldestFirst: oldest));
      final result = <String>[];
      for (final base in [0, AttachmentOrder.segment]) {
        final index = AttachmentOrder(oldestFirst: oldest, largestFirst: largest, base: base);
        final remaining = sorted.skip(base).map((item) => item.id).toSet();
        for (final item in docs) {
          if (remaining.contains(item.id)) index.add(item);
        }
        expect(index.finish(total - base), isTrue);
        for (var start = base; index.covers(start); start += 96) {
          result.addAll(index.page(start, 96)['p']!);
        }
      }
      expect(result, sorted.map((item) => item.id));
    }
  });
}
