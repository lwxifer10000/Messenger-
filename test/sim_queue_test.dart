import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:ripplo/core/app_state.dart';
import 'core_msgs_test.dart' hide main;

void main() {
  late User a, b;
  late Contact peer;
  late Msg message;
  const text = 'Salut! Ținem legătura. &?#\n+40';
  setUp(() async {
    nodes.clear();
    a = await user('Ana', {...timing, 'tries': 1});
    b = await user('Dan');
    await a.core.addContactFromLink(b.link);
    await unlock(a, b);
    b.mesh.offline = true;
    peer = a.state.contact(b.id)!;
    message = await a.core.sendText(b.id, text);
    await waitFor(() => message.waiting);
    await a.core.db.waitForMessage(message.id);
  });
  tearDown(() async {
    await a.core.close();
    await b.core.close();
  });

  test('SMS pause survives outbox recovery and opening history', () async {
    expect(
      await a.core.openPendingSms(peer, message, text, (_) async => true),
      true,
    );
    final id = message.id;
    a.state.messages.clear();
    await a.core.recoverOutbox();
    final pending = a.state.outbox[id]!;
    expect(pending.retryPaused, isTrue);
    final rows = await a.core.loadMessages(b.id);
    expect(identical(rows.singleWhere((m) => m.id == id), pending), isTrue);
    expect(pending.text, text);
    expect(pending.waiting, isTrue);
  });

  test(
    'pause reaches storage before the SMS editor; delivery is never inferred',
    () async {
      final opened = await a.core.openPendingSms(peer, message, text, (
        copy,
      ) async {
        expect(copy, text);
        expect(message.retryPaused, isTrue);
        expect((await a.core.db.pendingMessages()).single['retryPaused'], true);
        return true;
      });
      expect(opened, true);
      expect(message.waiting, true);
      expect(message.delivered, 0);
      expect(message.undelivered, [b.id]);
      b.mesh.offline = false;
      a.state.neighbors.add(
        Neighbor(a.state.map({'node': a.core.nodeOf(b.id), 'medium': 'ble'})),
      );
      a.core.resendFor(b.id);
      await pause(80);
      expect(message.waiting, true);
      expect(b.state.msgs(a.id)!.any((m) => m.text == text), false);
      await a.core.setRetryPaused(message.id, false);
      await waitFor(() => message.status == 'delivered');
      expect(b.state.msgs(a.id)!.where((m) => m.text == text), hasLength(1));
    },
  );

  test(
    'failed launch restores retries, earlier user pause survives failures',
    () async {
      expect(
        await a.core.openPendingSms(peer, message, text, (_) async => false),
        false,
      );
      expect(message.retryPaused, false);
      expect((await a.core.db.pendingMessages()).single['retryPaused'], isNull);
      await expectLater(
        a.core.openPendingSms(
          peer,
          message,
          text,
          (_) async => throw StateError('unavailable'),
        ),
        throwsStateError,
      );
      expect(message.retryPaused, false);
      await a.core.setRetryPaused(message.id, true);
      expect(
        await a.core.openPendingSms(peer, message, text, (_) async => false),
        false,
      );
      expect(message.retryPaused, true);
    },
  );

  test(
    'repeated taps do not start two composers or race a Messenger retry',
    () async {
      final entered = Completer<void>();
      final done = Completer<bool>();
      final opening = a.core.openPendingSms(peer, message, text, (_) {
        entered.complete();
        return done.future;
      });
      await entered.future;
      b.mesh.offline = false;
      expect(
        await a.core.openPendingSms(peer, message, text, (_) async => true),
        false,
      );
      await a.core.retry(message.id);
      expect(message.waiting, true);
      expect(message.retryPaused, true);
      done.complete(true);
      expect(await opening, true);
    },
  );

  test(
    'stale preview, conflicting contact, removed contact and delivered text are blocked',
    () async {
      Future<bool> never(String _) => fail('Unexpected plaintext handoff');
      expect(
        await a.core.openPendingSms(peer, message, 'another draft', never),
        false,
      );
      peer.conflict = true;
      expect(await a.core.openPendingSms(peer, message, text, never), false);
      peer.conflict = false;
      b.mesh.offline = false;
      await a.core.retry(message.id);
      expect(message.status, 'delivered');
      expect(await a.core.openPendingSms(peer, message, text, never), false);
      b.mesh.offline = true;
      final next = await a.core.sendText(b.id, text);
      await waitFor(() => next.waiting);
      await a.core.deleteContact(b.id);
      expect(await a.core.openPendingSms(peer, next, text, never), false);
    },
  );

  test(
    'attachment captions and group messages stay inside Messenger',
    () async {
      final image = await a.core.sendAttachment(
        b.id,
        file(Uint8List(20), 'image/jpeg'),
        'image',
        caption: text,
      );
      await waitFor(() => image.waiting);
      Future<bool> never(String _) => fail('Unexpected plaintext handoff');
      expect(await a.core.openPendingSms(peer, image, text, never), false);
      final chat = a.state.chats.firstWhere((c) => c.id == b.id);
      chat['type'] = 'group';
      expect(await a.core.openPendingSms(peer, message, text, never), false);
      expect(message.retryPaused, false);
    },
  );
}
