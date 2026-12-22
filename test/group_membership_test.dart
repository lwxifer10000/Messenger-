import 'package:flutter_test/flutter_test.dart';
import 'core_msgs_test.dart' hide main;

void main() {
  setUp(nodes.clear);
  test(
    'membership changes across four peers keep old messages out of new admissions',
    () async {
      final users = [
        await user('Ada'),
        await user('Ben'),
        await user('Cal'),
        await user('Dee'),
      ];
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
      final [a, b, c, d] = users;
      final g = await a.core.createGroup('Team', [b.id, c.id]);
      final id = g.id;
      Future<void> sync(int rev, int count) async {
        await waitFor(
          () =>
              users
                  .take(count)
                  .every((u) => u.core.chatOf(id)?.revision == rev) &&
              (g['pendingMod'] as List? ?? []).isEmpty,
        );
      }

      await sync(0, 3);
      final first = await a.core.sendText(id, 'prior');
      await waitFor(() => first.status == 'delivered');
      await a.core.moderate(id, 'role', b.id, value: 'moderator');
      await sync(1, 3);
      expect(await codeOf(b.core.moderate(id, 'add', d.id)), 'read_only');
      await a.core.moderate(id, 'staffInvite', a.id, value: true);
      await sync(2, 3);
      await b.core.moderate(id, 'add', d.id);
      await sync(3, 4);
      final joined = d.core.chatOf(id)!;
      expect(joined.role(b.id), 'moderator');
      expect(joined['modLog'], isNull);
      expect(d.core.routeChat(a.id, a.core.textBody(first, id)), isNull);
      final fresh = await c.core.sendText(id, 'all four');
      await waitFor(() => fresh.status == 'delivered');
      expect(d.state.msgs(id)!.single.text, 'all four');
      expect(await codeOf(b.core.moderate(id, 'remove', a.id)), 'read_only');
      expect(await codeOf(b.core.moderate(id, 'ban', d.id)), 'read_only');
      await b.core.moderate(id, 'remove', d.id);
      await sync(4, 4);
      expect(joined.excluded, true);
      expect(await codeOf(d.core.sendText(id, 'gone')), 'read_only');
      expect(a.core.routeChat(d.id, {'g': id, 't': 'msg', 'epoch': 4}), isNull);
      expect(c.core.recipientsOf(id), isNot(contains(d.id)));
      await a.core.moderate(id, 'add', d.id);
      await sync(5, 4);
      expect(joined.excluded, false);
      expect(d.core.routeChat(c.id, c.core.textBody(fresh, id)), isNull);
      await d.core.onAppMessage(a.id, {
        't': 'groupMod1',
        'g': id,
        'event': {'op': 'excluded', 'base': 3},
      });
      expect(joined.excluded, false);
      await a.core.moderate(id, 'ban', d.id);
      await sync(6, 4);
      expect(await codeOf(a.core.moderate(id, 'add', d.id)), 'read_only');
      await a.core.moderate(id, 'unban', d.id);
      await sync(7, 3);
      expect(joined.excluded, true);
      await a.core.moderate(id, 'add', d.id);
      await sync(8, 4);
      final last = await d.core.sendText(id, 'joined again');
      await waitFor(() => last.status == 'delivered');
      expect(last.delivered, 3);
      await a.core.moderate(
        id,
        'edit',
        a.id,
        message: first.id,
        value: 'Updated earlier text',
      );
      await sync(9, 4);
      expect(joined.change('${a.id}.${first.id}'), isNull);
      expect(
        b.core.chatOf(id)!.change('${a.id}.${first.id}')?['value'],
        'Updated earlier text',
      );
      final other = await a.core.createGroup('Elsewhere', [b.id, c.id]);
      await waitFor(
        () =>
            c.core.chatOf(other.id) != null && b.core.chatOf(other.id) != null,
      );
      d.mesh.offline = true;
      await a.core.moderate(other.id, 'add', d.id);
      final welcome = (other['pendingMod'] as List).last['event'];
      await a.core.moderate(other.id, 'remove', d.id);
      d.mesh.offline = false;
      await pause(120);
      a.core.resendFor(d.id);
      await waitFor(() => (other['pendingMod'] as List).isEmpty);
      expect(d.core.chatOf(other.id), isNull);
      await d.core.onAppMessage(a.id, {
        't': 'groupMod1',
        'g': other.id,
        'event': welcome,
      });
      expect(d.core.chatOf(other.id), isNull);
      await a.core.moderate(other.id, 'add', d.id);
      await waitFor(() => d.core.chatOf(other.id)?.revision == 3);
    },
  );
}
