import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show JSONMethodCodec, MethodChannel;
import 'package:ripplo/mesh/native_mesh_bridge.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ripplo/crypto/database_vault.dart';
import 'package:ripplo/data/app_database.dart';

class _MeasuredVault extends Vault {
  _MeasuredVault() : super(List.filled(32, 7));
  int active = 0, peak = 0, rss = 0, calls = 0;
  @override
  Future<Uint8List> open(Uint8List sealed, Uint8List aad) async {
    active++;
    if (active > peak) peak = active;
    if (++calls % 100 == 0) {
      final current = ProcessInfo.currentRss;
      if (current > rss) rss = current;
    }
    try {
      return await super.open(sealed, aad);
    } finally {
      active--;
    }
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('223 gallery bounds results and prunes stale references across 10k files', () async {
    final db = Db(MemoryRawStore(), Vault(List.filled(32, 7)));
    addTearDown(db.close);
    for (var i = 0; i < 10000; i++) {
      await db.putMsg({
        'id': 'doc$i', 'chatId': 'bulk', 'from': 'peer', 'ts': i,
        'att': {'kind': 'file', 'size': i + 1, 'name': 'file$i'},
      });
    }
    Future<FileSummary?> scan() => db.fileSummary('bulk', current: () => true,
        hidden: (id) => id == 'doc0', limit: 24, largestFirst: true);
    final first = (await scan())!;
    expect(first.matches, 9999);
    expect(first.recent, hasLength(24));
    expect(first.recent.first.size, 10000);
    await db.delMsg('doc9999');
    final next = (await scan())!;
    expect(next.matches, 9998);
    expect(next.recent.first.size, 9999);
    final refs = await db.get('kv', 'fileRefs220/bulk');
    expect(refs, hasLength(9999));
    expect(refs, contains('doc0'));
    expect(refs, isNot(contains('doc9999')));
  }, timeout: const Timeout(Duration(minutes: 3)));

  test(
    'large paged bridge history applies backpressure across encrypted pages',
    () async {
      const channel = MethodChannel('ripplo/history-stress', JSONMethodCodec());
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      final vault = _MeasuredVault();
      final db = Db(NativeRawStore(MeshBridge(channel: channel)), vault);
      const count = 500000;
      var served = 0;
      var calls = 0;
      String? cursor;
      addTearDown(() async {
        messenger.setMockMethodCallHandler(channel, null);
        await db.close();
      });
      messenger.setMockMethodCallHandler(channel, (call) async {
        expect(call.method, 'dbByIdx');
        final args = call.arguments as Map;
        expect(args['paged'], true);
        expect(args['after'], cursor);
        expect(args['idx'], 'test');
        expect(vault.active, 0);
        expect(vault.calls, served);
        calls++;
        final rows = <Map<String, String>>[];
        while (rows.length < 128 && served < count) {
          final i = count - 1 - served++;
          final id = 'm${i.toString().padLeft(6, '0')}';
          final sealed = await vault.seal(
            utf8.encode(jsonEncode({'id': id, 'chatId': 'test', 'ts': i ~/ 3})),
            utf8.encode('messages/$id'),
          );
          rows.add({'key': id, 'value': base64.encode(sealed)});
        }
        cursor = served < count ? served.toString().padLeft(43, '0') : null;
        return {'rows': rows, 'next': ?cursor};
      });
      final messages = await db.msgs('test');
      expect(messages, hasLength(count));
      expect(calls, (count + 127) ~/ 128);
      expect(vault.peak, lessThanOrEqualTo(128));
      for (var i = 0; i < count; i++) {
        if (messages[i]['id'] != 'm${i.toString().padLeft(6, '0')}') {
          fail('missing, duplicated or incorrectly ordered row at $i');
        }
      }
      debugPrint('paged rows=$served requests=$calls peak=${vault.peak}');
    },
    timeout: const Timeout(Duration(minutes: 8)),
  );

  test(
    'large encrypted history keeps tie order and bounded decryption',
    () async {
      final vault = _MeasuredVault();
      final db = Db(MemoryRawStore(), vault);
      const count = 100000;
      for (var i = 0; i < count; i++) {
        await db.putMsg({
          'id': 'm$i',
          'chatId': 'test',
          'from': 'peer',
          'text': 'hello $i',
          'ts': (count - i - 1) ~/ 2,
        });
      }
      final start = ProcessInfo.currentRss;
      final timer = Stopwatch()..start();
      final rows = await db.msgs('test');
      timer.stop();
      debugPrint(
        'rows=$count peak=${vault.peak} rss_delta=${vault.rss - start} elapsed_ms=${timer.elapsedMilliseconds}',
      );
      expect(rows.length, count);
      for (int i = 0; i < count; i++) {
        if (rows[i]['id'] != 'm${count - 2 - (i ~/ 2) * 2 + i % 2}') {
          fail('order at $i');
        }
      }
      expect(vault.peak, lessThanOrEqualTo(128));
      await db.close();
    },
    timeout: const Timeout(Duration(minutes: 8)),
  );
}
