import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ripplo/crypto/database_vault.dart';
import 'package:ripplo/data/app_database.dart';
import 'package:ripplo/ui/views/calls_view.dart';
import 'package:ripplo/translations.dart';
import 'core_profile_test.dart' show nodes, user;
import 'support/pump_screen.dart';

HistoryRow entry(String peer, int i) => {
  'id': 'record$i',
  'chatId': peer,
  'from': 'system',
  'ts': 1700000000000 + i,
  'text': 'stored',
  'status': 'received',
  'callRecord': {
    'dir': i.isOdd ? 'in' : 'out',
    'reason': i.isOdd ? 'missed' : 'ended',
    'ms': i.isOdd ? 0 : 65000,
    'video': i.isEven,
  },
};

void main() {
  test(
    'encrypted recent calls survive reopening, concurrent writes, deletion and repeats',
    () async {
      final raw = MemoryRawStore();
      Db open() => Db(raw, Vault(List.filled(32, 7)));
      final db = open();
      await Future.wait([
        for (var i = 0; i < 12; i++) db.putMsg(entry('peer', i)),
      ]);
      await db.putMsg(entry('peer', 1));
      await db.putMsg({...entry('peer', 13), 'from': 'peer'});
      await db.putMsg(entry('peer', 14)..remove('callRecord'));
      final next = open();
      final rows = await next.recentCalls();
      expect(rows.length, 12);
      expect(rows.first['id'], 'record11');
      expect(rows.last['id'], 'record0');
      await next.delMsg('record0');
      expect((await open().recentCalls()).length, 11);
      expect(await next.hasMsg('record14'), true);
    },
  );

  for (final brightness in Brightness.values) {
    testWidgets(
      'call filters, open chat and remove visible history $brightness',
      (tester) async {
        nodes.clear();
        final a = await user('Ana'), b = await user('Dan');
        addTearDown(a.core.close);
        addTearDown(b.core.close);
        await a.core.addContactFromLink(b.link);
        final db = a.core.db;
        await db.putMsg(entry(b.id, 1));
        await db.putMsg(entry(b.id, 2));
        String? opened;
        await pumpScreen(
          tester,
          CallsView(
            core: a.core,
            state: a.state,
            openChat: (id) => opened = id,
          ),
          theme: brightness,
        );
        await tester.pumpAndSettle();
        expect(find.text('Dan'), findsNWidgets(2));
        expect(find.textContaining('1:05'), findsOneWidget);
        await tester.tap(find.text(t('callsMissed')));
        await tester.pumpAndSettle();
        expect(find.text('Dan'), findsOneWidget);
        expect(find.textContaining(t('call_missed')), findsOneWidget);
        await tester.tap(find.text('Dan'));
        expect(opened, b.id);
        await tester.tap(find.text(t('galleryVideo')));
        await tester.pumpAndSettle();
        expect(find.textContaining('1:05'), findsOneWidget);
        await db.delMsg('record2');
        await tester.pumpAndSettle();
        expect(find.text(t('callsEmpty')), findsOneWidget);
        await tester.tap(find.text(t('callsAudio')));
        await tester.pumpAndSettle();
        expect(find.text('Dan'), findsOneWidget);
        await tester.pumpWidget(const SizedBox.shrink());
        await a.core.close();
        await b.core.close();
        // Let the already scheduled nearby-verification poll observe close.
        await tester.pump(const Duration(milliseconds: 35));
      },
    );
  }
}
