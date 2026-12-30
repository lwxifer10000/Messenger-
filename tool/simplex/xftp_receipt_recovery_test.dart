// Exercise two real Messenger cores with a synthetic SMP mailbox. Start at
// the post-verification crash boundary, without any real attachment or relay.
import 'dart:async';
import 'package:ripplo/core/messenger_core.dart' show XftpInvitationChecks, XftpTransfers;
import 'package:ripplo/crypto/database_vault.dart' show Vault;
import 'package:ripplo/data/app_database.dart' show Db, MemoryRawStore;
import 'package:ripplo/simplex/chat.dart' show SxException;
import 'package:flutter_test/flutter_test.dart';
import '../../test/core_msgs_test.dart' hide main;
import '../../test/simplex_test.dart' show Mailbox, pair, path;

class _Files extends Mailbox {
  @override
  bool get filesReady => true;
}

void main() {
  test('226 stale XFTP invitation after a lost reply only retries status', () async {
    final checks = XftpInvitationChecks();
    final row = <String, Object?>{};
    var submissions = 0;
    Future<void> start() => XftpTransfers.trackDownload(
      row, persist: () async {},
      submit: () async {
        submissions++;
        throw TimeoutException('lost reply');
      },
    );
    expect(checks.retrySeconds(row, 'rcvInvitation'), isNull);
    await expectLater(start(), throwsA(isA<TimeoutException>()));
    expect(checks.retrySeconds(row, 'rcvInvitation'), 2);
    await start();
    expect(checks.retrySeconds(row, 'rcvInvitation'), 4);
    expect(checks.retrySeconds(row, 'rcvAccepted'), isNull);
    expect(checks.retrySeconds(row, 'rcvTransfer'), isNull);
    expect(checks.retrySeconds(row, 'rcvComplete'), isNull);
    expect(row, {'xfDownloading': true});
    expect(submissions, 1);
  });

  test('226 XFTP stale invitation checks are bounded and isolated by row', () {
    final checks = XftpInvitationChecks();
    final row = <String, Object?>{'xfDownloading': true};
    final other = Map<String, Object?>.of(row);
    expect(checks.retrySeconds(row, 'rcvInvitation'), 2);
    expect(checks.retrySeconds(other, 'rcvInvitation'), 2);
    expect(checks.retrySeconds(row, 'rcvInvitation'), 4);
    expect(checks.retrySeconds(row, 'rcvInvitation'), 8);
    expect(checks.retrySeconds(row, 'rcvInvitation'), isNull);
    expect(checks.retrySeconds(row, 'rcvInvitation'), isNull);
    row.remove('xfDownloading');
    expect(checks.retrySeconds(row, 'rcvInvitation'), isNull);
    row['xfDownloading'] = true;
    expect(checks.retrySeconds(row, 'rcvInvitation'), 2);
    expect(checks.retrySeconds(other, 'rcvError'), isNull);
    for (final flag in ['xfSaved', 'xfDetached', 'unsent']) {
      expect(checks.retrySeconds({...row, flag: true}, 'rcvInvitation'), isNull);
    }
  });

  test('225 acceptance survives a lost SDK reply without a second submission', () async {
    final raw = MemoryRawStore(), vault = Vault(List.filled(32, 7));
    final db = Db(raw, vault);
    final row = <String, Object?>{
      'id': 'peer.${'d' * 32}', 'chatId': 'peer', 'from': 'peer', 'ts': 1,
      'status': 'received', 'deliveryRoute': 'xftp', 'xfFailed': true,
      'xfLane': 3, 'xfItem': 4, 'xfFile': 5,
      'att': {'kind': 'file', 'size': 7, 'name': 'file.dat'},
    };
    var attempts = 0;
    Future<void> start() => XftpTransfers.trackDownload(
      row, persist: () => db.putMsg(row),
      submit: () async {
        attempts++;
        final saved = (await db.fileChecks(reset: false)).single;
        expect(saved['xfDownloading'], isTrue);
        expect(saved['xfFailed'], isNull);
        expect(saved['xfSaved'], isNull);
        throw TimeoutException('lost reply');
      },
    );
    await expectLater(start(), throwsA(isA<TimeoutException>()));
    await start();
    expect(attempts, 1);
    await db.close();
    final reopened = Db(raw, vault);
    addTearDown(reopened.close);
    final pending = (await reopened.fileChecks(reset: false)).single;
    expect(pending['id'], row['id']);
    expect(pending['xfDownloading'], isTrue);
    expect(pending['xfReceiptPending'], isNull);
  });

  test('225 a failed marker write keeps retry available and never submits', () async {
    final row = <String, Object?>{'xfFailed': true};
    var submitted = false;
    await expectLater(XftpTransfers.trackDownload(
      row,
      persist: () async { throw StateError('disk full'); },
      submit: () async { submitted = true; },
    ), throwsStateError);
    expect(submitted, isFalse);
    expect(row, {'xfFailed': true});
  });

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
    final failedId = '${a.id}.${'e' * 32}';
    await b.core.db.putMsg({
      'id': failedId, 'chatId': a.id, 'from': a.id,
      'ts': DateTime.now().millisecondsSinceEpoch,
      'status': 'received', 'deliveryRoute': 'xftp',
      'xfLane': 3, 'xfItem': 6, 'xfFile': 7, 'xfFailed': true,
      'att': {'kind': 'file', 'size': 7, 'name': 'retry.dat'},
    });
    final cursor = await b.core.db.history(a.id);
    addTearDown(cursor.close);
    await b.core.showHistory(cursor, current: () => true);
    final message = b.state.msgs(a.id)!.singleWhere((m) => m.id == id);
    final transfers = b.core.xftp;
    final failed = b.state.msgs(a.id)!.singleWhere((m) => m.id == failedId);
    await expectLater(transfers.open(failed), throwsA(isA<SxException>()));
    expect(failed['xfFailed'], isTrue);
    expect(failed['xfDownloading'], isNull);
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
