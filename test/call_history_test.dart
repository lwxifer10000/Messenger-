import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ripplo/crypto/database_vault.dart';
import 'package:ripplo/data/app_database.dart';
import 'package:ripplo/ui/views/calls_view.dart';
import 'package:ripplo/translations.dart';
import 'package:ripplo/core/messenger_core.dart';
import 'package:ripplo/ui/ui_request_state.dart';
import 'package:ripplo/ui/shared_widgets.dart';
import 'package:ripplo/util/byte_encoding.dart' show b64, random;
import 'core_profile_test.dart' show nodes, user, PMesh, timing;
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

  test('limit bounds the index, not the original chat', () async {
    final db = Db(MemoryRawStore(), Vault(List.filled(32, 7)));
    for (var i = 0; i < 204; i++) {
      await db.putMsg(entry('peer', i));
    }
    final rows = await db.recentCalls();
    expect(rows.length, 200);
    expect(rows.first['id'], 'record203');
    expect(rows.last['id'], 'record4');
    final older = await db.recentCalls(historyPeers: ['peer'], limit: 400);
    expect(older.length, 204);
    expect(older.last['id'], 'record0');
    expect(older.map((r) => r['id']).toSet(), hasLength(204));
    expect(await db.hasMsg('record0'), isTrue);
    expect(await db.recentCalls(current: () => false), isEmpty);
    await db.close();
  });

  testWidgets(
    'a repeated offer logs one missed call, redial respects mic denial',
    (tester) async {
      nodes.clear();
      var prompts = 0;
      final core = Core(
        mesh: PMesh(),
        raw: MemoryRawStore(),
        notifier: (_) {},
        timing: {...timing, 'callHold': 30},
        audio: CoreAudio(
          supported: () => true,
          ensureMic: () async {
            prompts++;
            throw StateError('permission denied');
          },
          create: () async => throw StateError('unexpected audio capture'),
        ),
      );
      await core.init();
      await core.createProfile('Ana');
      final b = await user('Dan');
      await core.addContactFromLink(b.link);
      final offer = {
        'k': 'offer',
        'ts': DateTime.now().millisecondsSinceEpoch,
        'id': b64(random(8)),
        'key': b64(random(32)),
        'video': 1,
      };
      await core.calls.onSignal(b.id, offer);
      await core.calls.onSignal(b.id, {'k': 'end', 'id': offer['id']});
      await core.calls.onSignal(b.id, offer);
      await core.db.waitForMessage(core.state.msgs(b.id)!.last.id);
      final row = (await core.db.recentCalls()).single;
      expect(row['callRecord'], {
        'reason': 'missed',
        'dir': 'in',
        'ms': 0,
        'video': false,
      });
      await pumpScreen(
        tester,
        CallsView(
          core: core,
          state: core.state,
          openChat: (_) => fail('unexpected navigation'),
        ),
        theme: Brightness.dark,
      );
      await tester.pumpAndSettle();
      await tester.tap(
        find.byWidgetPredicate(
          (w) => w is RIconBtn && w.icon == LucideIcons.phone,
        ),
      );
      await tester.pump();
      expect(prompts, 1);
      expect(ui.toastText, t('err_call_mic'));
      expect(core.state.call, isNull);
      expect((await core.db.recentCalls()).length, 1);
      await tester.pumpWidget(const SizedBox.shrink());
      await core.close();
      await b.core.close();
      await tester.pump(const Duration(seconds: 4));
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
        a.core.chatOf(b.id)!['vaultHidden'] = true;
        await tester.pumpAndSettle();
        expect(find.text('Dan'), findsNothing);
        expect(find.textContaining('1:05'), findsNothing);
        a.core.chatOf(b.id)!.remove('vaultHidden');
        await tester.pumpAndSettle();
        expect(find.text('Dan'), findsNWidgets(2));
        expect(find.textContaining('1:05'), findsOneWidget);
        await tester.tap(find.byKey(const ValueKey('calls.filters')));
        await tester.pumpAndSettle();
        await tester.tap(find.text(t('callsMissed')));
        await tester.pumpAndSettle();
        expect(find.text('Dan'), findsOneWidget);
        expect(find.textContaining(t('call_missed')), findsOneWidget);
        await tester.tap(find.text('Dan'));
        await tester.pumpAndSettle();
        await tester.tap(find.text(t('chats')));
        await tester.pumpAndSettle();
        expect(opened, b.id);
        await tester.tap(find.byKey(const ValueKey('calls.filters')));
        await tester.pumpAndSettle();
        await tester.tap(find.text(t('galleryVideo')));
        await tester.pumpAndSettle();
        expect(find.textContaining('1:05'), findsOneWidget);
        await tester.tap(find.byWidgetPredicate(
          (w) => w is RIconBtn && w.icon == LucideIcons.phone,
        ));
        await tester.pumpAndSettle();
        expect(find.text(t('videoCall')), findsOneWidget);
        expect(find.text(t('audioCall')), findsOneWidget);
        await tester.tap(find.text(t('cancel')));
        await tester.pumpAndSettle();
        expect(a.state.call, isNull);
        await db.delMsg('record2');
        await tester.pumpAndSettle();
        expect(find.text(t('callNoMatch')), findsOneWidget);
        await tester.tap(find.byKey(const ValueKey('calls.filters')));
        await tester.pumpAndSettle();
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
