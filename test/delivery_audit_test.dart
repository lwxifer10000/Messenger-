import 'dart:convert';
import 'dart:async';
import 'package:flutter_test/flutter_test.dart';
import 'core_contacts_test.dart' hide main;

import 'dart:typed_data';
import 'package:ripplo/data/app_database.dart';
import 'package:ripplo/core/messenger_core.dart';

class Stable extends FakeMesh {
  final key = Uint8List(32);
  @override
  Future<({Uint8List key, bool insecure})> getDbKey() async =>
      (key: Uint8List.fromList(key), insecure: false);
}

void main() {
  setUp(nodes.clear);
  Future<(U, U)> pair({bool accept = true}) async {
    final a = await user('Ana');
    final mesh = Stable();
    final core = Core(
      mesh: mesh,
      raw: MemoryRawStore(),
      timing: timing,
      notifier: (_) {},
    );
    await core.init();
    await core.createProfile('Dan');
    final b = U(mesh, core, core.myInviteLink());
    addTearDown(a.core.close);
    addTearDown(b.core.close);
    await a.core.invite(personOf(b));
    await waitFor(() => b.contact(a.id)?.request == 'in');
    if (accept) {
      await b.core.acceptRequest(a.id);
      await waitFor(() => a.core.chatOf(b.id) != null);
      await pause(120);
    }
    return (a, b);
  }

  test('01 message arriving before accept', () async {
    final (a, b) = await pair(accept: false);
    final hold = Completer<void>(), seen = Completer<void>();
    b.mesh.sendHook = (p, orig) async {
      if (!seen.isCompleted) {
        seen.complete();
        await hold.future;
      }
      return orig(p);
    };
    await b.core.acceptRequest(a.id);
    await seen.future;
    final m = await b.core.sendText(a.id, 'first');
    await pause(220);
    hold.complete();
    await waitFor(() => a.core.chatOf(b.id) != null);
    await pause(550);
    expect(m.status, 'delivered');
    expect(
      (await a.core.db.msgs(b.id)).any((x) => x['text'] == 'first'),
      isTrue,
    );
  });
  test('02 unread after withdrawal', () async {
    final (a, b) = await pair();
    final m = await a.core.sendText(b.id, 'withdraw');
    await waitFor(() => b.core.chatOf(a.id)?.unread == 1);
    await a.core.unsendMessage(b.id, m.id);
    await waitFor(() => b.state.msgs(a.id)!.isEmpty);
    await pause(120);
    expect(b.core.chatOf(a.id)!.lastText, '');
    expect(b.core.chatOf(a.id)!.unread, 0);
  });
  test('03 offline group invitation then online text', () async {
    final (a, b) = await pair();
    b.mesh.offline = true;
    final g = await a.core.createGroup('Example', [b.id]);
    b.mesh.offline = false;
    connect(a.mesh, b.mesh);
    await pause(350);
    final m = await a.core.sendText(g.id, 'group text');
    await pause(1200);
    expect(m.status, 'delivered');
    expect(
      (await b.core.db.msgs(g.id)).any((x) => x['text'] == 'group text'),
      true,
    );
    expect(b.state.msgs(g.id)?.any((x) => x.text == 'group text'), true);
  });
  test('04 new message after local chat deletion', () async {
    final (a, b) = await pair();
    await b.core.deleteChat(a.id);
    expect(b.core.chatOf(a.id), isNull);
    final m = await a.core.sendText(b.id, 'again');
    await pause(450);
    expect(m.status, 'delivered');
    expect((await b.core.db.msgs(a.id)).any((x) => x['text'] == 'again'), true);
    expect(b.core.chatOf(a.id) != null, isTrue);
    expect(b.state.msgs(a.id)?.any((x) => x.text == 'again'), true);
  });
  test('05 muted chat after first message', () async {
    final (a, b) = await pair();
    b.core.chatOf(a.id)!['alerts'] = 'off';
    await b.core.persistChat(b.core.chatOf(a.id)!);
    await a.core.sendText(b.id, 'new');
    await waitFor(() => b.core.chatOf(a.id)!.unread == 1);
    expect(b.core.chatOf(a.id)!['alerts'], 'off');
  });
  test('06 online group control', () async {
    final (a, b) = await pair();
    final g = await a.core.createGroup('Example', [b.id]);
    await waitFor(() => b.core.chatOf(g.id) != null);
    await a.core.sendText(g.id, 'group text');
    await waitFor(
      () => b.state.msgs(g.id)?.any((x) => x.text == 'group text') ?? false,
    );
  });

  test(
    '07 acceptance survives a completed offline attempt and restart',
    () async {
      final (a, b) = await pair(accept: false);
      b.mesh.offline = true;
      await b.core.acceptRequest(a.id);
      await pause(250);
      await b.core.close();
      b.mesh.offline = false;
      await b.core.init();
      await waitFor(() => a.core.chatOf(b.id) != null, 6500);
    },
  );
  test('08 offline decline then reconnect', () async {
    final (a, b) = await pair(accept: false);
    b.mesh.offline = true;
    await b.core.declineRequest(a.id);
    await pause(350);
    b.mesh.offline = false;
    connect(a.mesh, b.mesh);
    await pause(5700);
    expect(b.contact(a.id) == null, true);
    expect(
      a.contact(b.id)?.request != 'out' ||
          a.contact(b.id)?.inviteFailed == true,
      true,
      reason:
          'stuck without retry if the pending invitation cannot be declined',
    );
  });
  test(
    '09 after deletion the first incoming text is listed after restart',
    () async {
      final (a, b) = await pair();
      await b.core.deleteChat(a.id);
      await a.core.sendText(b.id, 'saved');
      await pause(500);
      await b.core.close();
      await b.core.init();
      expect(
        (await b.core.db.msgs(a.id)).any((x) => x['text'] == 'saved'),
        isTrue,
      );
      expect(b.core.chatOf(a.id) != null, isTrue);
    },
  );
  test('10 unread count after deleting one of two received messages', () async {
    final (a, b) = await pair();
    await a.core.sendText(b.id, 'keep');
    final m = await a.core.sendText(b.id, 'withdraw');
    await waitFor(() => b.core.chatOf(a.id)?.unread == 2);
    await a.core.unsendMessage(b.id, m.id);
    await waitFor(() => b.state.msgs(a.id)!.length == 1);
    await pause(120);
    expect(b.core.chatOf(a.id)!.lastText, 'keep');
    expect(b.core.chatOf(a.id)!.unread, 1);
  });

  test(
    '11 a transport ACK alone never marks negotiated text delivered',
    () async {
      final (a, b) = await pair();
      final block = Completer<void>();
      b.mesh.sendHook = (p, orig) async {
        await block.future;
        return orig(p);
      };
      final sent = await a.core.sendText(b.id, 'saved only');
      await waitFor(() => b.core.chatOf(a.id)?.unread == 1);
      await pause(520);
      expect(sent.status, isNot('delivered'));
      block.complete();
      await waitFor(() => sent.status == 'delivered');
      expect(b.state.msgs(a.id)!.length, 1);
      expect(b.core.chatOf(a.id)!.unread, 1);
    },
  );
  test('12 withdrawal of old read message preserves new unread', () async {
    final (a, b) = await pair();
    final old = await a.core.sendText(b.id, 'old');
    await waitFor(() => b.core.chatOf(a.id)?.unread == 1);
    b.core.markRead(a.id);
    await a.core.sendText(b.id, 'fresh');
    await waitFor(() => b.core.chatOf(a.id)?.unread == 1);
    await a.core.unsendMessage(b.id, old.id);
    await waitFor(() => b.state.msgs(a.id)!.length == 1);
    expect(b.core.chatOf(a.id)!.unread, 1);
  });

  test('13 only saved orphan rows recover after restart', () async {
    final (a, b) = await pair();
    await a.core.sendText(b.id, 'saved orphan');
    await waitFor(() => b.core.chatOf(a.id)?.unread == 1);
    await pause(120);
    await b.core.db.del('chats', a.id);
    await b.core.close();
    await b.core.init();
    expect(b.core.chatOf(a.id)?.lastText, 'saved orphan');
    await b.core.deleteChat(a.id);
    await b.core.close();
    await b.core.init();
    expect(b.core.chatOf(a.id), isNull);
  });
  test('14 pending roster survives restart of owner', () async {
    final (a, b) = await pair();
    a.mesh.offline = true;
    final g = await b.core.createGroup('Example', [a.id]);
    await b.core.close();
    await b.core.init();
    a.mesh.offline = false;
    connect(a.mesh, b.mesh);
    final m = await b.core.sendText(g.id, 'after restart');
    await waitFor(() => m.status == 'delivered', 5000);
    expect(a.state.msgs(g.id)?.single.text, 'after restart');
  });
  test('late saved ACK reconciles outbox after local timeout', () async {
    final (a, b) = await pair();
    final block = Completer<void>();
    b.mesh.sendHook = (p, orig) async {
      await block.future;
      return orig(p);
    };
    final sent = await a.core.sendText(b.id, 'slow receipt');
    await waitFor(() => b.core.chatOf(a.id)?.unread == 1);
    await waitFor(() => sent.status == 'out_of_range', 5000);
    expect(a.state.outbox.containsKey(sent.id), isTrue);
    block.complete();
    await pause(350);
    expect(sent.status, 'delivered');
    expect(sent['readByPeer'], isNot(true));
    expect(a.state.outbox.containsKey(sent.id), isFalse);
    expect(await a.core.db.isQueued(sent.id), isFalse);
    expect(b.state.msgs(a.id)!.length, 1);
  });

  test('an unredeemed stranger gets no automatic saved receipt', () async {
    final a = await user('Sender'), b = await user('Receiver');
    addTearDown(a.core.close);
    addTearDown(b.core.close);
    await burn(b);
    final replies = <String>[];
    b.mesh.sealHook = (tag, bytes, orig) {
      final obj = jsonDecode(utf8.decode(bytes));
      if (obj['t'] == 'savedV1') replies.add(obj['key'] as String);
      return orig(tag, bytes);
    };
    await a.core.addContactFromLink(b.link);
    final m = await a.core.sendText(b.id, 'first');
    await waitFor(() => b.state.msgs(a.id)?.isNotEmpty == true);
    await pause(120);
    expect(b.contact(a.id)!.addedVia, 'incoming');
    expect(replies, isNot(contains('m/${m.id}')));
  });

  test('receipt from another paired peer never drains the outbox', () async {
    final (a, b) = await pair();
    final c = await user('Other');
    addTearDown(c.core.close);
    await a.core.invite(personOf(c));
    await waitFor(() => c.contact(a.id)?.request == 'in');
    await c.core.acceptRequest(a.id);
    await waitFor(() => a.core.chatOf(c.id) != null);
    b.mesh.offline = true;
    final m = await a.core.sendText(b.id, 'private');
    await waitFor(() => m.waiting);
    await a.core.handleOpened(
      record(c, {'t': 'savedV1', 'key': 'm/${m.id}'}, false),
    );
    expect(a.state.outbox.containsKey(m.id), isTrue);
    expect(m.delivered, 0);
    expect(m.undelivered, [b.id]);
  });
}
