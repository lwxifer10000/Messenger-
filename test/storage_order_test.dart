import 'dart:async';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:ripplo/crypto/database_vault.dart';
import 'package:ripplo/data/app_database.dart';

class DelayedStore extends MemoryRawStore {
  final started = Completer<void>();
  final resume = Completer<void>();
  bool closed = false;

  @override
  Future<void> put(
    String store,
    String key,
    Uint8List value, {
    String? idx,
  }) async {
    if (!started.isCompleted) {
      started.complete();
      await resume.future;
    }
    await super.put(store, key, value, idx: idx);
  }

  @override
  Future<void> close() async => closed = true;
}

void main() {
  late DelayedStore raw;
  late Db db;
  setUp(() {
    raw = DelayedStore();
    db = Db(raw, Vault(List.filled(32, 7)));
  });

  test('late save cannot resurrect a deleted contact', () async {
    final write = db.put('contacts', 'a', {'name': 'Alice'});
    await raw.started.future;
    final delete = db.del('contacts', 'a');
    await Future<void>.delayed(Duration.zero);
    raw.resume.complete();
    await Future.wait([write, delete]);
    expect(await db.get('contacts', 'a'), isNull);
  });
  test('older chat snapshot cannot undo a new preference', () async {
    final write = db.put('chats', 'a', {'alerts': 'all'});
    await raw.started.future;
    final update = db.put('chats', 'a', {'alerts': 'off'});
    await db.put('chats', 'b', 1).timeout(const Duration(seconds: 1));
    raw.resume.complete();
    await Future.wait([write, update]);
    expect(await db.get('chats', 'a'), {'alerts': 'off'});
  });
  test('close waits for outstanding settings writes', () async {
    final write = db.put('kv', 'settings', true);
    await raw.started.future;
    final closing = db.close();
    await Future<void>.delayed(Duration.zero);
    final premature = raw.closed;
    raw.resume.complete();
    await Future.wait([write, closing]);
    expect(premature, isFalse);
    expect(raw.closed, isTrue);
  });
  test('failed file snapshot does not poison subsequent saves', () async {
    final dir = await Directory.systemTemp.createTemp('snapshots');
    addTearDown(() => dir.delete(recursive: true));
    final file = File('${dir.path}/data');
    final store = await FileRawStore.open(file);
    final blocker = await Directory('${file.path}.tmp').create();
    await expectLater(
      store.put('kv', 'a', Uint8List(1)),
      throwsA(isA<FileSystemException>()),
    );
    await blocker.delete();
    await store.put('kv', 'a', Uint8List.fromList([7]));
    expect(await (await FileRawStore.open(file)).get('kv', 'a'), [7]);
  });
  test('seeded mixed writes preserve last mutation per key', () async {
    final random = Random(66102);
    final raw = MemoryRawStore();
    final source = Db(raw, Vault(List.filled(32, 8)));
    final expected = <String, int>{};
    final pending = <Future<void>>[];
    for (var i = 0; i < 2000; i++) {
      final id = 'c${random.nextInt(64)}';
      if (random.nextInt(4) == 0) {
        expected.remove(id);
        pending.add(source.del('contacts', id));
      } else {
        expected[id] = i;
        pending.add(source.put('contacts', id, i));
      }
    }
    await Future.wait(pending);
    final result = await source.all('contacts');
    expect({for (final row in result) row.$1: row.$2}, expected);
    await source.close();
  });
}
