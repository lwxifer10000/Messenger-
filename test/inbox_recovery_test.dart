import 'dart:convert';
import 'package:ripplo/mesh/mesh_packet.dart';
import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:ripplo/core/messenger_core.dart';
import 'package:ripplo/data/app_database.dart';
import 'package:ripplo/mesh/native_mesh_bridge.dart';

import 'core_contacts_test.dart' as fixture;

class _Mesh extends fixture.FakeMesh implements InboxReceipts {
  final confirmed = <String>[];
  final key = Uint8List.fromList(List.generate(32, (i) => i));
  @override
  Future<({Uint8List key, bool insecure})> getDbKey() async =>
      (key: key, insecure: false);
  bool fail = false;
  int opens = 0;
  late Map<String, Object?> rec;
  @override
  Future<({String tag, Uint8List ik, Uint8List plaintext})> signalOpen(
    Uint8List payload,
  ) async {
    opens++;
    return (
      tag: rec['tag'] as String,
      ik: base64Decode(rec['ik'] as String),
      plaintext: base64Decode(rec['plaintext'] as String),
    );
  }

  @override
  Future<void> confirmInbox(String receipt) async {
    if (fail) throw StateError('channel disconnected');
    confirmed.add(receipt);
  }
}

class _Store extends MemoryRawStore {
  final writing = Completer<void>();
  Completer<void>? release;
  bool full = false;
  bool rejectChat = false;
  int rejected = 0;
  int writes = 0;

  @override
  Future<void> put(
    String store,
    String key,
    Uint8List value, {
    String? idx,
  }) async {
    if (rejectChat && store == 'chats') {
      rejected++;
      throw StateError('disk');
    }
    if (store == 'messages') {
      writes++;
      if (!writing.isCompleted) writing.complete();
      await release?.future;
      if (full) throw StateError('disk full');
    }
    await super.put(store, key, value, idx: idx);
  }
}

void main() {
  late _Mesh mesh;
  late _Store store;
  late Core core;
  late fixture.U sender;
  late Map<String, Object?> envelope;
  final alerts = <Notice>[];

  setUp(() async {
    fixture.nodes.clear();
    alerts.clear();
    sender = await fixture.user('Ana');
    mesh = _Mesh();
    store = _Store();
    core = Core(mesh: mesh, raw: store, notifier: alerts.add);
    await core.init();
    await core.createProfile('Bob');
    envelope = {
      ...fixture.record(sender, {
        't': 'msg',
        'id': 'm1',
        'text': 'Salut',
        'inboxReceipt': 'remote-token',
      }, false),
      'inboxReceipt': 'local-token',
    };
    addTearDown(core.close);
    addTearDown(sender.core.close);
  });

  for (final old in [true, false]) {
    for (final (reverse, read) in [
      (true, false),
      (false, false),
      (false, true),
    ]) {
      test(
        'two arrivals with chat write failure old=$old reverse=$reverse read=$read',
        () async {
          await core.addContactFromLink(sender.link);
          final chat = core.chatOf(sender.id)!;
          await core.persistChat(chat);
          await Future<void>.delayed(const Duration(milliseconds: 35));
          final t = DateTime.now().millisecondsSinceEpoch - (old ? 1500 : 0);
          store.rejectChat = true;
          await core.handleOpened({
            ...fixture.record(sender, {
              't': 'msg',
              'id': 'm2',
              'text': 'Nou',
            }, false),
            'inboxReceipt': 't2',
            'localArrivalMs': t,
          });
          await Future<void>.delayed(const Duration(milliseconds: 100));
          if (read) {
            core.markRead(sender.id);
            await Future<void>.delayed(const Duration(milliseconds: 50));
          }
          envelope['localArrivalMs'] = t + (reverse ? -10 : 10);
          await core.handleOpened(envelope);
          await Future<void>.delayed(const Duration(milliseconds: 100));
          final preview = chat.lastText;
          expect(preview, reverse ? 'Nou' : 'Salut');
          expect(mesh.confirmed.length, 2);
          expect(store.rejected, greaterThan(0));
          await core.close();
          store.rejectChat = false;
          await core.init();
          final after = core.chatOf(sender.id)!;
          expect(after.unread, read ? 1 : 2);
          expect(after.lastText, preview);
        },
      );
    }
  }
  for (final offset in [-5000, 0, 10]) {
    test('audit138 unread after metadata fault offset=$offset', () async {
      await core.addContactFromLink(sender.link);
      final chat = core.chatOf(sender.id)!;
      await core.handleOpened({
        ...fixture.record(sender, {
          't': 'msg',
          'id': 'm2',
          'text': 'Nou',
        }, false),
        'inboxReceipt': 't2',
      });
      await core.persistChat(chat);
      final t = chat.lastTs;
      if (offset > 0) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
      envelope['localArrivalMs'] = t + offset;
      store.rejectChat = true;
      await core.handleOpened(envelope);
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(mesh.confirmed, contains('local-token'));
      expect(chat.unread, 2);
      expect(store.rejected, greaterThan(0));
      await core.close();
      store.rejectChat = false;
      await core.init();
      final after = core.chatOf(sender.id)!;
      expect(await core.db.hasMsg('${sender.id}.m1'), true);
      expect(after.unread, 2);
      expect(after.lastText, offset < 0 ? 'Nou' : 'Salut');
    });
  }
  test('restart before native replay', () async {
    await core.addContactFromLink(sender.link);
    await core.persistChat(core.chatOf(sender.id)!);
    envelope['localArrivalMs'] = DateTime.now().millisecondsSinceEpoch;
    store.full = true;
    await expectLater(core.handleOpened(envelope), throwsStateError);
    store.full = false;
    await Future<void>.delayed(const Duration(milliseconds: 15));
    await core.handleOpened({
      ...fixture.record(sender, {'t': 'msg', 'id': 'm2', 'text': 'Nou'}, false),
      'inboxReceipt': 't2',
    });
    await core.persistChat(core.chatOf(sender.id)!);
    await core.close();
    await core.init();
    await core.handleOpened(envelope);
    await core.queue;

    expect(core.chatOf(sender.id)?.lastText, 'Nou');
    expect((await core.loadMessages(sender.id)).map((row) => row.text), [
      'Salut',
      'Nou',
    ]);
    for (final id in ['m1', 'm2']) {
      expect(await core.db.hasMsg('${sender.id}.$id'), true);
    }
  });
  test('regression 137 retry order', () async {
    await core.addContactFromLink(sender.link);
    store.full = true;
    await expectLater(core.handleOpened(envelope), throwsStateError);
    store.full = false;
    await core.handleOpened({
      ...fixture.record(sender, {'t': 'msg', 'id': 'm2', 'text': 'Nou'}, false),
      'inboxReceipt': 't2',
    });
    await Future<void>.delayed(const Duration(milliseconds: 1550));
    await core.queue;
    final chat = core.chatOf(sender.id)!;

    expect(chat.lastText, 'Nou');
    expect(core.state.msgs(sender.id)!.map((m) => m.text), ['Salut', 'Nou']);
    expect(chat.unread, 2);
    await core.close();
    await core.init();
    expect(core.chatOf(sender.id)!.lastText, 'Nou');
  });
  test('regression 137 replay x100', () async {
    await core.addContactFromLink(sender.link);
    for (int i = 0; i < 100; i++) {
      await core.handleOpened({...envelope, 'inboxReceipt': 't$i'});
    }

    expect(core.state.msgs(sender.id)!.length, 1);
    expect(mesh.confirmed.length, 100);
    expect(alerts.length, 1);
  });
  test('regression 137 mentions', () async {
    await core.addContactFromLink(sender.link);
    final g = await core.createGroup('Team', [sender.id]);
    g['alerts'] = 'mentions';
    alerts.clear();
    for (final txt in [
      '@Bob',
      '@Bobby',
      'contact@alliance.ro',
      '@all',
      'test',
    ]) {
      await core.receive({
        'id': '${sender.id}.$txt',
        'from': sender.id,
        'chatId': g.id,
        'text': txt,
      }, txt);
    }

    expect(alerts.map((e) => e.body), ['@Bob', '@all']);
  });

  test('audit125 active send waits for durable receipt', () async {
    await core.addContactFromLink(sender.link);
    core.contactOf(sender.id)!['savedV1'] = true;
    final sent = Completer<void>();
    mesh.sendHook = (pkt, send) async {
      final p = decodePacket(pkt);
      if (p.type != PacketType.data) return send(pkt);
      mesh.emit('packet', {
        'packet': encodePacket(type: PacketType.ack, dest: p.id, hops: 1),
        'from': 'self',
      });
      if (!sent.isCompleted) sent.complete();
      return 1;
    };
    final m = await core.sendText(sender.id, 'active');
    await sent.future.timeout(const Duration(seconds: 3));
    await Future<void>.delayed(const Duration(milliseconds: 100));
    expect(m.status, 'sending');
    store.full = true;
    final rec = fixture.record(sender, {
      't': 'savedV1',
      'key': 'm/${m.id}',
    }, false);
    await expectLater(core.handleOpened(rec), throwsStateError);
    await Future<void>.delayed(const Duration(milliseconds: 100));
    store.full = false;
    expect(m.status, isNot('delivered'));
    expect(core.state.outbox.containsKey(m.id), true);
    await Future<void>.delayed(const Duration(milliseconds: 1650));
    await core.queue;
    expect(m.status, 'delivered');
    expect((await core.db.get('messages', m.id) as Map)['status'], 'delivered');
    expect(core.state.outbox.containsKey(m.id), false);
  });

  for (final read in [false, true]) {
    for (final leased in [false, true]) {
      test('audit125 receipt read=$read leased=$leased', () async {
        await core.addContactFromLink(sender.link);
        await core.saveSettings({'readReceipts': true});
        mesh.offline = true;
        final m = await core.sendText(sender.id, 'synthetic');
        await Future<void>.delayed(const Duration(milliseconds: 500));
        await core.queue;
        final row = await core.db.get('messages', m.id) as Map;
        expect(row['status'], 'out_of_range');
        expect(core.state.outbox.containsKey(m.id), true);
        final rec = {
          ...fixture.record(
            sender,
            read
                ? {
                    't': 'readV1',
                    'ids': [m.id],
                  }
                : {'t': 'savedV1', 'key': 'm/${m.id}'},
            false,
          ),
          if (leased) 'inboxReceipt': 'test125',
        };
        store.full = true;
        final count = store.writes;
        await expectLater(core.handleOpened(rec), throwsStateError);
        store.full = false;
        await Future<void>.delayed(const Duration(milliseconds: 1650));
        await core.queue;
        final after = await core.db.get('messages', m.id) as Map;
        expect(m.status, 'delivered');
        expect(after['status'], 'delivered');
        expect(after['readByPeer'] == true, read);
        expect(store.writes - count, 2);
        expect(mesh.confirmed.length, leased ? 1 : 0);
        expect(
          (await core.db.pendingMessages()).any((row) => row['id'] == m.id),
          false,
        );
        await core.close();
        await core.init();
        expect(core.state.outbox.containsKey(m.id), false);
      });
    }
  }

  test('audit126 preview restart', () async {
    await core.addContactFromLink(sender.link);
    final chat = core.chatOf(sender.id)!;
    await core.persistChat(chat);
    store.rejectChat = true;
    await core.handleOpened(envelope);
    await Future<void>.delayed(const Duration(milliseconds: 100));
    expect(mesh.confirmed, ['local-token']);
    expect(chat.unread, 1);
    await core.close();
    store.rejectChat = false;
    await core.init();
    await Future<void>.delayed(const Duration(milliseconds: 1500));
    expect(await core.db.hasMsg('${sender.id}.m1'), isTrue);
    expect(core.chatOf(sender.id)?.unread, 1);
  });
  for (final failFirst in [true, false]) {
    test(
      'read survives failed chat metadata on restart initialFailure=$failFirst',
      () async {
        await core.addContactFromLink(sender.link);
        final chat = core.chatOf(sender.id)!;
        await core.persistChat(chat);
        store.rejectChat = failFirst;
        await core.handleOpened(envelope);
        await Future<void>.delayed(const Duration(milliseconds: 150));
        expect(chat.unread, 1);
        store.rejectChat = true;
        core.markRead(sender.id);
        await Future<void>.delayed(const Duration(milliseconds: 120));
        await core.close();
        store.rejectChat = false;
        await core.init();
        expect(core.chatOf(sender.id)?.unread, 0);
        expect(await core.db.hasMsg('${sender.id}.m1'), true);
      },
    );
  }
  test('audit126 newer read survives a stale preview marker', () async {
    await core.addContactFromLink(sender.link);
    final chat = core.chatOf(sender.id)!;
    await core.persistChat(chat);
    store.rejectChat = true;
    await core.handleOpened(envelope);
    await Future<void>.delayed(const Duration(milliseconds: 100));
    store.rejectChat = false;
    core.markRead(sender.id);
    await core.persistChat(chat);
    await core.close();
    await core.init();
    expect(core.chatOf(sender.id)?.unread, 0);
  });
  test('audit125 chat metadata', () async {
    await core.addContactFromLink(sender.link);
    final chat = core.chatOf(sender.id)!;
    await core.persistChat(chat);
    store.rejectChat = true;
    await core.handleOpened(envelope);
    await Future<void>.delayed(const Duration(milliseconds: 300));
    store.rejectChat = false;
    await Future<void>.delayed(const Duration(milliseconds: 1200));
    final disk = await core.db.get('chats', sender.id) as Map;
    expect(store.rejected, 1);
    expect(mesh.confirmed, ['local-token']);
    expect(chat.unread, 1);
    expect(disk['unread'], 1);
  });
  test('live packet retry after disk returns', () async {
    store.full = true;
    mesh.rec = envelope;
    await core.start();
    final bytes = encodePacket(type: PacketType.data, payload: [1, 2, 3]);
    core.onPacket(bytes, 'lan');
    await core.queue;
    expect(store.writes, 1);
    store.full = false;
    core.onPacket(bytes, 'lan');
    await core.queue;
    await Future<void>.delayed(const Duration(milliseconds: 3300));
    await core.queue;
    expect(mesh.opens, 1);
    expect(await core.db.hasMsg('${sender.id}.m1'), true);
  });
  test('long failure on leased record, accelerated retry timers', () async {
    await core.start();
    store.full = true;
    final delays = <int>[];
    await runZoned(
      () async {
        await expectLater(core.handleOpened(envelope), throwsStateError);
      },
      zoneSpecification: ZoneSpecification(
        createTimer: (self, parent, zone, duration, callback) {
          final s = duration.inSeconds;
          if (s > 0 &&
              s <= 128 &&
              s & (s - 1) == 0 &&
              duration.inMilliseconds == s * 1000) {
            delays.add(s);
            return parent.createTimer(
              zone,
              const Duration(milliseconds: 10),
              callback,
            );
          }
          return parent.createTimer(zone, duration, callback);
        },
      ),
    );
    await Future<void>.delayed(const Duration(milliseconds: 900));
    await core.queue;
    expect(delays, containsAllInOrder([1, 2, 4, 8, 16, 32, 64, 128]));
    expect(store.writes, 9);
    store.full = false;
    mesh.emit('relayVisibility', {'background': true});
    mesh.emit('relayVisibility', {'background': false, 'awayMs': 20000});
    await Future<void>.delayed(const Duration(seconds: 2));
    await core.queue;
    expect(await core.db.hasMsg('${sender.id}.m1'), true);
    expect(mesh.confirmed, ['local-token']);
  });
  test('pending native after full disk', () async {
    store.full = true;
    mesh.inbox = [InboxOpened(envelope)];
    await core.start();
    await store.writing.future;
    await core.queue;
    store.full = false;
    mesh.emit('relayVisibility', {'background': true});
    mesh.emit('relayVisibility', {'background': false, 'awayMs': 20000});
    await Future<void>.delayed(const Duration(milliseconds: 3200));
    await core.queue;
    expect(await core.db.hasMsg('${sender.id}.m1'), true);
    expect(mesh.confirmed, ['local-token']);
  });
  test('initial drain waits for encrypted history before confirming', () async {
    store.release = Completer<void>();
    mesh.inbox = [InboxOpened(envelope)];
    await core.start();
    await store.writing.future;
    expect(mesh.confirmed, isEmpty);
    expect(alerts, isEmpty);
    store.release!.complete();
    await core.queue;
    expect(await core.db.hasMsg('${sender.id}.m1'), isTrue);
    expect(mesh.confirmed, ['local-token']);
    expect(alerts.single.body, 'Salut');
  });

  test('failed history write leaves the record available for replay', () async {
    store.full = true;
    await expectLater(core.handleOpened(envelope), throwsStateError);
    expect(mesh.confirmed, isEmpty);
    expect(core.state.msgs(sender.id), isEmpty);
    expect(alerts, isEmpty);
    store.full = false;
    await core.handleOpened(envelope);
    expect(core.state.msgs(sender.id)!.single.text, 'Salut');
    expect(core.chatOf(sender.id)!.unread, 1);
    expect(mesh.confirmed, ['local-token']);
  });

  test(
    'crash after commit does not duplicate text, unread count or notice',
    () async {
      mesh.fail = true;
      await expectLater(core.handleOpened(envelope), throwsStateError);
      mesh.fail = false;
      await core.handleOpened(envelope);
      expect(core.state.msgs(sender.id), hasLength(1));
      expect(core.chatOf(sender.id)!.unread, 1);
      expect(alerts, hasLength(1));
      expect(mesh.confirmed, ['local-token']);
    },
  );

  test(
    'legacy record cannot confirm a token embedded in the message',
    () async {
      envelope.remove('inboxReceipt');
      await core.handleOpened(envelope);
      expect(mesh.confirmed, isEmpty);
      expect(core.state.msgs(sender.id)!.single.text, 'Salut');
    },
  );
}
