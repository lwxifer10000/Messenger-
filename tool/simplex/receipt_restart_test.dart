// Explicit loopback test. Recreate Messenger Core on the receiver while
// retaining its native SimpleX client and encrypted in-memory test store.
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:ripplo/core/messenger_core.dart';
import 'package:ripplo/simplex/chat.dart';
import '../../test/support/retired/native_simplex.dart';
import 'package:ripplo/util/byte_encoding.dart' show hex, random;

import '../../test/core_msgs_test.dart' show nodes, waitFor;
import '../../test/simplex_test.dart' show MailboxGateway, LocalEngine, pair, path;

class _Receiver extends LocalEngine {
  _Receiver(super.native, super.smp);

  bool block = false;
  int refused = 0;
  @override
  Future<int> send(int id, String text) async {
    if (block && text.startsWith('M1.')) {
      refused++;
      throw const SxException('sxRequestFailed');
    }
    return super.send(id, text);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  for (final restored in [false, true]) {
    test('SMP pending receipt on ${restored ? "restore" : "restart"}', () async {
      nodes.clear();
      final env = Platform.environment;
      final address = File(env['TEST_SMP_FILE']!).readAsStringSync().trim();
      if (!RegExp(r'^smp://[^@]+@127\.0\.0\.1:[0-9]+$').hasMatch(address)) {
        fail('Private loopback only');
      }
      final dir = await Directory.systemTemp.createTemp('receipt-restart');
      addTearDown(() => dir.delete(recursive: true));
      Future<NativeSimplex> open(String name) => NativeSimplex.open(
        '${dir.path}/$name',
        hex(random(32)),
        library: env['TEST_SIMPLEX_LIB']!,
      );
      final receiver = _Receiver(await open('b'), address);
      final (a, b) = await pair(
        LocalEngine(await open('a'), address),
        receiver,
      );
      for (final (u, peer) in [(a, b), (b, a)]) {
        u.mesh.offline = true;
        u.mesh.emit('neighbor', {'node': peer.mesh.node, 'up': false});
        u.core.timing['smpReceiptCheck'] = 60000;
      }
      await waitFor(
        () => a.state.neighbors.isEmpty && b.state.neighbors.isEmpty,
      );
      receiver.block = true;
      final m = await a.core.sendText(b.id, 'saved before closing');
      final key = 'smpReceipts/${b.id}/${a.id}/${m.id}';
      await waitFor(() => receiver.refused > 0);
      await b.core.queue;
      expect(await b.core.db.get('kv', key), true);
      expect(await b.core.db.hasMsg('${a.id}.${m.id}'), true);
      expect(m.status, isNot('delivered'));
      // Model the marker installed by Android's import transaction. The
      // native file picker, Keystore and Android process death aren't involved.
      if (restored) await b.core.db.put('kv', 'needsSessionReset', true);
      await b.core.close();
      receiver.block = false;
      var opens = 0;
      final after = Core(
        torGateway: MailboxGateway(),
        mesh: b.mesh,
        raw: b.core.raw,
        notifier: (_) {},
        mobileFactory: () async {
          opens++;
          return receiver;
        },
      );
      addTearDown(after.close);
      await after.init();
      path(b, 'mobile', 2);
      expect(after.me.id, b.id);
      expect(await after.db.hasMsg('${a.id}.${m.id}'), true);
      expect(after.chatOf(a.id)!.unread, greaterThan(0));
      if (restored) {
        expect(after.mobile.enabled, isFalse);
        expect(await after.db.get('kv', 'smpFallback/${b.id}'), isNull);
        expect(await after.db.get('kv', key), isNull);
        expect(opens, 0);
        expect(m.status, isNot('delivered'));
      } else {
        await waitFor(() => m.status == 'delivered');
        expect(m['readByPeer'], isNot(true));
        expect(m['deliveryRoute'], 'smp');
        expect(opens, 1);
        await waitFor(
          () => after.mobile.deliveryReport().contains('pendingReceipts=0 '),
        );
        expect(await after.db.get('kv', key), isNull);
        expect(a.state.outbox, isEmpty);
      }
    }, timeout: const Timeout(Duration(minutes: 1)));
  }
}
