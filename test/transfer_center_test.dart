import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ripplo/core/direct_document.dart' show documentChannel;
import 'package:ripplo/crypto/database_vault.dart';
import 'package:ripplo/data/app_database.dart';
import 'package:ripplo/ui/components/transfer_center.dart';
import 'package:ripplo/translations.dart' show setLocale, locale;
import 'core_msgs_test.dart' show user, nodes;
import 'support/pump_screen.dart';

HistoryRow document(int n) => {
  'id': 'doc$n', 'chatId': 'peer', 'ts': n, 'from': 'me',
  'att': {'kind': 'file', 'name': 'folder/Plan $n.PDF', 'size': 100, 'attId': 'blob$n'},
};

void main() {
  setUpAll(setUpGoldens);

  test('224 merged gallery is bounded across chats with equal sizes and dates', () {
    final files = <AttachmentInfo>[
      for (var i = 0; i < 5000; i++)
        (id: 'file$i', peer: 'peer${i % 250}', kind: 'file', name: 'sample',
          size: 1 + i % 11, ts: i % 23, transfer: 'done',
          incoming: true, repeated: false, blob: null),
    ];
    for (final mode in ['oldest', 'largest', 'newest']) {
      final window = AttachmentWindow(2048, largestFirst: mode == 'largest',
          oldestFirst: mode == 'oldest');
      for (final item in files) {
        window.add(item);
      }
      final sorted = files.toList()..sort((a, b) {
        final result = switch (mode) {
          'largest' => b.size.compareTo(a.size),
          'oldest' => a.ts.compareTo(b.ts),
          _ => b.ts.compareTo(a.ts),
        };
        return result == 0 ? a.id.compareTo(b.id) : result;
      });
      expect(window.ordered, orderedEquals(sorted.take(2048)));
    }
  });

  test('227 late conversations fill the merged batch and cursor without gaps', () async {
    final db = Db(MemoryRawStore(), Vault(List.filled(32, 9)));
    addTearDown(db.close);
    for (var n = 0; n < 100; n++) {
      await db.putMsg({...document(n), 'chatId': n < 50 ? 'first' : 'last'});
    }
    (int, String)? cursor;
    final ids = <String>[];
    for (var i = 0; i < 3; i++) {
      final batch = AttachmentWindow(48);
      for (final peer in ['first', 'last']) {
        final summary = await db.fileSummary(peer, current: () => true,
            hidden: (id) => false, limit: 0, after: cursor, merged: batch);
        expect(summary!.recent, isEmpty);
        expect(summary.count, 50);
      }
      final items = batch.ordered;
      ids.addAll(items.map((item) => item.id));
      cursor = (items.last.ts, items.last.id);
    }
    expect(ids, [for (var n = 99; n >= 0; n--) 'doc$n']);
  });

  test('223 size cursor preserves ties and skips hidden attachments', () async {
    final db = Db(MemoryRawStore(), Vault(List.filled(32, 4)));
    addTearDown(db.close);
    for (var i = 0; i < 53; i++) {
      await db.putMsg({...document(i),
        'att': {'kind': 'file', 'name': 'demo', 'size': 100 + i % 3}});
    }
    final found = <String>{};
    (int, String)? cursor;
    var previous = 1000;
    for (var n = 0; n < 6; n++) {
      final result = await db.fileSummary('peer', current: () => true,
          hidden: (id) => id == 'doc3', limit: 10, after: cursor, largestFirst: true);
      for (final item in result!.recent) {
        expect(item.size, lessThanOrEqualTo(previous));
        expect(found.add(item.id), isTrue);
        previous = item.size;
        cursor = (item.size, item.id);
      }
    }
    expect(found.length, 52);
    expect(found.contains('doc3'), isFalse);
  });

  test('222 comparison visits filtered pages without retaining filenames', () async {
    final db = Db(MemoryRawStore(), Vault(List.filled(32, 6)));
    addTearDown(db.close);
    for (var i = 0; i < 145; i++) {
      await db.putMsg(document(i));
    }
    final seen = <String>{};
    final summary = await db.fileSummary('peer', current: () => true,
        hidden: (id) => id == 'doc102', limit: 0, since: 32, query: 'pdf',
        visit: (item) async { expect(seen.add(item.id), isTrue); });
    expect(summary!.recent, isEmpty);
    expect(seen.length, 112);
    expect(seen, isNot(contains('doc102')));
    var count = 0;
    expect(await db.fileSummary('peer', current: () => count < 4,
        hidden: (_) => false, limit: 0, visit: (_) async { count++; }), isNull);
    expect(count, 4);
  });

  test('220 encrypted catalog pages, ties, updates, deletion and filters', () async {
    final raw = MemoryRawStore();
    final vault = Vault(List.filled(32, 7));
    final db = Db(raw, vault);
    addTearDown(db.close);
    for (var i = 0; i < 80; i++) {
      await db.putMsg({...document(i), 'ts': i ~/ 2, 'status': i.isEven ? 'delivered' : 'failed'});
    }
    for (final oldest in [false, true]) {
      for (final limit in [24, 23]) {
        final ids = <String>{};
        (int, String)? cursor;
        for (var i = 0; i < 4; i++) {
          final result = (await db.fileSummary('peer', current: () => true,
              hidden: (_) => false, after: cursor, limit: limit, oldestFirst: oldest))!;
          expect(result.matches, 80 - i * limit);
          for (final f in result.recent) {
            expect(ids.add(f.id), isTrue);
          }
          final last = result.recent.last;
          cursor = (last.ts, last.id);
        }
        expect(ids, {for (var i = 0; i < 80; i++) 'doc$i'});
        expect(ids.first, oldest ? 'doc0' : 'doc78');
      }
    }
    expect(await db.get('kv', 'fileRefs220/peer'), hasLength(80));
    final revision = db.catalogRevision;
    await db.delMsg('doc78');
    expect(db.catalogRevision, greaterThan(revision));
    await db.putMsg({...document(81), 'status': 'delivered'});
    final newer = (await db.fileSummary('peer', current: () => true,
        hidden: (_) => false, since: 37, transfer: 'done'))!;
    expect(newer.recent.map((f) => f.id), ['doc81', 'doc76', 'doc74']);
    final big = (await db.fileSummary('peer', current: () => true,
        hidden: (_) => false, minBytes: 101))!;
    expect(big.matches, 0);
  });

  test('220 legacy XFTP markers recover once and detach on restore', () async {
    final db = Db(MemoryRawStore(), Vault(List.filled(32, 8)));
    addTearDown(db.close);
    final file = {...document(1), 'deliveryRoute': 'xftp', 'status': 'xftpSending',
      'xfFile': 5, 'xfItem': 8, 'xfLane': 7};
    await db.putMsg(file);
    await db.del('transfers', 'xf219/doc1');
    await db.migrateFileChecks(['peer'], restored: false);
    await db.migrateFileChecks(['peer'], restored: false);
    expect((await db.fileChecks(reset: false)).single['xfFile'], 5);
    await db.del('transfers', 'xf219/doc1');
    await db.migrateFileChecks(['peer'], restored: true);
    expect(await db.fileChecks(reset: false), isEmpty);
    final saved = await db.get('messages', 'doc1') as Map;
    expect(saved['xfDetached'], true);
    expect(saved['xfLane'], isNull);
    expect(saved['att'], file['att']);
  });
  test('219 encrypted inventory filters recalled, hidden and missing items', () async {
    final db = Db(MemoryRawStore(), Vault(List.filled(32, 4)));
    addTearDown(db.close);
    for (var n = 0; n < 135; n++) {
      await db.putMsg({...document(n), if (n == 133) 'unsent': true,
         if (n == 132) 'attachmentMissing': true});
    }
    await db.putMsg({...document(135), 'att': document(0)['att']});
    final summary = (await db.fileSummary('peer', current: () => true,
      hidden: (id) => id == 'doc134', limit: 3, query: 'pdf plan'))!;
    expect(summary.count, 133);
    expect(summary.bytes, 13200);
    expect(summary.repeated, 1);
    expect(summary.recent.map((f) => f.ts), [135, 131, 130]);
    expect(summary.recent.first.name, 'Plan 0.PDF');
    expect(await db.fileSummary('peer', current: () => false, hidden: (_) => false), isNull);
  });

  test('227 XFTP pending intent survives a restart but never a restore', () async {
    final raw = MemoryRawStore();
    final vault = Vault(List.filled(32, 3));
    final db = Db(raw, vault);
    final intent = {...document(1), 'deliveryRoute': 'xftp',
      'status': 'xftpSending', 'xfLane': 7, 'xfIntent': 'a' * 64, 'xfBefore': 411};
    await db.putMsg(intent);
    await db.close();
    final reopened = Db(raw, vault);
    addTearDown(reopened.close);
    final recovered = (await reopened.fileChecks(reset: false)).single;
    expect(recovered['xfIntent'], intent['xfIntent']);
    expect(recovered['xfBefore'], 411);
    expect(recovered['xfFile'], isNull);
    expect(await reopened.isQueued('doc1'), isFalse);
    expect(await reopened.fileChecks(reset: true), isEmpty);
    final detached = await reopened.get('messages', 'doc1') as Map;
    expect(detached['xfDetached'], isTrue);
    expect(detached['xfIntent'], isNull);
    expect(detached['xfBefore'], isNull);
    expect(detached['xfLane'], isNull);
    expect(detached['attachmentMissing'], isTrue);
    expect(await reopened.fileChecks(reset: false), isEmpty);
  });

  test('219 XFTP recovery index drops finished and restored transfer references', () async {
    final raw = MemoryRawStore();
    final vault = Vault(List.filled(32, 3));
    final db = Db(raw, vault);
    final file = {...document(1), 'deliveryRoute': 'xftp', 'status': 'xftpSending',
      'xfFile': 5, 'xfItem': 8, 'xfLane': 7};
    await db.putMsg(file);
    expect(await db.isQueued('doc1'), isFalse);
    await db.close();
    final reopened = Db(raw, vault);
    addTearDown(reopened.close);
    expect((await reopened.fileChecks(reset: false)).single['id'], 'doc1');
    await reopened.putMsg({...file, 'status': 'xftpSent'});
    expect(await reopened.fileChecks(reset: false), isEmpty);
    await reopened.putMsg(file);
    expect(await reopened.fileChecks(reset: true), isEmpty);
    final detached = await reopened.get('messages', 'doc1') as Map;
    expect(detached['xfDetached'], isTrue);
    expect(detached['xfLane'], isNull);
    expect(detached['xfFile'], isNull);
    expect(detached['xfItem'], isNull);
    expect(detached['att'], file['att']);
    expect(await reopened.fileChecks(reset: false), isEmpty);
    await reopened.putMsg(file);
    await reopened.delMsg('doc1');
    expect(await reopened.keysByPrefix('transfers', 'xf219'), isEmpty);
  });

  testWidgets('228 local copy removal requires separate confirmation and can be cancelled', (tester) async {
    nodes.clear();
    final previous = locale.value;
    setLocale('ro');
    addTearDown(() => setLocale(previous));
    final phone = (await tester.runAsync(() => user('Ada')))!;
    final core = phone.core;
    final bridge = tester.binding.defaultBinaryMessenger;
    bridge.setMockMethodCallHandler(documentChannel, (call) async => null);
    addTearDown(() => bridge.setMockMethodCallHandler(documentChannel, null));
    try {
      final s = phone.state;
      s.insecureStorage = false;
      s.data['devCrypto'] = false;
      s.chats = [{'id': 'peer', 'name': 'Ana'}];
      await tester.runAsync(() async {
        for (final n in [1, 2]) {
          await core.db.putMsg({...document(n), 'status': 'delivered'});
          await core.db.putBin('blobs', 'blob$n', Uint8List(100));
        }
      });
      await pumpScreen(tester, TransferCenter(core), theme: Brightness.dark);
      Future<void> tap(String label) async {
        final action = find.text(label);
        await tester.ensureVisible(action);
        await tester.tap(action);
        for (var i = 0; i < 12; i++) {
          await tester.pump(const Duration(milliseconds: 50));
        }
      }
      const confirm = 'Confirmă ștergerea copiilor locale';
      await tap('Analizează');
      await tap('Compară toate rezultatele');
      await tap('Selectează copiile vizibile');
      expect(find.text(confirm), findsNothing);
      await tap('Verifică spațiul recuperabil');
      expect(find.textContaining('100 B de conținut'), findsOneWidget);
      await tap('Anulează');
      expect(find.text(confirm), findsNothing);
      expect(await core.db.has('blobs', 'blob2'), isTrue);
      await tap('Verifică spațiul recuperabil');
      await tap(confirm);
      expect(await core.db.has('blobs', 'blob1'), isTrue);
      expect(await core.db.has('blobs', 'blob2'), isFalse);
      expect(await core.db.hasMsg('doc2'), isTrue);
      expect(find.textContaining('Copii eliminate'), findsOneWidget);
      expect(find.text('Plan 1.PDF'), findsOneWidget);
      expect(find.text('Plan 2.PDF'), findsNothing);
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.runAsync(core.close);
      nodes.clear();
    }
  });

  testWidgets('221 explicit comparison finds equal private files across pages', (tester) async {
    nodes.clear();
    final previous = locale.value;
    setLocale('ro');
    addTearDown(() => setLocale(previous));
    final phone = (await tester.runAsync(() => user('Ada')))!;
    final core = phone.core;
    final bridge = tester.binding.defaultBinaryMessenger;
    var reads = 0;
    bridge.setMockMethodCallHandler(documentChannel, (call) async {
      if (call.method != 'xftpDigest') return null;
      reads++;
      return Uint8List(32);
    });
    addTearDown(() => bridge.setMockMethodCallHandler(documentChannel, null));
    try {
      final s = phone.state;
      s.insecureStorage = false;
      s.data['devCrypto'] = false;
      s.chats = [{'id': 'peer', 'name': 'Ana'}];
      await tester.runAsync(() async {
        for (var n = 0; n < 26; n++) {
          await core.db.putMsg({...document(n),
            'localFile': 'local$n', 'localKey': 'AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=',
            'att': {'kind': 'file', 'name': 'Plan $n.PDF',
              'size': n == 0 || n == 25 ? 32000000 : n + 100}});
        }
      });
      await pumpScreen(tester, TransferCenter(core), theme: Brightness.dark);
      Future<void> tap(String label) async {
        final action = find.text(label);
        await tester.ensureVisible(action);
        await tester.tap(action);
        for (var i = 0; i < 12; i++) {
          await tester.pump(const Duration(milliseconds: 50));
        }
      }
      await tap('Analizează');
      expect(reads, 0);
      await tap('Compară toate rezultatele');
      expect(reads, 2);
      expect(find.textContaining('Conținut identic'), findsWidgets);
      s.chats.first['vaultHidden'] = true;
      await tester.pump();
      await tester.pump();
      expect(find.textContaining('Conținut identic'), findsNothing);
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.runAsync(core.close);
      nodes.clear();
    }
  });

  testWidgets('219 gallery hides a conversation immediately after privacy change', (tester) async {
    nodes.clear();
    final previous = locale.value;
    setLocale('ro');
    addTearDown(() => setLocale(previous));
    final phone = (await tester.runAsync(() => user('Ada')))!;
    final core = phone.core;
    final bridge = tester.binding.defaultBinaryMessenger;
    bridge.setMockMethodCallHandler(documentChannel, (call) async =>
        call.method == 'appTraffic' ? [1024, 2048] : null);
    addTearDown(() => bridge.setMockMethodCallHandler(documentChannel, null));
    try {
      final s = phone.state;
      s.insecureStorage = false;
      s.data['devCrypto'] = false;
      s.chats = [{'id': 'peer', 'name': 'Ana'}];
      await tester.runAsync(() => core.db.putMsg(document(3)));
      await pumpScreen(tester, TransferCenter(core), theme: Brightness.dark);
      expect(find.text('Analizează'), findsOneWidget);
      await tester.ensureVisible(find.text('Analizează'));
      await tester.tap(find.text('Analizează'));
      for (var n = 0; n < 6; n++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
      expect(find.textContaining('Trafic total'), findsOneWidget);
      expect(find.text('Plan 3.PDF'), findsOneWidget);
      s.chats.first['vaultHidden'] = true;
      await tester.pump();
      await tester.pump();
      expect(find.text('Plan 3.PDF'), findsNothing);
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.runAsync(core.close);
      nodes.clear();
    }
  });
}
