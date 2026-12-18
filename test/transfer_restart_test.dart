import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:ripplo/core/app_state.dart';
import 'package:ripplo/core/messenger_core.dart';
import 'package:ripplo/crypto/attachment_encryption.dart';
import 'package:ripplo/data/app_database.dart';
import 'package:ripplo/mesh/mesh_packet.dart';
import 'package:ripplo/util/byte_encoding.dart';

import 'core_msgs_test.dart' hide main;

class _Phone extends FakeMesh {
  final key = random(32);
  final store = _Store();
  final alerts = <Notice>[];

  @override
  Future<({Uint8List key, bool insecure})> getDbKey() async =>
      (key: key, insecure: false);

  Future<User> boot(String name) async {
    final core = Core(
      mesh: this,
      raw: store,
      timing: {...timing, 'tries': 1, 'fileCheck': 900, 'chunkAck': 900},
      notifier: alerts.add,
    );
    await core.init();
    if (core.state.needsOnboarding) await core.createProfile(name);
    await core.queue;
    return User(this, core, core.state.profile!.ripploId, core.myInviteLink());
  }
}

class _Store extends MemoryRawStore {
  String? fail;

  @override
  Future<void> put(
    String store,
    String key,
    Uint8List value, {
    String? idx,
  }) async {
    if (store == fail) throw StateError('storage unavailable');
    await super.put(store, key, value, idx: idx);
  }
}

void main() {
  late _Phone source, target;
  late User a, b;
  final data = Uint8List.fromList(
    List.generate(4 * chunkSize + 120, (i) => i % 251),
  );

  setUp(() async {
    nodes.clear();
    source = _Phone();
    target = _Phone();
    a = await source.boot('Ana');
    b = await target.boot('Bob');
    await a.core.addContactFromLink(b.link);
    await unlock(a, b);
    await a.core.queue;
    await b.core.queue;
    target.alerts.clear();
  });

  tearDown(() async {
    await a.core.close();
    await b.core.close();
  });

  Future<void> restart() async {
    await a.core.close();
    await b.core.close();
    a = await source.boot('Ana');
    b = await target.boot('Bob');
  }

  Future<Msg> send(String kind) => a.core.sendAttachment(
    b.id,
    file(data, switch (kind) {
      'image' => 'image/jpeg',
      'voice' => 'audio/webm',
      'video' => 'video/mp4',
      _ => 'application/octet-stream',
    }),
    kind,
    name: 'test.bin',
    caption: 'Traseu',
  );

  for (final kind in ['text', 'image']) {
    test(
      'a rejected first $kind write rolls back preview, queue and data',
      () async {
        await waitFor(() => a.state.outbox.isEmpty);
        final previous = a.core.chatOf(b.id)!.lastText;
        final rows = a.state.msgs(b.id)!.length;
        final blobs = await source.store.keys('blobs');
        source.store.fail = 'messages';
        await expectLater(
          kind == 'text' ? a.core.sendText(b.id, 'Traseu') : send(kind),
          throwsStateError,
        );
        source.store.fail = null;
        expect(a.state.msgs(b.id), hasLength(rows));
        expect(a.core.chatOf(b.id)!.lastText, previous);
        expect(a.state.outbox, isEmpty);
        expect(await source.store.keys('kv', prefix: 'outbox'), isEmpty);
        expect(await source.store.keys('blobs'), blobs);
        await restart();
        expect(a.core.chatOf(b.id)!.lastText, previous);
        expect(a.state.outbox, isEmpty);
        final retry = await a.core.sendText(b.id, 'Traseu');
        await waitFor(() => retry.status == 'delivered');
        await waitFor(() => b.state.msgs(a.id)?.any((m) => m.text == 'Traseu'));
        expect(
          b.state.msgs(a.id)!.where((m) => m.text == 'Traseu'),
          hasLength(1),
        );
      },
    );
  }

  test(
    'silent and mentions-only chats do not alert for uncaptioned transfers',
    () async {
      final chat = b.core.chatOf(a.id)!;
      for (final mode in ['off', 'mentions', 'all']) {
        chat['alerts'] = mode;
        target.alerts.clear();
        b.core.documents.alert(a.id);
        b.core.documents.alertPhoto!(a.id);
        expect(target.alerts, hasLength(mode == 'all' ? 2 : 0));
      }
    },
  );

  List<int> recordChunks() {
    final parts = <int>[];
    source.sendHook = (raw) async {
      final packet = decodePacket(raw);
      if (packet.payload.first == 2) {
        parts.add(parseChunk(packet.payload).index);
      }
      return null;
    };
    return parts;
  }

  for (final kind in ['file', 'video', 'image', 'voice']) {
    test(
      '$kind resumes only missing chunks after both cores restart',
      () async {
        source.sendHook = (raw) async {
          final packet = decodePacket(raw);
          if (packet.payload.first == 2 &&
              parseChunk(packet.payload).index == 2) {
            target.offline = true;
          }
          return source.rawSend(raw);
        };
        final m = await send(kind);
        await waitFor(() => m.waiting, 5000);
        await waitFor(() => b.core.pending.values.singleOrNull?['count'] == 2);
        final aid = b.core.pending.keys.single;
        await b.core.queue;
        await restart();
        final restored = a.state.outbox[m.id]!;
        expect(b.core.pending[aid]!['count'], 2);
        final parts = recordChunks();
        target.offline = false;
        connect(source, target);
        await waitFor(() => restored.status == 'delivered', 5000);
        expect(restored['reusedChunks'], 2);
        expect(parts, unorderedEquals([2, 3, 4]));
        final got = withAtt(b, a.id)!;
        expect(got.att!.attId, aid);
        expect(await b.core.readMedia(got.att!), data);
        expect(got.text, 'Traseu');
        expect(b.core.pending, isEmpty);
      },
    );
  }

  for (final store in ['messages', 'blobs']) {
    test('local recovery after $store write failure without a sender', () async {
      target.store.fail = store;
      final m = await send('video');
      await waitFor(() => m.waiting, 5000);
      await b.core.queue;
      expect(withAtt(b, a.id), isNull);
      expect(target.alerts, isEmpty);
      expect(await a.core.db.isQueued(m.id), isTrue);
      final aid = b.core.pending.keys.single;
      expect(await b.core.db.keysByPrefix('chunks', aid), hasLength(5));
      // Simulate process death after the last fragment, before its index update.
      b.core.pending[aid]!['count'] = 4;
      await b.core.db.put('kv', 'pending', b.core.pending);
      target.store.fail = null;
      source.offline = true;
      await restart();
      final got = withAtt(b, a.id)!;
      expect(await b.core.readMedia(got.att!), data);
      expect(target.alerts, hasLength(1));
      expect(await b.core.db.get('kv', 'ptr/$aid'), isNull);
      expect(await b.core.db.keysByPrefix('chunks', aid), isEmpty);
      final parts = recordChunks();
      source.offline = false;
      final restored = a.state.outbox[m.id]!;
      await a.core.retry(m.id);
      expect(restored.status, 'delivered');
      expect(parts, isEmpty);
      expect(target.alerts, hasLength(1));
      expect(b.state.msgs(a.id)!.where((x) => x.att != null), hasLength(1));
    });
  }

  test('a corrupt local fragment is requested again on retry', () async {
    target.store.fail = 'blobs';
    final m = await send('image');
    await waitFor(() => m.waiting, 5000);
    final aid = b.core.pending.keys.single;
    await target.store.put('chunks', '$aid/2', Uint8List(48));
    target.store.fail = null;
    await restart();
    expect(withAtt(b, a.id), isNull);
    expect(b.core.pending[aid]!['count'], 4);
    final parts = recordChunks();
    await a.core.retry(m.id);
    expect(parts, [2]);
    expect(await b.core.readMedia(withAtt(b, a.id)!.att!), data);
  });

  test('a removed chat is not restored by incomplete media', () async {
    target.store.fail = 'blobs';
    final m = await send('video');
    await waitFor(() => m.waiting, 5000);
    target.store.fail = null;
    await b.core.deleteChat(a.id);
    await restart();
    expect(b.core.chatOf(a.id), isNull);
    expect(b.core.pending, isEmpty);
    expect(target.alerts, isEmpty);
  });

  test('lost photo receipt is recovered without a second copy', () async {
    target.sendHook = (raw) async =>
        decodePacket(raw).payload.first == 3 ? 1 : null;
    final m = await send('image');
    await waitFor(() => m.waiting, 5000);
    expect(withAtt(b, a.id), isNotNull);
    expect(await a.core.db.isQueued(m.id), isTrue);
    final parts = recordChunks();
    target.sendHook = null;
    await a.core.retry(m.id);
    expect(parts, isEmpty);
    expect(m.status, 'delivered');
    expect(target.alerts, hasLength(1));
  });
}
