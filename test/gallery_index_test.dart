import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ripplo/crypto/database_vault.dart';
import 'package:ripplo/data/app_database.dart';
import 'package:ripplo/mesh/native_mesh_bridge.dart';

class _Store extends MemoryRawStore {
  int reads = 0, histories = 0, saved = 0;
  bool full = false;

  @override
  Future<Uint8List?> get(String store, String key) {
    if (store == 'messages') reads++;
    return super.get(store, key);
  }

  @override
  Future<List<(String, Uint8List)>> byIdx(String idx) {
    histories++;
    return super.byIdx(idx);
  }

  @override
  Future<void> put(String store, String key, Uint8List value, {String? idx}) {
    if (store == 'gallery231') {
      if (full) throw StateError('disk full');
      saved++;
    }
    return super.put(store, key, value, idx: idx);
  }
}

HistoryRow _doc(int n) => {
  'id': 'doc$n', 'chatId': 'group', 'ts': n, 'from': 'me', 'status': 'delivered',
  'text': 'secret message',
  'att': {'kind': 'file', 'name': 'folder/Proposal $n.pdf', 'size': 100 - n, 'attId': 'b$n'},
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late _Store raw;
  late Db db;
  final key = List.filled(32, 7);
  final hidden = <String>{};

  setUp(() {
    raw = _Store();
    hidden.clear();
    db = Db(raw, Vault(key));
  });
  tearDown(() => db.close());

  Future<FileSummary> scan({String? transfer, String query = '', bool largest = false}) async =>
      (await db.fileSummary('group', current: () => true, hidden: hidden.contains,
          limit: 3, largestFirst: largest, transfer: transfer, query: query))!;

  test('231 reopens encrypted blocks, rechecks visibility and only reloads one edited block', () async {
    for (var n = 0; n < 72; n++) {
      await db.putMsg(_doc(n));
    }
    final first = await scan();
    expect(first.count, 72);
    expect(first.recent.first.name, 'Proposal 71.pdf');
    expect(raw.saved, 3);
    for (final (token, bytes) in await raw.all('gallery231')) {
      expect(token, isNot(contains('group')));
      final plain = latin1.decode(bytes);
      expect(plain, isNot(contains('Proposal')));
      expect(plain, isNot(contains('secret message')));
    }
    await db.close();
    db = Db(raw, Vault(key));
    hidden.add('doc0');
    db.hideDeleting({'doc1'});
    final again = await scan(largest: true, query: 'pdf proposal');
    expect(again.count, 70);
    expect(again.recent.map((f) => f.id), ['doc2', 'doc3', 'doc4']);
    expect(raw.histories, 1);
    expect(raw.reads, 0);
    expect(raw.saved, 3);
    await db.putMsg({..._doc(25), 'status': 'failed'});
    final changed = await scan(transfer: 'failed');
    expect(changed.recent.single.id, 'doc25');
    expect(raw.reads, 24);
    expect(raw.saved, 4);
    await db.delMsg('doc25');
    expect((await scan()).count, 69);
    expect(raw.reads, 48);
    expect((await scan(transfer: 'failed')).matches, 0);
    expect(raw.reads, 48);
    expect(raw.histories, 1);
    await db.putMsg(_doc(72));
    expect((await scan()).recent.first.id, 'doc72');
    expect(raw.histories, 1);
  });

  test('231 an obsolete block cannot mask a changed message, owner or damaged ciphertext', () async {
    await db.putMsg(_doc(1));
    expect((await scan()).count, 1);
    final token = (await raw.keys('gallery231')).single;
    final initial = (await raw.get('gallery231', token))!;
    await raw.put('gallery231', token, Uint8List(20));
    expect((await scan()).count, 1);
    expect(raw.reads, 1);
    await db.putMsg({..._doc(1), 'unsent': true});
    await raw.put('gallery231', token, initial);
    expect((await scan()).count, 0);
    await db.putMsg({..._doc(1), 'chatId': 'private'});
    expect((await scan()).count, 0);
    await db.putMsg(_doc(1));
    expect((await scan()).count, 1);
    final damaged = (await raw.get('messages', 'doc1'))!;
    damaged[damaged.length ~/ 2] ^= 1;
    await raw.put('messages', 'doc1', damaged, idx: 'group');
    await expectLater(scan(), throwsA(anything));
  });

  test('231 missing filter consults live blobs and pending transfers on cache hits', () async {
    await db.putMsg({..._doc(0), 'attachmentMissing': true});
    await db.putMsg({..._doc(1), 'xfSaved': true, 'deliveryRoute': 'xftp'});
    expect((await scan(transfer: 'missing')).recent.single.id, 'doc0');
    final ordinary = db.galleryRevision(null);
    final missing = db.galleryRevision('missing');
    await db.putBin('blobs', 'b0', Uint8List(100));
    expect(db.galleryRevision(null), ordinary);
    expect(db.galleryRevision('missing'), greaterThan(missing));
    expect((await scan(transfer: 'missing')).count, 0);
    await db.del('blobs', 'b0');
    for (final (store, marker) in [
      ('transfers', 'send/doc0'), ('transfers', 'xf219/doc0'), ('kv', 'outbox/doc0'),
    ]) {
      await db.put(store, marker, true);
      expect((await scan(transfer: 'missing')).count, 0);
      await db.del(store, marker);
    }
    expect((await scan(transfer: 'missing')).count, 1);
    expect(raw.reads, 0);
  });

  test('231 cancellation never publishes partial references, cache failures are optional', () async {
    for (var n = 0; n < 74; n++) {
      await db.putMsg(_doc(n));
    }
    var visited = 0;
    expect(await db.fileSummary('group', current: () => visited < 7, hidden: hidden.contains,
        visit: (_) async { visited++; }), isNull);
    expect(await db.get('kv', 'fileRefs220/group'), isNull);
    raw.full = true;
    expect((await scan()).count, 74);
    await db.put('kv', 'fileRefs220/group', ['doc1', 'doc1']);
    raw.full = false;
    expect((await scan()).count, 74);
    expect(await db.get('kv', 'fileRefs220/group'), hasLength(74));
  });

  test('231 Android version probes reject partial and malformed replies', () async {
    const channel = MethodChannel('ripplo/gallery-test', JSONMethodCodec());
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    final bridge = MeshBridge(channel: channel);
    final valid = base64.encode(Uint8List(32));
    final responses = [
      [valid, ''], [valid], [valid, 'x'],
    ];
    messenger.setMockMethodCallHandler(channel, (call) async {
      expect(call.method, 'dbFileVersions');
      expect(call.arguments, {'peer': 'group', 'ids': ['a', 'b']});
      return {'versions': responses.removeAt(0)};
    });
    Future<List<String>> probe() => bridge.dbFileVersions('group', ['a', 'b']);
    expect(await probe(), [valid, '']);
    await expectLater(probe(), throwsFormatException);
    await expectLater(probe(), throwsFormatException);
  });
}
