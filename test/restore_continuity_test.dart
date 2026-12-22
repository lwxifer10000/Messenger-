import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:ripplo/core/messenger_core.dart';
import 'package:ripplo/data/app_database.dart';
import 'core_profile_test.dart' show nodes, PMesh, user, timing;

class _Disk extends MemoryRawStore {
  bool interrupt = false;
  @override
  Future<void> put(
    String store,
    String key,
    Uint8List value, {
    String? idx,
  }) async {
    if (interrupt && store == 'chats' && key == 'team') {
      throw StateError('interrupted group migration');
    }
    await super.put(store, key, value, idx: idx);
  }
}

void main() {
  setUp(nodes.clear);
  for (final scenario in ['restart', 'restore', 'interrupted']) {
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
        if (restore) await before.restoreBackup('1' * 30);
        await before.close();

        if (scenario == 'interrupted') {
          raw.interrupt = true;
          final failed = start();
          try {
            await expectLater(failed.init(), throwsStateError);
            expect(await failed.db.get('kv', 'needsSessionReset'), isNotNull);
          } finally {
            raw.interrupt = false;
            await failed.close();
          }
        }
        for (var i = 0; i < 2; i++) {
          final after = start();
          try {
            await after.init();
            final team = after.chatOf('team')!;
            final chat = after.chatOf(a.id)!;
            expect(await after.db.get('kv', 'needsSessionReset'), isNull);
            expect(team.members, contains(a.id));
            expect(chat.unread, 1);
            expect(chat['unseenIds'], ['b' * 16]);
            if (restore) {
              expect(after.tokenPending, isNot(contains(pending)));
              expect(after.contactOf(a.id)!['acceptUntil'], isNull);
              expect(after.contactOf(a.id)!['replyInviteId'], isNull);
              expect(chat['pendingReads'], isNull);
              expect(team['pendingRoster'], isNull);
              expect(team['rosterPacket'], isNull);
            } else {
              expect(after.tokenPending, contains(pending));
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
