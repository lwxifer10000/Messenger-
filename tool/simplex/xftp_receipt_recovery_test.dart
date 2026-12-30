// Exercise two real Messenger cores with a synthetic SMP mailbox. Start at
// the post-verification crash boundary, without any real attachment or relay.
import 'package:flutter_test/flutter_test.dart';
import '../../test/core_msgs_test.dart' hide main;
import '../../test/simplex_test.dart' show Mailbox, pair, path;

class _Files extends Mailbox {
  @override
  bool get filesReady => true;
}

void main() {
  test('224 offline taps retain one pending download and its recovery marker', () async {
    nodes.clear();
    final x = _Files(), y = _Files();
    x.other = y;
    y.other = x;
    final (a, b) = await pair(x, y);
    path(b, 'none', 2);
    await waitFor(() => b.core.mobile.offline);
    final file = 'd' * 32;
    final id = '${a.id}.$file';
    await b.core.db.putMsg({
      'id': id, 'chatId': a.id, 'from': a.id,
      'ts': DateTime.now().millisecondsSinceEpoch,
      'status': 'received', 'deliveryRoute': 'xftp',
      'xfLane': 3, 'xfItem': 4, 'xfFile': 5, 'xfDownloading': true,
      'att': {'kind': 'file', 'size': 7, 'name': 'file.dat'},
    });
    final cursor = await b.core.db.history(a.id);
    addTearDown(cursor.close);
    await b.core.showHistory(cursor, current: () => true);
    final message = b.state.msgs(a.id)!.singleWhere((m) => m.id == id);
    final transfers = b.core.xftp;
    expect(transfers.waitingForNetwork(id), isTrue);
    for (var i = 0; i < 10; i++) {
      expect(await transfers.open(message), isFalse);
    }
    expect(message['xfDownloading'], isTrue);
    expect(message['xfFailed'], isNull);
    expect(transfers.pending.where((m) => m.id == id), hasLength(1));
    expect(transfers.waitingForNetwork(id), isTrue);
    final checks = await b.core.db.fileChecks(reset: false);
    expect(checks.where((row) => row['id'] == id), hasLength(1));
  });

  test(
    'history reload requeues a verified file receipt to the paired sender',
    () async {
      nodes.clear();
      final x = _Files(), y = _Files();
      x.other = y;
      y.other = x;
      final (a, b) = await pair(x, y);
      expect(b.core.xftp.available(a.id), true);
      final id = 'c' * 32;
      final received = '${a.id}.$id';
      final common = <String, Object?>{
        'ts': DateTime.now().millisecondsSinceEpoch,
        'deliveryRoute': 'xftp',
        'xfLane': 3,
        'att': {
          'kind': 'file',
          'size': 7,
          'name': 'file.dat',
          'mime': 'application/octet-stream',
        },
      };
      await a.core.db.putMsg({
        ...common,
        'id': id,
        'from': 'me',
        'chatId': b.id,
        'status': 'xftpSent',
        'delivered': 0,
        'undelivered': [b.id],
      });
      await b.core.db.putMsg({
        ...common,
        'id': received,
        'from': a.id,
        'chatId': a.id,
        'status': 'received',
        'xfSaved': true,
        'xfReceiptPending': true,
      });
      final cursor = await b.core.db.history(a.id);
      addTearDown(cursor.close);
      await b.core.showHistory(cursor, current: () => true);
      await waitFor(
        () =>
            b.state
                .msgs(a.id)!
                .singleWhere((m) => m.id == received)['xfReceiptPending'] ==
            null,
        10000,
      );
      for (int i = 0; i < 100; i++) {
        final row = await a.core.db.get('messages', id) as Map;
        if (row['status'] == 'delivered') break;
        await Future<void>.delayed(const Duration(milliseconds: 50));
      }
      expect(
        (await a.core.db.get('messages', id) as Map)['status'],
        'delivered',
      );
      expect(
        (await b.core.db.get('messages', received) as Map)['xfReceiptPending'],
        isNull,
      );
      await b.core.showHistory(cursor, current: () => true);
      expect(b.state.msgs(a.id)!.where((m) => m.id == received), hasLength(1));
    },
  );
}
