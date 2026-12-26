import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:ripplo/core/messenger_core.dart';
import 'package:ripplo/data/app_database.dart';
import 'core_profile_test.dart' show nodes, PMesh, user, timing;

class _Disk extends MemoryRawStore {
  (String, String)? interrupt;
  @override
  Future<void> del(String store, String key) async {
    if (interrupt == (store, key)) throw StateError('interrupted cleanup');
    await super.del(store, key);
  }

  @override
  Future<void> put(
    String store,
    String key,
    Uint8List value, {
    String? idx,
  }) async {
    if (interrupt == (store, key)) {
      throw StateError('interrupted migration');
    }
    await super.put(store, key, value, idx: idx);
  }
}

void main() {
  setUp(nodes.clear);
  test(
    'restored identity stays offline until the local trial is accepted',
    () async {
      final raw = _Disk();
      final mesh = PMesh()..restoreHook = (_) async => {};
      final core = Core(mesh: mesh, raw: raw, timing: timing, notifier: (_) {});
      await core.init();
      await core.createProfile('Dan');
      final original = core.me.id;
      await core.restoreBackup('1' * 30);
      await core.close();
      mesh.tag = 'offline';
      addTearDown(core.close);
      late Future<void> Function() connect;
      await core.init(deferRestoredStart: (start) => connect = start);
      expect(core.me.id, original);
      expect(core.state.ready, isFalse);
      expect(mesh.tag, 'offline');
      await connect();
      expect(core.state.ready, isTrue);
      expect(mesh.tag, isNot('offline'));
    },
  );
  for (final scenario in [
    'restart',
    'restore',
    'same instance',
    'outbox',
    'tokens',
    'accept',
    'reads',
    'roster',
    'calls',
    'receipts',
    'pairing',
    'marker',
  ]) {
    test(
      'single-use invites, receipts and group state after $scenario',
      () async {
        final a = await user('Ana');
        addTearDown(a.core.close);
        final raw = _Disk();
        final mesh = PMesh()..restoreHook = (_) async => {};
        Core start() => Core(
          mesh: mesh,
          dbName: 'continuity',
          notifier: (_) {},
          timing: timing,
          raw: raw,
        );
        final before = start();
        await before.init();
        await before.createProfile('Dan');
        await before.addContactFromLink(a.link);
        final peer = before.contactOf(a.id)!;
        final direct = before.ensureChat(a.id, 'direct', peer.name);
        final group = before.ensureChat('team', 'group', 'Team', [a.id]);
        group['owner'] = before.me.id;
        group['handoff'] = {
          'phase': 'offer',
          'ticket': 'restored',
          'target': a.id,
          'base': 0,
        };
        group['pendingRoster'] = [a.id];
        group['rosterPacket'] = {'t': 'group', 'g': 'team'};
        direct['pendingReads'] = ['a' * 16];
        direct['unseenIds'] = ['b' * 16];
        direct.unread = 1;
        peer['acceptUntil'] = DateTime.now().millisecondsSinceEpoch + 600000;
        peer['replyInviteId'] = 'c' * 32;
        await before.persistChat(group);
        await before.persistChat(direct);
        await before.persistContact(peer);
        before.newInviteLink();
        await before.persistTokens();
        final pending = before.tokenPending.single;
        final restore = scenario != 'restart';
        // Android currently filters these at import. Simulate an older
        // source that leaves local transport records in the restored vault.
        final pairing = 'smpFallback/${before.me.id}';
        final receipt = 'smpReceipts/${before.me.id}/${a.id}/${'d' * 16}';
        final calls = 'rtcCalls/${before.me.id}/${a.id}';
        await before.db.put('kv', pairing, true);
        await before.db.put('kv', '$pairing/${a.id}', {'conn': 1});
        await before.db.put('kv', receipt, true);
        await before.db.put('kv', calls, {'v': 1, 'mode': 'direct'});
        final queued = 'e' * 16;
        if (restore) {
          await before.db.putMsg({
            'id': queued,
            'chatId': a.id,
            'from': 'me',
            'status': 'out_of_range',
            'text': 'queued',
            'smpAt': {a.id: DateTime.now().millisecondsSinceEpoch},
            'smpItems': {a.id: 0},
            'smpVia': {a.id: 42},
            'nostrGroupAt': {a.id: 1000},
            'nrFiles': {
              a.id: {'next': 4, 'due': 1000},
            },
            'ts': DateTime.now().millisecondsSinceEpoch,
            'undelivered': [a.id],
            'total': 1,
          });
          expect(await before.db.isQueued(queued), isTrue);
        }
        if (restore) await before.restoreBackup('1' * 30);
        await before.close();

        final fault = {
          'outbox': ('messages', queued),
          'tokens': ('kv', 'tokens'),
          'accept': ('contacts', a.id),
          'reads': ('chats', a.id),
          'roster': ('chats', 'team'),
          'calls': ('kv', calls),
          'receipts': ('kv', receipt),
          'pairing': ('kv', pairing),
          'marker': ('kv', 'needsSessionReset'),
        }[scenario];
        if (fault != null) {
          raw.interrupt = fault;
          final failed = start();
          try {
            await expectLater(failed.init(), throwsStateError);
            expect(await failed.db.get('kv', 'needsSessionReset'), isNotNull);
          } finally {
            raw.interrupt = null;
            await failed.close();
          }
        }
        late String replacement;
        for (var i = 0; i < 2; i++) {
          final after = scenario == 'same instance' && i == 0
              ? before
              : start();
          try {
            await after.init();
            final team = after.chatOf('team')!;
            final chat = after.chatOf(a.id)!;
            expect(await after.db.get('kv', 'needsSessionReset'), isNull);
            expect(team.members, contains(a.id));
            expect(chat.unread, 1);
            expect(chat['unseenIds'], ['b' * 16]);
            if (restore) {
              final row = await after.db.get('messages', queued) as Map;
              expect(row['text'], 'queued');
              expect(row['manualRetryOnly'], isTrue);
              expect(row['smpItems'], isNull);
              expect(row['smpVia'], isNull);
              expect(row['smpAt'], isNull);
              expect(row['nostrGroupAt'], isNull);
              expect(row['nrFiles'], isNull);
              expect(await after.db.isQueued(queued), isFalse);
              expect(after.tokenPending, isNot(contains(pending)));
              await after.redeem(a.id, pending);
              expect(after.tokenUsed, isNot(contains(pending)));
              if (i == 0) {
                after.newInviteLink();
                await after.persistTokens();
                replacement = after.tokenPending.single;
              } else {
                expect(after.tokenPending.single, replacement);
                await after.redeem(a.id, replacement);
                expect(after.tokenUsed[replacement], a.id);
                expect(after.tokenPending, isEmpty);
              }
              expect(after.contactOf(a.id)!['acceptUntil'], isNull);
              expect(after.contactOf(a.id)!['replyInviteId'], isNull);
              expect(chat['pendingReads'], isNull);
              expect(team['pendingRoster'], isNull);
              expect(team.recoveringAuthority, isTrue);
              expect(team.handoff, isNull);
              expect(team.canPost(after.me.id), isFalse);
              expect(team['rosterPacket'], isNull);
              expect(await after.db.get('kv', pairing), isNull);
              expect(await after.db.keysByPrefix('kv', pairing), isEmpty);
              expect(await after.db.get('kv', receipt), isNull);
              expect(await after.db.get('kv', calls), {'v': 1, 'mode': 'off'});
            } else {
              expect(after.tokenPending, contains(pending));
              expect(await after.db.get('kv', pairing), true);
              expect(await after.db.get('kv', receipt), true);
              expect(await after.db.get('kv', calls), {
                'v': 1,
                'mode': 'direct',
              });
              expect(team['pendingRoster'], [a.id]);
              expect(chat['pendingReads'], ['a' * 16]);
            }
          } finally {
            await after.close();
          }
        }
      },
    );
  }
}
