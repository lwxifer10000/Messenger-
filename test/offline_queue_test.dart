import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:ripplo/core/app_state.dart';
import 'package:ripplo/util/byte_encoding.dart';

import 'core_msgs_test.dart' hide main;

void main() {
  late User a, b;
  final periodic = <Timer, void Function(Timer)>{};
  final sent = <String>[];
  void nearby(User u, {String medium = 'lan'}) {
    a.state.neighbors.add(
      Neighbor(a.state.map({'node': a.core.nodeOf(u.id), 'medium': medium})),
    );
  }

  Future<Msg> queued(String text, [String? id]) async {
    final m = await a.core.sendText(id ?? b.id, text);
    await waitFor(() => m.waiting);
    return m;
  }

  setUp(() async {
    nodes.clear();
    sent.clear();
    periodic.clear();
    a = await runZoned(
      () => user('Ana', {...timing, 'tries': 1, 'resend': 60, 'resendGap': 15}),
      zoneSpecification: ZoneSpecification(
        createPeriodicTimer: (self, parent, zone, delay, callback) {
          final timer = parent.createPeriodicTimer(zone, delay, callback);
          if (delay == const Duration(minutes: 1)) periodic[timer] = callback;
          return timer;
        },
      ),
    );
    b = await user('Dan');
    await a.core.addContactFromLink(b.link);
    await unlock(a, b);
    b.mesh.offline = true;
    a.mesh.sealHook = (tag, bytes) async {
      final body = jsonDecode(unutf8(bytes)) as Map;
      if (body['t'] == 'msg') sent.add(body['text'] as String);
      return a.mesh.sig.signalSeal(tag, bytes);
    };
  });

  test(
    'ordered delivery, repeated signals and manual retry share one send',
    () async {
      final first = await queued('one');
      await queued('two');
      final last = await queued('three');
      sent.clear();
      nearby(b);
      b.mesh.offline = false;
      final gate = Completer<void>();
      a.mesh.sendHook = (_) async {
        await gate.future;
        return null;
      };
      for (var i = 0; i < 10; i++) {
        a.core.resendFor(b.id);
      }
      await waitFor(() => sent.isNotEmpty);
      await a.core.retry(first.id);
      await pause(35);
      expect(sent, ['one']);
      gate.complete();
      await waitFor(() => last.status == 'delivered');
      expect(sent, ['one', 'two', 'three']);
      expect(a.state.outbox, isEmpty);
      expect(await a.core.db.pendingMessages(), isEmpty);
    },
  );

  test(
    'pause survives recovery and applies to radio and direct contact',
    () async {
      final old = await queued('later');
      await a.core.setRetryPaused(old.id, true);
      final next = await queued('now');
      a.state.messages.clear();
      await a.core.recoverOutbox();
      final restored = a.state.outbox[old.id]!;
      expect(restored.retryPaused, isTrue);
      b.mesh.offline = false;
      sent.clear();
      a.core.onLoraReach(a.core.nodeOf(b.id)!);
      await waitFor(() => !a.state.outbox.containsKey(next.id));
      nearby(b);
      a.core.resendFor(b.id);
      await pause(100);
      expect(sent, ['now']);
      await a.core.setRetryPaused(old.id, false);
      await waitFor(() => restored.status == 'delivered');
      expect(sent, ['now', 'later']);
      expect(await a.core.db.pendingMessages(), isEmpty);
    },
  );

  test('a direct group retry contacts only the returning member', () async {
    b.mesh.offline = false;
    final c = await user('Mara');
    await a.core.addContactFromLink(c.link);
    final g = await a.core.createGroup('Grup', [b.id, c.id]);
    await waitFor(() => b.state.chats.any((chat) => chat.id == g.id));
    b.mesh.offline = c.mesh.offline = true;
    final m = await queued('team', g.id);
    b.mesh.offline = c.mesh.offline = false;
    nearby(b);
    sent.clear();
    a.core.resendFor(b.id);
    await waitFor(() => m.delivered == 1 && m.waiting);
    expect(m.undelivered, [c.id]);
    expect(sent, ['team']);
    nearby(c);
    a.core.resendFor(c.id);
    await waitFor(() => m.status == 'delivered');
    expect(sent, ['team', 'team']);
  });

  test('simultaneous group reconnect completes both deliveries', () async {
    b.mesh.offline = false;
    final c = await user('Ion');
    await a.core.addContactFromLink(c.link);
    final g = await a.core.createGroup('Grup', [b.id, c.id]);
    await waitFor(() => b.state.chats.any((chat) => chat.id == g.id));
    b.mesh.offline = c.mesh.offline = true;
    final m = await queued('hello', g.id);
    b.mesh.offline = c.mesh.offline = false;
    sent.clear();
    for (final u in [b, c]) {
      nearby(u);
      a.core.resendFor(u.id);
    }
    await waitFor(() => m.status == 'delivered');
    expect(sent, ['hello', 'hello']);
    expect(m.delivered, 2);
    expect(await a.core.db.pendingMessages(), isEmpty);
  });

  test('transient failure retries without a second hello', () async {
    nearby(b, medium: 'ble');
    final m = await queued('again');
    b.mesh.offline = false;
    await waitFor(() => m.status == 'delivered', 2000);
    expect(sent, ['again', 'again']);
  });

  test('disappearing link stops the batch and cancels timed sends', () async {
    await queued('first');
    final m = await queued('second');
    nearby(b);
    sent.clear();
    b.mesh.offline = false;
    a.mesh.sendHook = (_) async {
      a.state.neighbors.clear();
      return null;
    };
    a.core.resendFor(b.id);
    await waitFor(() => sent.isNotEmpty);
    await pause(150);
    expect(sent, ['first']);
    expect(m.waiting, isTrue);
    await a.core.deleteChat(b.id);
    expect(a.state.outbox, isEmpty);
    expect(await a.core.db.pendingMessages(), isEmpty);
  });

  test('persistent failure stops after three timed attempts', () async {
    nearby(b);
    final m = await queued('limited');
    await waitFor(() => sent.length >= 4, 2000);
    await pause(540);
    expect(sent, hasLength(4));
    expect(m.waiting, isTrue);
    expect(await a.core.db.isQueued(m.id), isTrue);
  });

  test(
    'silent link recovery after timed attempts uses one foreground probe',
    () async {
      nearby(b);
      final m = await queued('stuck');
      await waitFor(() => sent.length == 4 && m.waiting, 3000);
      await pause(100);
      b.mesh.offline = false;
      for (var i = 0; i < 5; i++) {
        a.mesh.emit('relayVisibility', {'background': true});
        a.mesh.emit('relayVisibility', {'background': false});
      }
      await waitFor(() => m.status == 'delivered', 2000);
      expect(sent, hasLength(5));
      expect(
        b.state.msgs(a.id)!.where((row) => row.text == 'stuck'),
        hasLength(1),
      );
      expect(await a.core.db.pendingMessages(), isEmpty);
    },
  );

  test(
    'foreground review respects paused and manual-only rows after recovery',
    () async {
      final paused = await queued('paused');
      await a.core.setRetryPaused(paused.id, true);
      final manual = await queued('manual');
      final normal = await queued('normal');
      a.state.messages.clear();
      await a.core.recoverOutbox();
      a.state.outbox[manual.id]!['manualRetryOnly'] = true;
      sent.clear();
      nearby(b);
      b.mesh.offline = false;
      a.mesh.emit('relayVisibility', {'background': false});
      await waitFor(() => !a.state.outbox.containsKey(normal.id), 2000);
      expect(sent, ['normal']);
      expect(a.state.outbox.keys, unorderedEquals([paused.id, manual.id]));
    },
  );

  test(
    'background review limits failed probes but a new route bypasses backoff',
    () async {
      final m = await queued('recover');
      nearby(b);
      sent.clear();
      final timer = a.core.logTimer!;
      final tick = periodic[timer]!;
      tick(timer);
      await waitFor(() => sent.isNotEmpty && m.waiting);
      await pause(120);
      tick(timer);
      a.mesh.emit('relayVisibility', {'background': false});
      await pause(140);
      expect(sent, ['recover']);
      b.mesh.offline = false;
      a.core.resendFor(b.id);
      await waitFor(() => m.status == 'delivered');
      expect(sent, ['recover', 'recover']);
      expect(await a.core.db.pendingMessages(), isEmpty);
    },
  );

  test('a deleted item and a closed queue cannot wake up later', () async {
    // Hold only the retry timer. Waiting for the queue to settle can take
    // longer than 60 ms on a busy runner. The same peer shares one timer.
    final timers = <Timer>[];
    final callbacks = <void Function()>[];
    await runZoned(
      () async {
        nearby(b);
        final msg = await queued('delete');
        await waitFor(() => timers.isNotEmpty);
        await a.core.removeMessage(b.id, msg.id);
        expect(a.state.outbox.containsKey(msg.id), isFalse);
        await queued('close');
        await a.core.close();
      },
      zoneSpecification: ZoneSpecification(
        createTimer: (self, parent, zone, delay, callback) {
          if (delay != Duration(milliseconds: a.core.tm('resend'))) {
            return parent.createTimer(zone, delay, callback);
          }
          final timer = parent.createTimer(
            zone,
            const Duration(minutes: 1),
            callback,
          );
          timers.add(timer);
          callbacks.add(callback);
          return timer;
        },
      ),
    );
    expect(timers, hasLength(1));
    expect(timers.single.isActive, isFalse);
    b.mesh.offline = false;
    // Even an event already posted before cancellation must respect close().
    callbacks.single();
    await pause(140);
    expect(sent, ['delete', 'close']);
  });

  test('a radio neighbor cannot start an automatic media retry', () async {
    final m = await a.core.sendAttachment(
      b.id,
      file(Uint8List(20), 'image/png'),
      'image',
    );
    await waitFor(() => m.waiting);
    nearby(b, medium: 'lora');
    b.mesh.offline = false;
    a.core.resendFor(b.id);
    await pause(100);
    expect(m.waiting, isTrue);
    a.state.neighbors.clear();
    nearby(b);
    a.core.resendFor(b.id);
    await waitFor(() => m.status == 'delivered');
    expect(a.state.outbox, isEmpty);
  });

  test(
    'route lost during sealing cannot spill the retry onto another link',
    () async {
      final m = await queued('sensitive');
      nearby(b);
      b.mesh.offline = false;
      final started = Completer<void>();
      final sentPackets = <Uint8List>[];
      a.mesh.sendHook = (bytes) async {
        sentPackets.add(bytes);
        return null;
      };
      a.mesh.sealHook = (tag, bytes) async {
        a.state.neighbors.clear();
        started.complete();
        return a.mesh.sig.signalSeal(tag, bytes);
      };
      a.core.resendFor(b.id);
      await started.future;
      await waitFor(() => m.waiting);
      expect(sentPackets, isEmpty);
      expect(await a.core.db.isQueued(m.id), isTrue);
    },
  );

  test('a hello received before neighbor-up still wakes the queue', () async {
    final m = await queued('early');
    b.mesh.offline = false;
    a.core.helloCards[b.mesh.node] = {'id': b.id};
    a.core.onNeighbor({'node': b.mesh.node, 'medium': 'lan', 'up': true});
    await waitFor(() => m.status == 'delivered', 2000);
    expect(await a.core.db.pendingMessages(), isEmpty);
  });

  test('a new hello during the initial send waits for the result', () async {
    final blocked = Completer<void>();
    final first = Completer<void>();
    nearby(b);
    a.mesh.sendHook = (packet) async {
      if (!first.isCompleted) {
        first.complete();
        await blocked.future;
        final result = await a.mesh.rawSend(packet);
        b.mesh.offline = false;
        return result;
      }
      return null;
    };
    final m = await a.core.sendText(b.id, 'wait');
    await first.future;
    a.core.resendFor(b.id);
    blocked.complete();
    await waitFor(() => m.status == 'delivered', 2000);
    expect(sent, ['wait', 'wait']);
    expect(await a.core.db.pendingMessages(), isEmpty);
  });

  test(
    'failed manual send preserves pause even on a new direct link',
    () async {
      final m = await queued('on hold');
      await a.core.setRetryPaused(m.id, true);
      await a.core.retry(m.id);
      expect((await a.core.db.pendingMessages()).single['retryPaused'], isTrue);
      nearby(b);
      b.mesh.offline = false;
      a.core.resendFor(b.id);
      await pause(120);
      expect(m.waiting, isTrue);
      expect(sent, ['on hold', 'on hold']);
    },
  );

  test(
    'a broken direct route stops queued chunks and retains the original',
    () async {
      final m = await a.core.sendAttachment(
        b.id,
        file(Uint8List(250000), 'image/jpeg'),
        'image',
      );
      await waitFor(() => m.waiting);
      nearby(b);
      b.mesh.offline = false;
      int packets = 0;
      a.mesh.sendHook = (_) async {
        packets++;
        a.state.neighbors.clear();
        return null;
      };
      a.core.resendFor(b.id);
      await waitFor(() => packets > 0 && m.waiting);
      expect(packets, lessThanOrEqualTo(4));
      expect(await a.core.db.isQueued(m.id), isTrue);
      expect(await a.core.db.getBin('blobs', m.att!.attId!), hasLength(250000));
      a.mesh.sendHook = null;
      nearby(b);
      a.core.resendFor(b.id);
      await waitFor(() => m.status == 'delivered');
      expect(await a.core.db.pendingMessages(), isEmpty);
    },
  );
  for (final missing in [true, false]) {
    test(
      'an unavailable attachment does not starve later texts (missing=$missing)',
      () async {
        final original = Uint8List(20);
        final m = await a.core.sendAttachment(
          b.id,
          file(original, 'image/png'),
          'image',
        );
        await waitFor(() => m.waiting);
        final key = m.att!.attId!;
        if (missing) {
          await a.core.db.del('blobs', key);
        } else {
          await a.core.db.putBin('blobs', key, Uint8List(2));
        }
        final next = await queued('second');
        a.state.messages.clear();
        await a.core.recoverOutbox();
        final restored = a.state.outbox[m.id]!;
        final following = a.state.outbox[next.id]!;
        sent.clear();
        nearby(b);
        b.mesh.offline = false;
        a.core.resendFor(b.id);
        await waitFor(
          () =>
              restored.status == 'failed' ||
              restored.status == 'delivered' ||
              following.status == 'delivered',
        );
        await pause(120);
        expect(following.status, 'delivered');
        expect(sent, ['second']);
        expect(restored.status, 'failed');
        expect(restored['attachmentMissing'], isTrue);
        expect(await a.core.db.isQueued(m.id), isTrue);
        expect(b.state.msgs(a.id)!.any((item) => item.id == m.id), isFalse);
        await a.core.db.putBin('blobs', key, original);
        await a.core.retry(m.id);
        await waitFor(() => restored.status == 'delivered');
        expect(restored['attachmentMissing'], isNull);
        expect(await a.core.db.pendingMessages(), isEmpty);
      },
    );
  }
}
