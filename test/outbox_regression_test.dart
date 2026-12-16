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
