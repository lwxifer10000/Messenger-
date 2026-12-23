import 'support/retired/legacy_vault.dart' as legacy;
import 'dart:typed_data';
import 'dart:async';
import 'package:flutter_test/flutter_test.dart';
import 'package:ripplo/core/private_vault.dart';
import 'package:ripplo/data/app_database.dart';
import 'package:ripplo/crypto/database_vault.dart';

class _Full extends MemoryRawStore {
  bool fail = true;
  @override
  Future<void> put(
    String store,
    String key,
    Uint8List value, {
    String? idx,
  }) async {
    if (fail) throw StateError('disk full');
    return super.put(store, key, value, idx: idx);
  }
}

class _Interrupted extends MemoryRawStore {
  String? failOn;
  @override
  Future<void> del(String store, String key) async {
    if (key == failOn) throw StateError('interrupted');
    await super.del(store, key);
  }
}

void main() {
  PrivateVault create(RawStore raw) =>
      PrivateVault(Db(raw, Vault(List.filled(32, 7))));
  for (final prefix in ['content', 'file']) {
    test(
      'vault finishes only an authenticated deletion interrupted at $prefix',
      () async {
        final raw = _Interrupted();
        final v = create(raw);
        final user = (await v.open(() async => true))!;
        final bytes = Uint8List.fromList([7, 9, 3]);
        await v.importFile(user, 'keep.txt', bytes);
        await v.importFile(user, 'remove.txt', bytes);
        final files = await v.files(user);
        final remove = files.singleWhere((f) => f.name == 'remove.txt');
        raw.failOn = 'ultraVault/$prefix/${remove.id}';
        await expectLater(v.deleteFile(user, remove), throwsStateError);
        await expectLater(v.readFile(user, remove), throwsFormatException);
        v.close();
        raw.failOn = null;
        final restored = create(raw);
        final session = (await restored.open(() async => true))!;
        final kept = (await restored.files(session)).single;
        expect(kept.name, 'keep.txt');
        expect(await restored.readFile(session, kept), bytes);
        expect(await raw.has('kv', 'ultraVault/content/${remove.id}'), false);
        expect(await raw.has('kv', 'ultraVault/file/${remove.id}'), false);
      },
    );
  }
  test(
    'private files round-trip, isolate names, require authentication and delete',
    () async {
      final raw = MemoryRawStore(), v = create(raw);
      final owner = (await v.open(() async => true))!;
      final bytes = Uint8List.fromList(List.generate(8192, (i) => i % 256));
      for (final n in ['photo.jpg', 'clip.mp4', 'report.pdf']) {
        await v.importFile(owner, '../$n', bytes);
      }
      final files = await v.files(owner);
      expect(
        files.map((f) => f.name),
        unorderedEquals(['photo.jpg', 'clip.mp4', 'report.pdf']),
      );
      for (final f in files) {
        expect(await v.readFile(owner, f), bytes);
        expect(await raw.get('kv', 'ultraVault/content/${f.id}'), isNot(bytes));
      }
      await v.deleteFile(owner, files.first);
      expect(await v.files(owner), hasLength(2));
      await expectLater(v.readFile(owner, files.first), throwsFormatException);
      owner.lock();
      await expectLater(v.readFile(owner, files.last), throwsStateError);
    },
  );
  test(
    'burner group verifies membership, sender, revision and individual receipts',
    () async {
      final a = create(MemoryRawStore()), b = create(MemoryRawStore());
      final session = (await a.open(() async => true))!;
      final sent = <String, Map>{};
      late Map receipt;
      var revision = 3;
      final left = PrivateRooms(a, (p, m, _) async {
        sent[p] = m;
      }, roster: (g, r, author, ack) => r == revision ? {'b', 'c'} : null);
      final right = PrivateRooms(
        b,
        (p, m, _) async {
          receipt = m;
        },
        roster: (g, r, author, ack) =>
            g == 'g' && author == 'a' && r == 3 ? {'a', 'c'} : null,
      );
      addTearDown(left.close);
      addTearDown(right.close);
      final id = await left.create(session, 'g', duration: 900000, revision: 3);
      await left.send(session, id, 'private group');
      expect(sent.keys, unorderedEquals(['b', 'c']));
      final packet = sent['b']!;
      expect(await right.accept('c', packet, () => true), false);
      expect(await right.accept('a', {...packet, 'rev': 2}, () => true), false);
      expect(await right.accept('a', packet, () => true), true);
      expect(await left.accept('x', receipt, () => true), false);
      expect(await left.accept('b', receipt, () => true), true);
      expect(
        (await left.list(session)).single['messages'].single['saved'],
        false,
      );
      sent.clear();
      await left.retry(session, id, packet['mid']);
      expect(sent.keys, ['c']);
      expect(await left.accept('c', receipt, () => true), true);
      expect(
        (await left.list(session)).single['messages'].single['saved'],
        true,
      );
      revision++;
      await expectLater(left.send(session, id, 'later'), throwsStateError);
    },
  );
  test(
    'vault denies cancellation, stale authentication and revoked sessions',
    () async {
      final v = create(MemoryRawStore());
      expect(await v.open(() async => false), isNull);
      final auth = Completer<bool>();
      final open = v.open(() => auth.future);
      v.lock();
      auth.complete(true);
      expect(await open, isNull);
      final session = (await v.open(() async => true))!;
      session.lock();
      await expectLater(session.add('private'), throwsStateError);
    },
  );
  test(
    'private notes serialize writes and reopen from encrypted device storage',
    () async {
      final raw = MemoryRawStore();
      final v = create(raw);
      final session = (await v.open(() async => true))!;
      await Future.wait([session.add('one'), session.add('two')]);
      await expectLater(session.remove(0, 'wrong'), throwsStateError);
      await session.remove(0, 'one');
      expect(await session.notes(), ['two']);
      v.close();
      expect(await (await create(raw).open(() async => true))!.notes(), [
        'two',
      ]);
      expect(await raw.all('messages'), isEmpty);
      expect(await raw.all('chats'), isEmpty);
    },
  );

  test(
    'private text authenticates the peer, deduplicates and requires saved receipt',
    () async {
      final raw = MemoryRawStore();
      final a = create(raw), b = create(MemoryRawStore());
      final first = (await a.open(() async => true))!,
          second = (await b.open(() async => true))!;
      late Map packet, receipt;
      final left = PrivateRooms(a, (peer, body, current) async {
        packet = body;
      });
      final right = PrivateRooms(b, (peer, body, current) async {
        receipt = body;
      });
      final id = await left.create(first, 'B');
      await left.send(first, id, 'private content');
      expect(await right.accept('A', packet, () => true), true);
      expect(await right.accept('A', packet, () => true), true);
      expect(
        await right.accept('A', {...packet, 'text': 'different'}, () => true),
        false,
      );
      expect(await right.accept('C', packet, () => true), false);
      expect((await right.list(second)).single['messages'], hasLength(1));
      expect(await left.accept('C', receipt, () => true), false);
      expect((await left.list(first)).single['messages'][0]['saved'], false);
      expect(await left.accept('B', receipt, () => true), true);
      expect((await left.list(first)).single['messages'][0]['saved'], true);
      expect(await raw.all('chats'), isEmpty);
      expect(await raw.all('messages'), isEmpty);
      first.lock();
      await expectLater(left.list(first), throwsStateError);
    },
  );

  test(
    'alternate PIN keeps a separate encrypted notebook without access to rooms',
    () async {
      final raw = MemoryRawStore(),
          v = legacy.PrivateVault(Db(raw, Vault(List.filled(32, 7))));
      final main = (await v.open(() async => true))!;
      await main.add('main');
      await v.configure(main, '40518236');
      await expectLater(v.configure(main, '75826103'), throwsStateError);
      main.lock();
      final guest = (await v.enter('40518236'))!;
      expect(await guest.notes(), isEmpty);
      await guest.add('second');
      expect(await guest.notes(), ['second']);
      final upgraded = create(raw);
      expect(await upgraded.open(() async => false), isNull);
      final session = (await upgraded.open(() async => true))!;
      expect(await session.notes(), ['main']);
      expect(await upgraded.files(session), isEmpty);
      expect(
        await PrivateRooms(upgraded, (_, _, _) async {}).list(session),
        isEmpty,
      );
      final other = (await create(raw).open(() async => true))!;
      await expectLater(
        PrivateRooms(upgraded, (_, _, _) async {}).list(other),
        throwsStateError,
      );
      await session.add('after upgrade');
      expect(await guest.notes(), ['second']);
      guest.lock();
      expect(await v.enter('52618403'), isNull);
      expect(await (await v.open(() async => true))!.notes(), [
        'main',
        'after upgrade',
      ]);
      expect(
        (await v.db.get('kv', 'ultraVault/alternate')).toString(),
        isNot(contains('second')),
      );
    },
    timeout: const Timeout(Duration(seconds: 90)),
  );

  test(
    'burner expiry survives restart, rejects replay and deletes only expired rows',
    () async {
      int now = 500;
      final raw = MemoryRawStore();
      final v = create(raw);
      final main = (await v.open(() async => true))!;
      late Map packet;
      final rooms = PrivateRooms(v, (_, msg, _) async {
        packet = msg;
      }, clock: () => now);
      final keep = await rooms.create(main, 'B');
      final burn = await rooms.create(main, 'B', duration: 900000);
      await rooms.send(main, burn, 'temporary');
      final row = await v.db.get('kv', 'ultraVault/room/$burn') as Map;
      expect(row.containsKey('messages'), false);
      expect(row['sealed'], isNotEmpty);
      expect(
        (await rooms.list(main)).every((e) => !e.containsKey('key')),
        true,
      );
      rooms.close();
      v.close();
      now += 900000;
      final next = create(raw);
      final restored = PrivateRooms(next, (_, _, _) async {}, clock: () => now);
      await restored.sweep();
      expect(await restored.accept('B', packet, () => true), false);
      expect(await next.db.has('kv', 'ultraVault/room/$burn'), false);
      expect(await next.db.has('kv', 'ultraVault/room/$keep'), true);
      restored.close();
    },
  );

  test(
    'storage failure cannot acknowledge, retry stores once, previews omit content',
    () async {
      final raw = _Full();
      final v = create(raw);
      final owner = (await v.open(() async => true))!;
      var sent = 0;
      final rooms = PrivateRooms(v, (_, _, _) async {
        sent++;
      });
      final msg = {
        't': 'vaultText1',
        'room': 'a' * 32,
        'mid': 'b' * 32,
        'text': 'secret',
        'end': 0,
      };
      await expectLater(
        rooms.accept('peer', msg, () => true),
        throwsStateError,
      );
      expect(sent, 0);
      raw.fail = false;
      expect(await rooms.accept('peer', msg, () => false), false);
      expect(sent, 0);
      expect(await rooms.accept('peer', msg, () => true), true);
      expect(sent, 1);
      expect(
        (await rooms.list(owner, selected: '')).single.containsKey('messages'),
        false,
      );
      expect(
        (await rooms.list(owner, selected: 'a' * 32)).single['messages'],
        hasLength(1),
      );
    },
  );
  test('expired burner cannot send or retry', () async {
    var now = 1000;
    final v = create(MemoryRawStore());
    final owner = (await v.open(() async => true))!;
    var attempts = 0;
    final rooms = PrivateRooms(v, (_, _, _) async {
      attempts++;
    }, clock: () => now);
    addTearDown(rooms.close);
    final id = await rooms.create(owner, 'peer', duration: 900000);
    await rooms.send(owner, id, 'once');
    final mid = (await rooms.list(owner)).single['messages'][0]['id'] as String;
    now += 900000;
    await rooms.retry(owner, id, mid);
    await expectLater(rooms.send(owner, id, 'late'), throwsFormatException);
    expect(attempts, 1);
    expect(await rooms.list(owner), isEmpty);
  });

  test(
    'relay loss after saving preserves a single retryable message',
    () async {
      final v = create(MemoryRawStore());
      final owner = (await v.open(() async => true))!;
      final ids = <String>[];
      final rooms = PrivateRooms(v, (_, msg, _) async {
        ids.add(msg['mid'] as String);
        if (ids.length == 1) throw StateError('offline');
      });
      final id = await rooms.create(owner, 'peer');
      await rooms.send(owner, id, 'once');
      final row = (await rooms.list(owner)).single;
      expect(row['messages'].single['saved'], false);
      await rooms.retry(owner, id, ids.first);
      expect(ids, [ids.first, ids.first]);
      expect((await rooms.list(owner)).single['messages'], hasLength(1));
    },
  );
}
