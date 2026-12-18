import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:ripplo/util/byte_encoding.dart';

import 'core_msgs_test.dart' hide main;

void main() {
  setUp(nodes.clear);
  late User a, b;
  setUp(() async {
    a = await user('Ana', {...timing, 'tries': 1});
    b = await user('Dan');
    await a.core.addContactFromLink(b.link);
    await unlock(a, b);
    b.mesh.offline = true;
  });

  test(
    'offline reaction changes only deliver the latest choice per message',
    () async {
      final rows = a.state.msgs(b.id)!;
      final target = rows.lastWhere((m) => m.from == b.id).id;
      final other = rows.firstWhere((m) => m.from == 'me').id;
      final first = await a.core.react(b.id, target, '👍');
      await waitFor(() => first.waiting);
      final keep = await a.core.react(b.id, other, '👍');
      final literal = await a.core.sendText(b.id, '👍', target);
      final last = await a.core.react(b.id, target, '😂');
      await waitFor(() => last.waiting && keep.waiting && literal.waiting);
      final expected = [keep.id, literal.id, last.id];
      expect(a.state.outbox.keys, unorderedEquals(expected));
      expect(
        (await a.core.db.pendingMessages()).map((m) => m['id']),
        unorderedEquals(expected),
      );
      expect(rows.any((m) => m.id == first.id), isFalse);
      b.mesh.offline = false;
      await a.core.retry(first.id);
      connect(a.mesh, b.mesh);
      await waitFor(() => a.state.outbox.isEmpty, 6000);
      final received = b.state.msgs(a.id)!;
      expect(
        received.where((m) => m['reaction'] != null).map((m) => m.text),
        unorderedEquals(['👍', '😂']),
      );
      expect(received.singleWhere((m) => m['reaction'] == 2).text, '😂');
      expect(
        received.singleWhere((m) => m['reaction'] == null && m.text == '👍').re,
        isNotNull,
      );
    },
  );

  test(
    'rapid offline reaction changes keep a single durable withdrawal',
    () async {
      final target = a.state.msgs(b.id)!.lastWhere((m) => m.from == b.id).id;
      final changes = await Future.wait([
        for (final symbol in ['👍', '😂', '😢', '✖️'])
          a.core.react(b.id, target, symbol),
      ]);
      final last = changes.last;
      await waitFor(() => last.waiting);
      expect(last['reaction'], 4);
      expect(a.state.outbox.keys, [last.id]);
      expect((await a.core.db.pendingMessages()).single['id'], last.id);
      for (final old in changes.take(3)) {
        expect(await a.core.db.hasMsg(old.id), isFalse);
      }
      b.mesh.offline = false;
      await a.core.retry(last.id);
      await waitFor(() => last.status == 'delivered');
      expect(
        b.state.msgs(a.id)!.singleWhere((m) => m['reaction'] != null).text,
        '✖️',
      );
      expect(await a.core.db.pendingMessages(), isEmpty);
    },
  );

  test(
    'recover offline reactions by sequence even when timestamps are reversed',
    () async {
      final target = a.state.msgs(b.id)!.lastWhere((m) => m.from == b.id).id;
      final first = await a.core.react(b.id, target, '👍');
      await waitFor(() => first.waiting);
      // Simulate an older client, or closing right after storing the new choice.
      const next = 'fedcba9876543210fedcba9876543210';
      await a.core.db.putMsg({
        ...first,
        'id': next,
        'reaction': 2,
        'text': '😂',
        'ts': first.ts - 1,
      });
      a.state.messages.clear();
      a.core.loaded.remove(b.id);
      await a.core.recoverOutbox();
      expect(a.state.outbox.keys, [next]);
      expect(await a.core.db.hasMsg(first.id), isFalse);
      final rows = await a.core.loadMessages(b.id);
      expect(rows.singleWhere((r) => r['reaction'] != null).id, next);
      final third = await a.core.react(b.id, target, '✖️');
      await waitFor(() => third.waiting);
      expect(third['reaction'], 3);
      expect((await a.core.db.pendingMessages()).single['id'], third.id);
    },
  );

  test('replacing a reaction cancels a send still encrypting', () async {
    final target = a.state.msgs(b.id)!.lastWhere((m) => m.from == b.id).id;
    b.mesh.offline = false;
    final started = Completer<void>();
    final resume = Completer<void>();
    final finished = Completer<void>();
    a.mesh.sealHook = (tag, text) async {
      if ((jsonDecode(unutf8(text)) as Map)['reaction'] == 1) {
        started.complete();
        await resume.future;
        final packet = await a.mesh.sig.signalSeal(tag, text);
        finished.complete();
        return packet;
      }
      return a.mesh.sig.signalSeal(tag, text);
    };
    final old = await a.core.react(b.id, target, '👍');
    await started.future;
    final last = await a.core.react(b.id, target, '😂');
    resume.complete();
    await finished.future;
    await waitFor(() => last.status == 'delivered');
    expect(
      b.state.msgs(a.id)!.singleWhere((m) => m['reaction'] != null).text,
      '😂',
    );
    expect(await a.core.db.pendingMessages(), isEmpty);
    expect(await a.core.db.hasMsg(old.id), isFalse);
  });

  test(
    'group withdrawal reaches both a prior recipient and the offline member',
    () async {
      b.mesh.offline = false;
      final c = await user('Ioana');
      addTearDown(c.core.close);
      await a.core.addContactFromLink(c.link);
      final id = (await a.core.createGroup('Echipa', [b.id, c.id])).id;
      await waitFor(
        () => b.core.chatOf(id) != null && c.core.chatOf(id) != null,
      );
      final target = await a.core.sendText(id, 'test');
      await waitFor(() => target.status == 'delivered');
      c.mesh.offline = true;
      final first = await a.core.react(id, target.id, '👍');
      await waitFor(() => first.waiting && first.delivered == 1);
      expect(first.undelivered, [c.id]);
      final last = await a.core.react(id, target.id, '✖️');
      await waitFor(() => last.waiting && last.delivered == 1);
      expect(last.undelivered, [c.id]);
      expect((await a.core.db.pendingMessages()).single['id'], last.id);
      c.mesh.offline = false;
      await a.core.retry(first.id);
      await a.core.retry(last.id);
      await waitFor(() => last.status == 'delivered');
      expect(
        b.state
            .msgs(id)!
            .where((m) => m['reaction'] != null)
            .map((m) => m.text),
        ['👍', '✖️'],
      );
      expect(
        c.state.msgs(id)!.singleWhere((m) => m['reaction'] != null).text,
        '✖️',
      );
      expect(await a.core.db.pendingMessages(), isEmpty);
    },
  );

  test('backup recovery never replays a pending reaction', () async {
    final target = a.state.msgs(b.id)!.lastWhere((m) => m.from == b.id).id;
    final old = await a.core.react(b.id, target, '👍');
    await waitFor(() => old.waiting);
    a.state.messages.clear();
    a.core.loaded.remove(b.id);
    await a.core.recoverOutbox(reset: true);
    await a.core.recoverOutbox();
    final rows = await a.core.loadMessages(b.id);
    expect(rows.singleWhere((r) => r.id == old.id)['manualRetryOnly'], isTrue);
    expect(a.state.outbox, isEmpty);
    expect(await a.core.db.pendingMessages(), isEmpty);
    b.mesh.offline = false;
    connect(a.mesh, b.mesh);
    final replacement = await a.core.react(b.id, target, '😂');
    await waitFor(() => replacement.status == 'delivered');
    expect(replacement['reaction'], 2);
    expect(
      b.state.msgs(a.id)!.singleWhere((m) => m['reaction'] != null).text,
      '😂',
    );
  });

  test(
    'opening restored history will not reactivate old pending messages',
    () async {
      final msg = await a.core.sendText(b.id, 'restored');
      await waitFor(() => msg.status == 'out_of_range');
      a.state.messages.clear();
      await a.core.recoverOutbox(reset: true);
      final rows = await a.core.loadMessages(b.id);
      final restored = rows.singleWhere((r) => r.id == msg.id);
      expect(restored.status, 'failed');
      expect(await a.core.db.isQueued(msg.id), isFalse);
      b.mesh.offline = false;
      a.core.resendFor(b.id);
      await pause(120);
      expect(b.state.msgs(a.id)!.any((m) => m.text == 'restored'), isFalse);
      await a.core.retry(msg.id);
      await waitFor(() => restored.status == 'delivered');
      expect(await a.core.db.pendingMessages(), isEmpty);
    },
  );

  test(
    'removal while encrypting cancels transmission and persistence',
    () async {
      final started = Completer<void>();
      final resume = Completer<void>();
      b.mesh.offline = false;
      a.mesh.sealHook = (tag, text) async {
        if ((jsonDecode(unutf8(text)) as Map)['text'] == 'cancel') {
          started.complete();
          await resume.future;
        }
        return a.mesh.sig.signalSeal(tag, text);
      };
      final msg = await a.core.sendText(b.id, 'cancel');
      await started.future;
      await a.core.removeMessage(b.id, msg.id);
      resume.complete();
      await pause(120);
      expect(b.state.msgs(a.id)!.any((m) => m.text == 'cancel'), isFalse);
      expect(await a.core.db.hasMsg(msg.id), isFalse);
      expect(await a.core.db.pendingMessages(), isEmpty);
    },
  );

  test(
    'LoRa reach retries one queued text, without an avatar or attachments',
    () async {
      final image = await a.core.sendAttachment(
        b.id,
        file(Uint8List(20), 'image/png'),
        'image',
      );
      await waitFor(() => image.status == 'out_of_range');
      final first = await a.core.sendText(b.id, 'first');
      await waitFor(() => first.status == 'out_of_range');
      final next = await a.core.sendText(b.id, 'next');
      await waitFor(() => next.status == 'out_of_range');
      b.mesh.offline = false;
      final sealed = <Map>[];
      a.mesh.sealHook = (tag, bytes) async {
        sealed.add(jsonDecode(unutf8(bytes)) as Map);
        return a.mesh.sig.signalSeal(tag, bytes);
      };
      a.core.onLoraReach(a.core.nodeOf(b.id)!);
      a.core.onLoraReach(a.core.nodeOf(b.id)!);
      await waitFor(() => first.status == 'delivered', 3000);
      expect(sealed.single['text'], 'first');
      expect(sealed.single.containsKey('av'), isFalse);
      expect(next.status, 'out_of_range');
      expect(image.status, 'out_of_range');
      expect(await a.core.db.pendingMessages(), hasLength(2));
    },
  );

  test('radio retry in a group only targets the reachable contact', () async {
    b.mesh.offline = false;
    final c = await user('Ioana');
    await a.core.addContactFromLink(c.link);
    final group = await a.core.createGroup('Echipa', [b.id, c.id]);
    await waitFor(() => b.state.chats.any((chat) => chat.id == group.id));
    b.mesh.offline = c.mesh.offline = true;
    final msg = await a.core.sendText(group.id, 'test');
    await waitFor(() => msg.status == 'out_of_range');
    b.mesh.offline = c.mesh.offline = false;
    a.core.onLoraReach(a.core.nodeOf(b.id)!);
    await waitFor(() => msg.delivered == 1, 3000);
    expect(msg.undelivered, [c.id]);
    expect((await a.core.db.pendingMessages()).single['undelivered'], [c.id]);
    await a.core.retry(msg.id);
    await waitFor(() => msg.status == 'delivered');
    expect(await a.core.db.pendingMessages(), isEmpty);
  });
}
