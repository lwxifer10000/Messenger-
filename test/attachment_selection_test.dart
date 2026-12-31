import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:ripplo/crypto/database_vault.dart';
import 'package:ripplo/data/app_database.dart';
import 'package:ripplo/util/byte_encoding.dart' show utf8, b64;

class _SelectionStore extends MemoryRawStore {
  int writes = 0;
  Future<void> Function()? nextSnapshot;

  @override
  Future<void> changed() async {
    writes++;
    final hook = nextSnapshot;
    nextSnapshot = null;
    if (hook != null) await hook();
  }
}

void main() {
  const files = <LocalAttachment>[
    (id: 'p.msg', peer: 'p', blob: 'first', size: 3),
    (id: 'q.msg', peer: 'q', blob: 'second', size: 3),
  ];
  final vault = Vault(List.filled(32, 3));
  final payload = Uint8List.fromList([7, 8, 9]);
  late Db db;
  late _SelectionStore raw;
  late Map<String, String> encrypted;
  late int inspections;
  late bool active;
  bool current() => active;
  HistoryRow message(LocalAttachment file) => {
    'id': file.id, 'chatId': file.peer, 'ts': 41, 'from': file.peer, 'status': 'received',
    'text': 'Original caption', 'att': {'kind': 'file', 'attId': file.blob, 'size': 3},
    'attachmentMissing': true, 'duplicateRemoved': true,
  };
  Future<HistoryRow> inspect(HistoryRow request) async {
    inspections++;
    final matches = request['files'] as List<HistoryRow>;
    expect(matches.map((m) => m['id']), files.map((f) => f.id));
    expect(matches.any((m) => m.containsKey('text') || m.containsKey('name')), isFalse);
    return {'verified': true, 'sealedBlobs': encrypted};
  }

  Future<List<AttachmentRecovery>> review() async {
    final plans = await db.reviewSelection(files, current: current, inspect: inspect);
    addTearDown(() {
      for (final plan in plans) {
        plan.discard();
      }
    });
    return plans;
  }

  setUp(() async {
    raw = _SelectionStore();
    db = Db(raw, vault);
    active = true;
    inspections = 0;
    encrypted = {};
    for (final file in files) {
      await db.putMsg(message(file));
      encrypted[file.id] = b64(await vault.seal(payload, utf8('blobs/${file.blob}')));
    }
  });
  tearDown(() => db.close());

  test('231 one verification, read-only review and one snapshot for the full selection', () async {
    final before = raw.writes, revision = db.catalogRevision;
    final plans = await review();
    expect(inspections, 1);
    expect(plans.map((p) => p.file), files);
    expect(raw.writes, before);
    expect(await db.restoreSelection(plans, current: current), isTrue);
    expect(raw.writes, before + 1);
    expect(db.catalogRevision, revision + 1);
    for (final plan in plans) {
      plan.discard();
      expect(await db.getBin('blobs', plan.file.blob), payload);
      expect(await db.get('messages', plan.file.id),
          message(plan.file)..remove('attachmentMissing')..remove('duplicateRemoved'));
    }
    expect(await db.restoreSelection(plans, current: current), isFalse);
  });

  test('231 a partial archive only offers its exact matches', () async {
    encrypted.remove(files.last.id);
    final plans = await review();
    expect(plans.single.file, files.first);
    expect(await db.restoreSelection(plans, current: current), isTrue);
    expect(await db.getBin('blobs', files.first.blob), payload);
    expect(await db.getBin('blobs', files.last.blob), isNull);
    expect(await db.get('messages', files.last.id), message(files.last));
  });

  test('231 cancellation, lock, duplicate plans and switching accounts block the whole batch', () async {
    final plans = await review();
    final other = Db(raw, vault);
    expect(await other.restoreSelection(plans, current: current), isFalse);
    expect(await db.restoreSelection([plans.first, plans.first], current: current), isFalse);
    active = false;
    expect(await db.restoreSelection(plans, current: current), isFalse);
    active = true;
    plans.last.discard();
    expect(await db.restoreSelection(plans, current: current), isFalse);
    final pending = db.reviewSelection(files, current: current, inspect: (match) async {
      active = false;
      return inspect(match);
    });
    expect(await pending, isEmpty);
    for (final file in files) {
      expect(await db.has('blobs', file.blob), isFalse);
    }
  });

  test('231 wrong vault, injected payload or invalid size cannot yield a partial review', () async {
    final other = Vault(List.filled(32, 9));
    encrypted[files.last.id] = b64(await other.seal(payload, utf8('blobs/second')));
    await expectLater(review(), throwsA(anything));
    encrypted[files.last.id] = b64(Uint8List(50));
    expect(await review(), isEmpty);
    encrypted['unknown'] = encrypted.remove(files.last.id)!;
    expect(await review(), isEmpty);
    expect(await db.has('blobs', files.first.blob), isFalse);
  });

  test('231 a concurrent edit or download on the last row cannot restore the first row', () async {
    final plans = await review();
    final other = Db(raw, vault);
    final edited = {...message(files.last), 'text': 'New caption'};
    await other.putMsg(edited);
    expect(await db.restoreSelection(plans, current: current), isFalse);
    expect(await db.get('messages', files.last.id), edited);
    final refreshed = await review();
    await other.putBin('blobs', files.last.blob, Uint8List(3));
    expect(await db.restoreSelection(refreshed, current: current), isFalse);
    expect(await db.getBin('blobs', files.last.blob), Uint8List(3));
    expect(await db.has('blobs', files.first.blob), isFalse);
    expect(await db.get('messages', files.first.id), message(files.first));
  });

  test('231 interrupted restore rolls back the full selection and permits a retry', () async {
    final plans = await review();
    raw.nextSnapshot = () async => throw StateError('disk full');
    await expectLater(db.restoreSelection(plans, current: current), throwsStateError);
    for (final file in files) {
      expect(await db.get('messages', file.id), message(file));
      expect(await db.has('blobs', file.blob), isFalse);
    }
    expect(await db.restoreSelection(plans, current: current), isTrue);
  });

  test('231 rollback preserves subsequent writes and leaves every queue usable', () async {
    final plans = await review();
    final entered = Completer<void>(), release = Completer<void>();
    raw.nextSnapshot = () async {
      entered.complete();
      await release.future;
      throw StateError('interrupted');
    };
    final pending = expectLater(db.restoreSelection(plans, current: current), throwsStateError);
    await entered.future;
    final changed = {...message(files.first), 'text': 'Queued edit'};
    final edit = db.putMsg(changed);
    await Db(raw, vault).putBin('blobs', files.last.blob, Uint8List(3));
    release.complete();
    await pending;
    await edit;
    expect(await db.get('messages', files.first.id), changed);
    expect(await db.getBin('blobs', files.last.blob), Uint8List(3));
    expect(await db.has('blobs', files.first.blob), isFalse);
  });

  test('232 out-of-chat traffic during review and confirmation leaves the selection valid', () async {
    HistoryRow text(String id) => {
      'id': id, 'chatId': 'other', 'from': 'other', 'status': 'received',
      'ts': 52, 'text': 'Unrelated message',
    };
    final plans = await db.reviewSelection(files, current: current, inspect: (match) async {
      await db.putMsg(text('other.one'));
      return inspect(match);
    });
    expect(plans, hasLength(2));
    await db.putMsg(text('other.two'));
    expect(plans.every((p) => p.current), isTrue);
    final entered = Completer<void>(), release = Completer<void>();
    raw.nextSnapshot = () async {
      entered.complete();
      await release.future;
    };
    final incoming = db.putMsg(text('other.pending'));
    await entered.future;
    try {
      expect(await db.restoreSelection(plans, current: current), isTrue);
    } finally {
      release.complete();
      await incoming;
    }
    expect(inspections, 1);
    expect(await db.get('messages', 'other.pending'), text('other.pending'));
    for (final plan in plans) {
      expect(await db.getBin('blobs', plan.file.blob), payload);
      expect(plan.current, isFalse);
      plan.discard();
    }
  });

  test('232 adding a hidden alias or editing the target cannot bypass the review', () async {
    final other = Db(raw, vault);
    final shared = {
      ...message(files.last), 'id': 'hidden.message', 'chatId': 'private',
    };
    final changed = await db.reviewSelection(files, current: current, inspect: (match) async {
      await other.putMsg({...message(files.last), 'text': 'another caption'});
      return inspect(match);
    });
    expect(changed, isEmpty);
    final plans = await review();
    final pending = other.putMsg(shared);
    expect(plans.last.current, isFalse);
    expect(await db.restoreSelection(plans, current: current), isFalse);
    await pending;
    db.hideDeleting({'hidden.message'});
    final refreshed = await review();
    expect(refreshed, hasLength(2));
    expect(await db.restoreSelection(refreshed, current: current), isFalse);
    for (final f in files) {
      expect(await db.has('blobs', f.blob), isFalse);
    }
  });

  test('232 queues, partial downloads and unclassified writes still invalidate a plan', () async {
    for (final (store, key) in [
      ('transfers', 'send/p.msg'), ('transfers', 'xf219/p.msg'),
      ('kv', 'outbox/p.msg'), ('chunks', 'first/0'), ('blobs', 'first'),
    ]) {
      final plans = await review();
      await db.put(store, key, true);
      await db.del(store, key);
      expect(plans.first.current, isFalse, reason: key);
      expect(plans.last.current, isTrue, reason: key);
      expect(await db.restoreSelection(plans, current: current), isFalse);
    }
    final plans = await review();
    await db.put('messages', 'raw', {'id': 'raw', 'chatId': 'hidden'});
    expect(plans.every((p) => !p.current), isTrue);
  });

  test('232 review labels come only from the locally authenticated row', () async {
    final row = message(files.first);
    (row['att'] as Map)['name'] = 'private/secret\\doc\u202eument\n.pdf';
    await db.putMsg(row);
    final plans = await review();
    expect(plans.first.name, 'document.pdf');
    expect(plans.last.name, 'attachment.bin');
    plans.first.discard();
    expect(plans.first.name, isEmpty);
  });

  test('231 invalid, duplicate or unbounded selections never launch the picker', () async {
    for (final group in <List<LocalAttachment>>[
      [], [files.first, files.first],
      [files.first, (id: 'other', peer: 'p', blob: 'first', size: 3)],
      [files.first, (id: 'other', peer: 'p', blob: 'big', size: AttachmentRecovery.maxBytes)],
      [for (var i = 0; i <= AttachmentRecovery.maxFiles; i++)
        (id: 'm$i', peer: 'p', blob: 'b$i', size: 1)],
    ]) {
      expect(await db.reviewSelection(group, current: current, inspect: inspect), isEmpty);
    }
    expect(inspections, 0);
  });
}
