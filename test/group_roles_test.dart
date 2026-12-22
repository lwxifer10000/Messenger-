import 'package:flutter_test/flutter_test.dart';
import 'package:ripplo/core/app_state.dart';
import 'core_msgs_test.dart' hide main;

void main() {
  setUp(nodes.clear);
  test('role restoration at all six mute deadlines and posting policies', () {
    final g = Chat(
      RipploState().map({
        'type': 'group',
        'owner': 'a',
        'roles': {'b': 'moderator', 'd': 'visitor'},
      }),
    );
    expect(muteMinutes, [5, 30, 60, 1440, 10080, 43200]);
    for (final duration in muteMinutes) {
      final end = duration * 60000;
      g['muteUntil'] = {'b': end};
      expect(g.canPost('b', end - 1), false);
      expect(g.role('b', end), 'moderator');
      expect(g.canManage('b', 'c', end - 1), false);
      expect(g.canManage('b', 'c', end), true);
    }
    g['posting'] = 'staff';
    expect(g.canPost('c'), false);
    expect(g.canPost('b'), true);
    expect(g.canPost('d'), false);
    g['announcements'] = true;
    expect(g.canPost('a'), true);
    expect(g.canPost('b'), false);
  });
  test(
    'three peers enforce admin sequencing, moderation, replay and restrictions',
    () async {
      final users = [
        await user('Alice'),
        await user('Bob'),
        await user('Carol'),
      ];
      final [a, b, c] = users;
      for (final u in users) {
        addTearDown(u.core.close);
      }
      for (int i = 0; i < 3; i++) {
        for (final v in users.skip(i + 1)) {
          final u = users[i];
          connect(u.mesh, v.mesh);
          await u.core.addContactFromLink(v.link);
          await unlock(u, v);
        }
      }
      final g = await a.core.createGroup('Team', [b.id, c.id]);
      final id = g.id;
      Future<void> sync(int revision) async {
        await waitFor(
          () => users.every((u) => u.core.chatOf(id)?.revision == revision),
        );
      }

      await sync(0);
      final msg = await c.core.sendText(id, 'first');
      await waitFor(() => msg.status == 'delivered');
      await a.core.moderate(id, 'role', b.id, value: 'moderator');
      await sync(1);
      await b.core.moderate(id, 'edit', c.id, value: 'new', message: msg.id);
      await sync(2);
      expect(g.change('${c.id}.${msg.id}')?['actor'], b.id);
      expect(c.core.chatOf(id)!.change(msg.id)?['value'], 'new');
      expect(
        await codeOf(b.core.moderate(id, 'mute', a.id, value: 5)),
        'read_only',
      );
      expect(
        await codeOf(b.core.moderate(id, 'role', c.id, value: 'moderator')),
        'read_only',
      );
      await waitFor(() => (g['pendingMod'] as List).isEmpty);
      a.mesh.offline = true;
      await b.core.moderate(id, 'mute', c.id, value: 5);
      await pause(80);
      expect(g.revision, 2);
      expect(
        (await b.core.db.get('chats', id) as Map)['requestMod'],
        isNotNull,
      );
      a.mesh.offline = false;
      b.core.resendFor(a.id);
      await sync(3);
      expect(await codeOf(c.core.sendText(id, 'blocked')), 'read_only');
      expect(a.core.routeChat(c.id, {'g': id}), isNull);
      expect(a.core.groupCalls.eligible(id, c.id), false);
      await a.core.onAppMessage(b.id, {
        't': 'groupMod1',
        'g': id,
        'event': {'base': 2, 'op': 'mute', 'target': c.id, 'value': 1440},
      });
      expect(g.revision, 3);
      await a.core.moderate(id, 'mute', c.id, value: 0);
      await sync(4);
      expect(a.core.routeChat(c.id, {'g': id}), id);
      await a.core.moderate(id, 'hide', c.id, message: msg.id);
      await sync(5);
      expect(c.core.chatOf(id)!.change(msg.id)?['op'], 'hide');
      await a.core.moderate(id, 'role', b.id, value: 'visitor');
      await sync(6);
      expect(
        await codeOf(b.core.moderate(id, 'mute', c.id, value: 5)),
        'read_only',
      );
      expect(b.core.chatOf(id)!['modLog'], isNull);
      expect((await b.core.db.get('chats', id) as Map)['groupRevision'], 6);
      await waitFor(() => (g['pendingMod'] as List).isEmpty);
      // A member's proposed actor never overrides the envelope identity.
      await a.core.onAppMessage(c.id, {
        't': 'groupMod1',
        'g': id,
        'event': {
          'base': 6,
          'actor': a.id,
          'target': c.id,
          'op': 'role',
          'value': 'moderator',
        },
      });
      await b.core.onAppMessage(c.id, {
        't': 'groupMod1',
        'g': id,
        'event': {
          'base': 6,
          'actor': a.id,
          'at': 1,
          'target': b.id,
          'op': 'role',
          'value': 'moderator',
        },
      });
      expect(g.revision, 6);
      expect(b.core.chatOf(id)!.role(b.id), 'visitor');
      c.mesh.offline = true;
      await a.core.moderate(id, 'posting', a.id, value: 'staff');
      await a.core.moderate(id, 'role', b.id, value: 'member');
      await waitFor(() => b.core.chatOf(id)!.revision == 8);
      expect(c.core.chatOf(id)!.revision, 6);
      c.mesh.offline = false;
      a.core.resendFor(c.id);
      await sync(8);
      await waitFor(() => (g['pendingMod'] as List).isEmpty);
      expect(await codeOf(c.core.sendText(id, 'staff only')), 'read_only');
      expect(c.core.chatOf(id)!.role(b.id), 'member');
    },
  );
}
