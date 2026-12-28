import 'dart:ui' as platform show AppLifecycleState;
import 'package:ripplo/ui/components/message_receipt.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ripplo/core/app_state.dart';
import 'package:ripplo/core/messenger_core.dart';
import 'package:ripplo/translations.dart';
import 'package:ripplo/ui/shared_widgets.dart';
import 'package:ripplo/ui/views/conversation_view.dart';
import 'core_msgs_test.dart' show FakeMesh, nodes;
import 'support/fixtures.dart';
import 'support/pump_screen.dart';

class _Local extends Core {
  _Local(RipploState state) : super(mesh: FakeMesh(), state: state);
  CallAccess? access;
  String? called;
  String? videoPeer;
  @override
  Future<void> startVideoCall(String id) async {
    videoPeer = id;
  }

  @override
  CallAccess? callAccess(String id) => access;
  @override
  Future<void> startCall(String id) async {
    called = id;
  }
}

void main() {
  setUpAll(setUpGoldens);
  final calls = <MethodCall>[];
  late _Local core;
  late Contact peer;
  late Msg pending;
  const body = 'Am ajuns la cabană. Ne vedem la pod la ora 18?';
  setUp(() {
    nodes.clear();
    locale.value = 'ro';
    calls.clear();
  });
  Future<void> chat(
    WidgetTester tester, {
    bool conflict = false,
    bool attachment = false,
    bool relayed = false,
    bool submitted = false,
  }) async {
    final bridge = tester.binding.defaultBinaryMessenger;
    bridge.setMockMethodCallHandler(const MethodChannel('messenger/sim'), (
      call,
    ) async {
      calls.add(call);
      return true;
    });
    addTearDown(
      () => bridge.setMockMethodCallHandler(
        const MethodChannel('messenger/sim'),
        null,
      ),
    );
    final sc = scene('chat-empty');
    final id = sc.id!;
    final s = sc.state;
    core = _Local(s);
    s.devCrypto = false;
    peer = s.contact(id)!;
    peer.verification = 'qr';
    peer.name = 'Mara';
    peer.conflict = conflict;
    peer['simNumber'] = '+40700000000';
    peer.remove('request');
    peer['cardSent'] = 1;
    s.chats.firstWhere((x) => x.id == id).name = 'Mara';
    s.messages[id] = s.list<Msg>([
      {
        'id': 'intro',
        'chatId': id,
        'from': id,
        'ts': sc.nowMs - 300000,
        'status': 'received',
        'text': 'Unde ne întâlnim?',
      },
      {
        'id': 'queued',
        'chatId': id,
        'from': 'me',
        'ts': sc.nowMs - 120000,
        'status': 'out_of_range',
        'total': 1,
        'delivered': 0,
        'text': body,
        'undelivered': [id],
        if (relayed) 'smpAt': {id: sc.nowMs - 119000},
        if (submitted) 'smpItems': {id: 0},
        if (attachment) 'att': {'kind': 'file', 'name': 'test.pdf', 'size': 30},
      },
    ]);
    pending = s.msgs(id)!.last;
    s.outbox[pending.id] = pending;
    await pumpScreen(
      tester,
      ChatView(
        id: id,
        state: s,
        callCore: core,
        live: false,
        typingFreeze: Duration.zero,
        initialText: 'Ciornă separată',
      ),
      theme: Brightness.dark,
      scene: sc,
    );
  }

  Future<void> tap(WidgetTester tester, String text) async {
    await tester.ensureVisible(find.text(text).last);
    await tester.tap(find.text(text).last);
    await tester.pumpAndSettle();
  }

  testWidgets('a saved legacy number exposes no carrier actions', (
    tester,
  ) async {
    await chat(tester);
    expect(find.textContaining('SIM'), findsNothing);
    expect(find.text('SMS'), findsNothing);
    expect(find.textContaining('+40700000000'), findsNothing);
    expect(find.text(t('retry')), findsOneWidget);
    expect(calls, isEmpty);
  });

  testWidgets('Relay upload is distinct from delivery', (tester) async {
    await chat(tester, relayed: true, submitted: true);
    expect(find.text(t('mobileSubmitted')), findsNothing);
    expect(
      tester
          .widgetList<MessageReceipt>(find.byType(MessageReceipt))
          .map((r) => r.label),
      contains(t('mobileSubmitted')),
    );
    expect(find.text(t('mobilePending')), findsNothing);
    expect(find.text(t('netDelivered')), findsNothing);
    expect(find.text('SMS'), findsNothing);
  });

  testWidgets('Relay confirmation replaces error and SMS shortcut', (
    tester,
  ) async {
    await chat(tester, relayed: true);
    expect(find.text(t('mobilePending')), findsNothing);
    expect(
      tester
          .widgetList<MessageReceipt>(find.byType(MessageReceipt))
          .map((r) => r.label),
      contains(t('mobilePending')),
    );
    expect(find.text(t('outOfMeshRange')), findsNothing);
    expect(find.text('SMS'), findsNothing);
    expect(find.text(t('retry')), findsNothing);
    expect(calls, isEmpty);
  });

  testWidgets('no link keeps the draft private and offers no dialer', (
    tester,
  ) async {
    await chat(tester);
    await tester.tap(
      find.byWidgetPredicate(
        (w) => w is RIconBtn && w.icon == LucideIcons.phone,
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text(t('netCalls')), findsOneWidget);
    expect(calls, isEmpty);
  });

  testWidgets('195 cancellation prevents delayed call after link recovery', (tester) async {
    await chat(tester);
    tester.binding.handleAppLifecycleStateChanged(platform.AppLifecycleState.resumed);
    core.access = CallAccess(SimplexCallStatus.connecting, recover: () {});
    await tester.tap(find.byWidgetPredicate(
      (w) => w is RIconBtn && w.icon == LucideIcons.phone,
    ).first);
    await tester.pump();
    await tester.tap(find.byWidgetPredicate(
      (w) => w is RIconBtn && w.label == t('cancel'),
    ).first);
    core.access = const CallAccess(SimplexCallStatus.ready);
    await tester.pump(const Duration(milliseconds: 350));
    expect(core.called, isNull);
    expect(core.videoPeer, isNull);
  });

  for (final video in [false, true]) {
    testWidgets('one tap resumes recovered route video=$video', (tester) async {
      await chat(tester);
      tester.binding.handleAppLifecycleStateChanged(platform.AppLifecycleState.resumed);
      core.access = CallAccess(SimplexCallStatus.connecting, recover: () {
        core.access = const CallAccess(SimplexCallStatus.ready);
      });
      await tester.tap(find.byWidgetPredicate(
        (w) => w is RIconBtn && w.label == t(video ? 'videoCall' : 'callAction'),
      ).first);
      await tester.pump(const Duration(milliseconds: 200));
      await tester.pumpAndSettle();
      expect(video ? core.videoPeer : core.called, peer.id);
      expect(find.text(t('netCalls')), findsNothing);
      expect(calls, isEmpty);
    });
  }
  testWidgets(
    'paired chat offers setup, then calls over a recovered link without SIM',
    (tester) async {
      await chat(tester);
      core.access = const CallAccess(SimplexCallStatus.disabled);
      await tester.tap(
        find.byWidgetPredicate(
          (w) => w is RIconBtn && w.icon == LucideIcons.phone,
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text(t('rtcOff')), findsOneWidget);
      expect(find.text(t('netCalls')), findsOneWidget);
      expect(find.textContaining('SIM'), findsNothing);
      core.access = const CallAccess(SimplexCallStatus.connecting);
      core.state.touch();
      await tester.pumpAndSettle();
      expect(find.text(t('net_switching')), findsOneWidget);
      core.access = const CallAccess(SimplexCallStatus.ready);
      core.state.touch();
      await tester.pumpAndSettle();
      expect(core.called, isNull);
      await tap(tester, t('callAction'));
      expect(core.called, peer.id);
      expect(core.videoPeer, isNull);
      core.access = const CallAccess(SimplexCallStatus.connecting);
      await tester.tap(
        find.byWidgetPredicate(
          (w) => w is RIconBtn && w.label == t('videoCall'),
        ),
      );
      await tester.pumpAndSettle();
      expect(core.videoPeer, isNull);
      core.access = const CallAccess(SimplexCallStatus.ready);
      core.state.touch();
      await tester.pumpAndSettle();
      await tap(tester, t('videoCall'));
      expect(core.videoPeer, peer.id);
      expect(calls, isEmpty);
    },
  );

  testWidgets('cellular data offers in-app routes only', (tester) async {
    await chat(tester);
    core.access = const CallAccess(SimplexCallStatus.validating);
    await tester.tap(
      find.byWidgetPredicate(
        (w) => w is RIconBtn && w.icon == LucideIcons.phone,
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text(t('callValidating')), findsOneWidget);
    expect(find.textContaining('SIM'), findsNothing);
    expect(calls, isEmpty);
    expect(core.called, isNull);
  });

  testWidgets(
    'failed outbound calls show network help once without opening a dialer',
    (tester) async {
      await chat(tester);
      Future<void> finish(String dir, String reason) async {
        core.state.call = {
          'dir': dir,
          'peer': peer.id,
          'status': 'ended',
          'reason': reason,
          'id': '$dir-$reason',
        };
        await tester.pumpAndSettle();
      }

      await finish('in', 'lost');
      await finish('out', 'declined');
      expect(find.text(t('netCalls')), findsNothing);
      for (final reason in ['lost', 'unreachable']) {
        await finish('out', reason);
        expect(find.text(t('netCalls')), findsOneWidget);
        await tap(tester, t('cancel'));
        core.state.touch();
        await tester.pumpAndSettle();
        expect(find.text(t('netCalls')), findsNothing);
      }
      expect(calls, isEmpty);
    },
  );
  testWidgets('no SMS shortcut on a file', (tester) async {
    await chat(tester, attachment: true);
    expect(find.text('SMS'), findsNothing);
  });
  testWidgets('no SMS shortcut on a conflict', (tester) async {
    await chat(tester, conflict: true);
    expect(find.text('SMS'), findsNothing);
  });
}
