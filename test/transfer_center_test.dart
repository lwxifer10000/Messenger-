import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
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

  test('219 XFTP recovery index drops finished and restored transfer references', () async {
    final raw = MemoryRawStore();
    final vault = Vault(List.filled(32, 3));
    final db = Db(raw, vault);
    final file = {...document(1), 'deliveryRoute': 'xftp', 'status': 'xftpSending'};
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
    expect(await reopened.fileChecks(reset: false), isEmpty);
    await reopened.putMsg(file);
    await reopened.delMsg('doc1');
    expect(await reopened.keysByPrefix('transfers', 'xf219'), isEmpty);
  });

  testWidgets('219 gallery hides a conversation immediately after privacy change', (tester) async {
    nodes.clear();
    final previous = locale.value;
    setLocale('ro');
    addTearDown(() => setLocale(previous));
    final phone = (await tester.runAsync(() => user('Ada')))!;
    final core = phone.core;
    try {
      final s = phone.state;
      s.insecureStorage = false;
      s.data['devCrypto'] = false;
      s.chats = [{'id': 'peer', 'name': 'Ana'}];
      await tester.runAsync(() => core.db.putMsg(document(3)));
      await pumpScreen(tester, TransferCenter(core), theme: Brightness.dark);
      expect(find.text('Analizează'), findsOneWidget);
      await tester.tap(find.text('Analizează'));
      for (var n = 0; n < 6; n++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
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
