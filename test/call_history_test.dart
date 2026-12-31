import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ripplo/crypto/database_vault.dart';
import 'package:ripplo/data/app_database.dart';
import 'package:ripplo/ui/views/calls_view.dart';
import 'package:ripplo/translations.dart';
import 'package:ripplo/core/messenger_core.dart';
import 'package:ripplo/core/call_diagnostics.dart';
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
  test('232 group quality aggregates independently per slot and resets timing on reconnection', () async {
    final stats = GroupCallDiagnostics()
      ..link(1, false)
      ..link(1, true)
      ..link(2, true)
      ..received(1, video: false, route: 'Wi-Fi', at: 100, sent: 20)
      ..received(2, video: false, route: 'Tor', at: 120, sent: 420)
      ..received(1, video: false, route: 'Wi-Fi', at: 155, sent: 60)
      ..received(1, video: false, route: 'Wi-Fi', at: 159, sent: 60)
      ..received(2, video: false, route: 'Tor', at: 185, sent: 460)
      ..received(2, video: true, route: 'Tor', at: 190, sent: 465)
      ..received(1, video: false, route: 'Tor', at: 192, sent: 120)
      ..roundTrip(40)
      ..roundTrip(100)
      ..roundTrip(0)
      ..link(2, false)
      ..link(2, false)
      ..link(2, true)
      ..received(2, video: false, route: 'Tor', at: 385, sent: 490)
      ..received(9, video: true, route: 'private', at: 140, sent: 35)
      ..drop(1)
      ..link(1, false);
    final report = stats.finish('ended');
    expect(report, {'rtt': 70, 'jitter': 20, 'audioPeers': 2, 'videoPeers': 1, 'groupDrops': 1});
    final raw = MemoryRawStore();
    Db open() => Db(raw, Vault(List.filled(32, 7)));
    final db = open();
    final record = entry('room', 2);
    (record['callRecord'] as Map)
      ..['group'] = true
      ..['quality'] = report;
    await db.putMsg(record);
    expect(String.fromCharCodes((await raw.all('messages')).single.$2),
        isNot(contains('audioPeers')));
    final reopened = open();
    final call = (await reopened.recentCalls()).single['callRecord'] as Map;
    expect(call['quality'], report);
    final details = callQualityDetails(call['quality']);
    expect(details, contains(t('callGroupAudioPeers', {'n': 2})));
    expect(details, contains(t('callGroupVideoPeers', {'n': 1})));
    expect(details, contains(t('callGroupDrops', {'n': 1})));
    expect(callQualityDetails({'audioPeers': 4, 'videoPeers': -1, 'groupDrops': 'secret'}), '');
    expect(GroupCallDiagnostics().finish('cancelled'), isNull);
    await reopened.delMsg('record2');
    expect(await open().recentCalls(), isEmpty);
  });

  test('quality stays with its encrypted row and only uses bounded fields', () async {
    final raw = MemoryRawStore();
    Db open() => Db(raw, Vault(List.filled(32, 7)));
    final db = open();
    final quality = CallDiagnostics()
      ..voice(rtt: 150, jitter: 10, loss: 0)
      ..voice(rtt: 250, jitter: 20, loss: 20)
      ..voice(rtt: 'private', jitter: -2, loss: 101)
      ..route('Tor · Onion Audio')
      ..update({'directRtc': true, 'reconnecting': true})
      ..update({'reconnecting': true, 'videoProblem': 'callTorVideoLost'})
      ..update({
        'reconnecting': false,
        'videoStats': {
          'width': 1080, 'height': 1920, 'fps': 58,
          'deviceLimited': true, 'id': 'private',
        },
      })
      ..update({'videoStats': {'width': 1280, 'height': 720, 'fps': 60}})
      ..update({'reconnecting': true, 'peer': 'private'})
      ..finish('lost', 'private', peer: true);
    expect(quality.snapshot(), {
      'rtt': 200, 'jitter': 15, 'loss': 10, 'peakLoss': 20, 'interruptions': 2,
      'tor': 1, 'webrtc': 1, 'torVideoLost': 1, 'power': 1,
      'height': 1080, 'fps': 58, 'cause': 1,
    });
    final record = entry('peer', 2);
    (record['callRecord'] as Map)['quality'] = quality.snapshot();
    await db.putMsg(record);
    final bytes = (await raw.all('messages')).single.$2;
    expect(String.fromCharCodes(bytes), isNot(contains('peakLoss')));
    final next = open();
    final restored = (await next.recentCalls()).single['callRecord'] as Map;
    expect(restored['quality'], quality.snapshot());
    final details = callQualityDetails(restored['quality']);
    expect(details, contains(t('callPeerLost')));
    expect(details, contains(t('callOnionInterrupted')));
    expect(details, contains(t('callPeakVideo', {'h': 1080, 'fps': 58})));
    expect(details, contains(t('callVoiceJitter', {'ms': 15})));
    expect(details, isNot(contains('private')));
    await next.delMsg('record2');
    expect(await open().recentCalls(), isEmpty);
    expect(await raw.all('messages'), isEmpty);
  });

  test('missed calls, invalid historical reports and unrelated errors stay empty', () {
    final diagnostics = CallDiagnostics()..finish('missed', 'ice');
    expect(diagnostics.snapshot(), isNull);
    expect(callQualityDetails(null), isEmpty);
    expect(callQualityDetails({'loss': 105, 'cause': 'private', 'rtt': -1}), isEmpty);
    diagnostics.finish('unreachable', 'ice');
    expect(callQualityDetails(diagnostics.snapshot()), t('callSetupLost'));
    diagnostics.finish('unreachable', 'sendFailed');
    expect(callQualityDetails(diagnostics.snapshot()), t('callInviteLost'));
  });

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
        final video = entry(b.id, 2);
        (video['callRecord'] as Map)['quality'] = {'jitter': 37};
        await db.putMsg(video);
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
        final jitter = t('callVoiceJitter', {'ms': 37});
        expect(find.textContaining(jitter), findsNothing);
        await tester.tap(find.textContaining('1:05'));
        await tester.pumpAndSettle();
        expect(find.textContaining(jitter), findsOneWidget);
        a.core.chatOf(b.id)!['vaultHidden'] = true;
        await tester.pumpAndSettle();
        expect(find.textContaining(jitter), findsNothing);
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
