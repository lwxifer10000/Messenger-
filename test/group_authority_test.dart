import 'dart:typed_data';
import 'package:ripplo/core/messenger_core.dart';
import 'package:ripplo/data/app_database.dart';
import 'package:flutter_test/flutter_test.dart';
import 'core_msgs_test.dart' hide main;

class _RestartMesh extends FakeMesh {
  late final key = super.getDbKey();
  @override
  Future<({Uint8List key, bool insecure})> getDbKey() => key;
}

Future<User> teamOf(User a, User b, FakeMesh mesh, Core original) async {
  await original.init();
  await original.createProfile('Cal');
  final c = User(mesh, original, original.me.id, original.myInviteLink());
  final users = [a, b, c];
  for (int i = 0; i < users.length; i++) {
    for (final v in users.skip(i + 1)) {
      final u = users[i];
      connect(u.mesh, v.mesh);
      await u.core.addContactFromLink(v.link);
      await unlock(u, v);
    }
  }
  return c;
}

void main() {
  setUp(nodes.clear);
  test(
    'restored database drops stale staff rights and reloads a live mute after restart',
    () async {
      final a = await user('Ada'), b = await user('Bob');
      addTearDown(a.core.close);
      addTearDown(b.core.close);
      final mesh = _RestartMesh(), raw = MemoryRawStore();
      Core start() => Core(
        mesh: mesh,
        raw: raw,
        dbName: 'restoreRoles',
        timing: timing,
        notifier: (_) {},
      );
      final original = start();
      final c = await teamOf(a, b, mesh, original);
      final g = await a.core.createGroup('Team', [b.id, c.id]), id = g.id;
      await waitFor(
        () => original.chatOf(id) != null && g['pendingRoster'] == null,
      );
      await a.core.moderate(id, 'role', c.id, value: 'moderator');
      await waitFor(() => (g['pendingMod'] as List).isEmpty);
      await original.db.put('kv', 'needsSessionReset', true);
      mesh.offline = true;
      await original.close();
      await a.core.moderate(id, 'role', c.id, value: 'member');
      await a.core.moderate(id, 'mute', c.id, value: 30);
      final after = start();
      await after.init();
      final group = after.chatOf(id)!;
      expect(group.recoveringAuthority, isTrue);
      expect(group.canPost(c.id), isFalse);
      expect(group.canInvite(c.id), isFalse);
      mesh.offline = false;
      connect(mesh, a.mesh);
      connect(mesh, b.mesh);
      await waitFor(() => !group.frozen);
      expect(group.revision, g.revision);
      expect(group.baseRole(c.id), 'member');
      expect(group.mutedUntil(c.id), g.mutedUntil(c.id));
      expect(group.canPost(c.id), isFalse);
      await waitFor(() => (g['pendingMod'] as List).isEmpty);
      await after.close();
      final again = start();
      addTearDown(again.close);
      await again.init();
      expect(again.chatOf(id)!.recoveringAuthority, isFalse);
      expect(again.chatOf(id)!.mutedUntil(c.id), g.mutedUntil(c.id));
    },
  );
  test(
    'ordinary restart during commit never revives the outgoing administrator',
    () async {
      final a = await user('Ada'), b = await user('Bob');
      addTearDown(a.core.close);
      addTearDown(b.core.close);
      final mesh = _RestartMesh(), raw = MemoryRawStore();
      Core start() => Core(
        mesh: mesh,
        raw: raw,
        dbName: 'resumeCommit',
        timing: timing,
        notifier: (_) {},
      );
      final original = start();
      final c = await teamOf(a, b, mesh, original);

      final g = await original.createGroup('Resume', [a.id, b.id]), id = g.id;
      await waitFor(
        () =>
            a.core.chatOf(id) != null &&
            b.core.chatOf(id) != null &&
            g['pendingRoster'] == null,
      );
      final candidate = a.core.chatOf(id)!;
      await original.moderate(id, 'transfer', a.id);
      await waitFor(() => candidate.handoff?['phase'] == 'invited');
      b.mesh.offline = true;
      await a.core.moderate(
        id,
        'acceptOwner',
        c.id,
        value: candidate.handoff!['ticket'],
      );
      await waitFor(() => g.handoff?['phase'] == 'commit');
      await Future<void>.delayed(const Duration(milliseconds: 100));
      await original.close();
      final resumed = start();
      addTearDown(resumed.close);
      await resumed.init();
      final restored = resumed.chatOf(id)!;
      expect(restored.role(c.id), 'member');
      expect(restored.handoff?['phase'], 'commit');
      expect(candidate.role(a.id), 'member');
      b.mesh.offline = false;
      connect(mesh, a.mesh);
      connect(mesh, b.mesh);
      await waitFor(() => !restored.frozen && !candidate.frozen);
      expect(candidate.role(a.id), 'admin');
      expect(b.core.chatOf(id)!['owner'], a.id);
    },
  );
  test(
    'transfer requires consent and all peer acknowledgements; recovery cannot resurrect the previous owner',
    () async {
      final users = [await user('Ada'), await user('Ben'), await user('Cal')];
      for (final u in users) {
        addTearDown(u.core.close);
      }
      for (int i = 0; i < users.length; i++) {
        for (final v in users.skip(i + 1)) {
          final u = users[i];
          connect(u.mesh, v.mesh);
          await u.core.addContactFromLink(v.link);
          await unlock(u, v);
        }
      }
      final [a, b, c] = users;
      final g = await a.core.createGroup('Team', [b.id, c.id]), id = g.id;
      await waitFor(
        () =>
            users.every((u) => u.core.chatOf(id) != null) &&
            g['pendingRoster'] == null,
      );
      final gb = b.core.chatOf(id)!, gc = c.core.chatOf(id)!;
      Future<String> offer() async {
        await a.core.moderate(id, 'transfer', b.id);
        await waitFor(() => gb.handoff?['phase'] == 'invited');
        return gb.handoff!['ticket'] as String;
      }

      expect(await codeOf(c.core.moderate(id, 'transfer', b.id)), 'pending');
      c.mesh.offline = true;
      await a.core.moderate(id, 'transfer', b.id);
      await Future<void>.delayed(const Duration(milliseconds: 80));
      expect(g.handoff?['phase'], 'prepare');
      expect(gb.handoff, isNull);
      await a.core.moderate(
        id,
        'cancelOwner',
        b.id,
        value: g.handoff!['ticket'],
      );
      expect(g.frozen, isFalse);
      c.mesh.offline = false;
      final stale = await offer();
      await b.core.moderate(id, 'rejectOwner', a.id, value: stale);
      await waitFor(() => !g.frozen && !gb.frozen);
      final cancelled = await offer();
      await a.core.moderate(id, 'cancelOwner', b.id, value: cancelled);
      await waitFor(() => !g.frozen && !gb.frozen);
      final ticket = await offer();
      await a.core.onAppMessage(c.id, {
        't': 'groupMod1',
        'g': id,
        'authority': {
          'phase': 'accept',
          'target': b.id,
          'ticket': ticket,
          'base': g.revision,
          'roster': 'invalid',
        },
      });
      expect(g.handoff?['phase'], 'offer');
      expect(
        await codeOf(b.core.moderate(id, 'acceptOwner', a.id, value: stale)),
        'read_only',
      );
      expect(
        await codeOf(a.core.moderate(id, 'role', c.id, value: 'visitor')),
        'read_only',
      );
      c.mesh.offline = true;
      await b.core.moderate(id, 'acceptOwner', a.id, value: ticket);
      await waitFor(() => g.handoff?['phase'] == 'commit');
      expect(g.role(a.id), 'member');
      expect(gb.role(b.id), 'member');
      expect(
        await codeOf(a.core.moderate(id, 'cancelOwner', b.id, value: ticket)),
        'read_only',
      );
      await Future<void>.delayed(const Duration(milliseconds: 100));
      c.mesh.offline = false;
      a.core.resendFor(c.id);
      await waitFor(
        () => users.every(
          (u) =>
              u.core.chatOf(id)!['owner'] == b.id && !u.core.chatOf(id)!.frozen,
        ),
      );
      expect(
        await codeOf(a.core.moderate(id, 'role', c.id, value: 'visitor')),
        'read_only',
      );
      await b.core.moderate(id, 'role', c.id, value: 'moderator');
      await waitFor(
        () =>
            g.revision == 2 &&
            gc.revision == 2 &&
            (gb['pendingMod'] as List).isEmpty,
      );
      g['owner'] = a.id;
      g['groupRevision'] = 0;
      g['recoverAuthority'] = true;
      expect(g.canPost(a.id), false);
      await a.core.moderate(id, 'checkOwner', a.id);
      await waitFor(() => !g.frozen);
      expect(g['owner'], b.id);
      expect(g.role(c.id), 'moderator');
      gc['recoverAuthority'] = true;
      gc.remove('roles');
      await c.core.moderate(id, 'checkOwner', c.id);
      await waitFor(() => !gc.frozen);
      expect(gc.role(c.id), 'moderator');
      gb['recoverAuthority'] = true;
      c.mesh.offline = true;
      await b.core.moderate(id, 'checkOwner', b.id);
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(gb.role(b.id), 'visitor');
      final witness = b.core.contactOf(a.id)!;
      witness.conflict = true;
      c.mesh.offline = false;
      b.core.resendFor(c.id);
      await Future<void>.delayed(const Duration(milliseconds: 300));
      expect(gb.frozen, isTrue);
      witness.conflict = false;
      await b.core.moderate(id, 'checkOwner', b.id);
      await waitFor(() => !gb.frozen);
      expect(gb.role(b.id), 'admin');
      final sent = await c.core.sendText(id, 'after recovery');
      await waitFor(() => sent.status == 'delivered');
      expect(b.state.msgs(id)!.last.text, 'after recovery');
    },
  );
}
