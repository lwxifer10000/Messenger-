import 'dart:io';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:ripplo/data/app_database.dart';
import 'package:ripplo/crypto/database_vault.dart';

import '../test/core_msgs_test.dart' hide main;
import '../test/simplex_test.dart' show Mailbox, pair, path;

// With a larger MESSENGER_SOAK_SECONDS this runs unattended against synthetic
// mailboxes. Neither test sends data outside this process.
void main() {
  final seconds = int.parse(
    Platform.environment['MESSENGER_SOAK_SECONDS'] ?? '12',
  );
  if (seconds < 12 || seconds > 600) {
    throw ArgumentError('MESSENGER_SOAK_SECONDS must be between 12 and 600');
  }
  test(
    'repeat interruptions, resumptions, handovers and message delivery',
    () async {
      nodes.clear();
      final x = Mailbox(), y = Mailbox();
      x.other = y;
      y.other = x;
      final (a, b) = await pair(x, y);
      a.mesh.offline = b.mesh.offline = true;
      for (final (u, other) in [(a, b), (b, a)]) {
        u.mesh.emit('neighbor', {'node': other.mesh.node, 'up': false});
      }
      await waitFor(
        () => a.state.neighbors.isEmpty && b.state.neighbors.isEmpty,
      );
      final timer = Stopwatch()..start();
      var n = 0, totalDeliveryMs = 0, maxDeliveryMs = 0;
      do {
        final (u, v) = n.isEven ? (a, b) : (b, a);
        final gen = 4 * n + 3;
        path(u, 'none', gen);
        await waitFor(() => !u.core.mobile.available(v.id));
        final msg = await u.core.sendText(v.id, 'cycle $n');
        expect(msg.status, isNot('delivered'));
        final delivery = Stopwatch()..start();
        path(u, n % 4 < 2 ? 'mobile' : 'wifi', gen + 1);
        path(v, n % 4 < 2 ? 'wifi' : 'mobile', gen + 1);
        await waitFor(
          () => u.core.mobile.available(v.id) && v.core.mobile.available(u.id),
          5000,
        );
        await waitFor(() => msg.status == 'delivered', 7500);
        final elapsed = delivery.elapsedMilliseconds;
        totalDeliveryMs += elapsed;
        maxDeliveryMs = max(maxDeliveryMs, elapsed);
        expect(await u.core.db.isQueued(msg.id), false);
        expect(
          v.state.msgs(u.id)!.where((r) => r.id == '${u.id}.${msg.id}'),
          hasLength(1),
        );
        n++;
      } while (timer.elapsed.inSeconds < seconds || n < 1000);
      expect(a.state.outbox, isEmpty);
      expect(b.state.outbox, isEmpty);
      // ignore: avoid_print
      print(
        'handover cycles=$n elapsed_ms=${timer.elapsedMilliseconds} queued=0 '
        'synthetic_delivery_mean_ms=${(totalDeliveryMs / n).round()} '
        'synthetic_delivery_max_ms=$maxDeliveryMs',
      );
    },
    timeout: Timeout(Duration(seconds: seconds + 600)),
  );

  test(
    '20k encrypted messages with deterministic seeks, concurrent changes and restarts',
    () async {
      final raw = MemoryRawStore();
      final vault = Vault(List.filled(32, 23));
      var db = Db(raw, vault);
      final random = Random(6704);
      for (var i = 0; i < 20000; i++) {
        await db.putMsg({
          'chatId': 'chat',
          'id': 'm$i',
          'ts': i ~/ 2,
          'text': 'content $i',
        });
      }
      final timer = Stopwatch()..start();
      var index = await db.history('chat');
      final last = await index.read();
      expect(last.ids.last, 'm19999');
      final initial = timer.elapsedMilliseconds;
      var maxRows = 0;
      for (var i = 0; i < 120; i++) {
        if (i == 60) {
          index.close();
          await db.close();
          db = Db(raw, vault);
          index = await db.history('chat');
        }
        final target = 'm${random.nextInt(19500)}';
        final page = await index.read(around: target);
        expect(page.ids, contains(target));
        expect(page.rows, hasLength(HistoryCursor.size));
        maxRows = max(maxRows, page.rows.length);
        expect(page.ids.length, page.rows.length);
        if (i % 10 == 0) {
          await db.delMsg('m${19500 + i}');
          expect(index.contains('m${19500 + i}'), false);
        }
      }
      expect(index.length, 19988);
      index.close();
      expect(index.length, 0);
      await db.close();
      // ignore: avoid_print
      print(
        'window rows=20000 first_ms=$initial seeks=120 max_rows=$maxRows total_ms=${timer.elapsedMilliseconds}',
      );
    },
    timeout: const Timeout(Duration(minutes: 3)),
  );
}
