import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ripplo/core/app_state.dart';
import 'package:ripplo/core/messenger_core.dart';
import 'package:ripplo/translations.dart';
import 'package:ripplo/ui/components/sim_tools.dart';
import 'package:ripplo/ui/shared_widgets.dart';
import 'package:ripplo/ui/views/conversation_view.dart';
import 'core_msgs_test.dart' show FakeMesh, nodes;
import 'support/fixtures.dart';
import 'support/pump_screen.dart';

class _Local extends Core {
  _Local(RipploState state) : super(mesh: FakeMesh(), state: state);
  String? saved;
  CallAccess? access;
  String? called;
  String? mqtt;
  @override
  Future<void> startMqttCall(String id) async {
    mqtt = id;
  }

  @override
  CallAccess? callAccess(String id) => access;
  @override
  Future<void> startCall(String id) async {
    called = id;
  }

  @override
  Future<void> persistContact(Contact c) async {
    saved = c['simNumber'] as String?;
  }
}

void main() {
  setUpAll(setUpGoldens);
  final calls = <MethodCall>[];
  late _Local core;
  late Contact peer;
  late Msg pending;
  String? picked;
  const body = 'Am ajuns la cabană. Ne vedem la pod la ora 18?';
  setUp(() {
    nodes.clear();
    locale.value = 'ro';
    calls.clear();
    picked = null;
  });
  Future<void> chat(
    WidgetTester tester, {
    bool conflict = false,
    bool attachment = false,
    bool relayed = false,
    bool submitted = false,
  }) async {
    final bridge = tester.binding.defaultBinaryMessenger;
    bridge.setMockMethodCallHandler(SimTools.channel, (call) async {
      calls.add(call);
      if (call.method == 'segments') return 1;
      if (call.method == 'pickPhone') return picked;
      return true;
    });
    addTearDown(() => bridge.setMockMethodCallHandler(SimTools.channel, null));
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
        simCore: core,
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

  testWidgets('Relay upload is distinct from delivery', (tester) async {
    await chat(tester, relayed: true, submitted: true);
    expect(find.text(t('mobileSubmitted')), findsOneWidget);
    expect(find.text(t('mobilePending')), findsNothing);
    expect(find.text(t('netDelivered')), findsNothing);
    expect(find.text('SMS'), findsNothing);
  });

  testWidgets('Relay confirmation replaces error and SMS shortcut', (
    tester,
  ) async {
    await chat(tester, relayed: true);
    expect(find.text(t('mobilePending')), findsOneWidget);
    expect(find.text(t('outOfMeshRange')), findsNothing);
    expect(find.text('SMS'), findsNothing);
    expect(find.text(t('retry')), findsNothing);
    expect(calls, isEmpty);
  });

  testWidgets(
    'SMS shortcut previews only the failed text and never sends on tap',
    (tester) async {
      await chat(tester);
      await tap(tester, 'SMS');
      expect(
        find.descendant(of: find.byType(SimTools), matching: find.text(body)),
        findsOneWidget,
      );
      expect(find.text('Segmente SMS estimate · 1'), findsOneWidget);
      expect(calls.single.method, 'segments');
      expect(calls.single.arguments, {'body': body});
      expect(find.text(t('simPauseSms')), findsOneWidget);
      await expectGolden(tester, 'messenger', 'sms', Brightness.dark);
      await tap(tester, t('cancel'));
      expect(pending.retryPaused, false);
      expect(calls, hasLength(1));
    },
  );

  testWidgets(
    'picker only changes the editor until Save; cancelling preserves the old value',
    (tester) async {
      await chat(tester);
      await tap(tester, 'SIM');
      await tap(tester, t('simPick'));
      expect(find.text('+40700000000'), findsOneWidget);
      picked = '+40 (700) 111-222';
      await tap(tester, t('simPick'));
      expect(find.text('+40700111222'), findsOneWidget);
      expect(peer['simNumber'], '+40700000000');
      expect(core.saved, isNull);
      await tap(tester, t('save'));
      expect(core.saved, '+40700111222');
      await tester.pump(const Duration(seconds: 5));
    },
  );

  testWidgets(
    'draft and number are separate arguments; service codes are rejected',
    (tester) async {
      await chat(tester);
      await tap(tester, 'SIM');
      await tester.enterText(find.byType(TextField).last, '*123#');
      await tap(tester, t('simDraft'));
      expect(find.text(t('invalidNumber')), findsOneWidget);
      expect(calls.where((e) => e.method == 'compose'), isEmpty);
      await tester.enterText(find.byType(TextField).last, '+40 (700) 123-456');
      await tap(tester, t('simDraft'));
      expect(calls.last.method, 'compose');
      expect(calls.last.arguments, {
        'number': '+40700123456',
        'body': 'Ciornă separată',
      });
      expect(peer['simNumber'], '+40700000000');
      expect(pending.retryPaused, isFalse);
    },
  );

  testWidgets(
    'missing local link offers a dialer without disclosing the draft',
    (tester) async {
      await chat(tester);
      await tester.tap(
        find.byWidgetPredicate(
          (w) => w is RIconBtn && w.icon == LucideIcons.phone,
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text(t('simCallOffer')), findsOneWidget);
      expect(calls, isEmpty);
      await tap(tester, t('simDial'));
      expect(calls.single.method, 'dial');
      expect(calls.single.arguments, {'number': '+40700000000'});
    },
  );

  testWidgets(
    'paired chat offers setup, then calls over a recovered link without SIM',
    (tester) async {
      await chat(tester);
      core.access = const CallAccess(
        SimplexCallStatus.disabled,
        MqttCallStatus.disabled,
      );
      await tester.tap(
        find.byWidgetPredicate(
          (w) => w is RIconBtn && w.icon == LucideIcons.phone,
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text(t('rtcOff')), findsOneWidget);
      expect(find.text(t('callMqttOff')), findsOneWidget);
      expect(find.text(t('simCallOffer')), findsNothing);
      core.access = const CallAccess(
        SimplexCallStatus.connecting,
        MqttCallStatus.waiting,
      );
      core.state.touch();
      await tester.pumpAndSettle();
      expect(find.text(t('net_switching')), findsOneWidget);
      expect(find.text(t('callMqttWaiting')), findsOneWidget);
      core.access = const CallAccess(
        SimplexCallStatus.ready,
        MqttCallStatus.waiting,
      );
      core.state.touch();
      await tester.pumpAndSettle();
      expect(core.called, isNull);
      await tap(tester, t('callAction'));
      expect(core.called, peer.id);
      expect(calls, isEmpty);
    },
  );

  testWidgets('SIM remains an explicit separate choice on cellular data', (
    tester,
  ) async {
    await chat(tester);
    core.access = const CallAccess(
      SimplexCallStatus.validating,
      MqttCallStatus.unconfigured,
    );
    await tester.tap(
      find.byWidgetPredicate(
        (w) => w is RIconBtn && w.icon == LucideIcons.phone,
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text(t('callValidating')), findsOneWidget);
    await tap(tester, t('callChooseSim'));
    expect(find.text(t('simCallOffer')), findsOneWidget);
    expect(calls, isEmpty);
    expect(core.called, isNull);
    await tap(tester, t('simDial'));
    expect(calls.single.method, 'dial');
    expect(calls.single.arguments, {'number': '+40700000000'});
  });

  testWidgets('ready MQTT bypasses SIM and setup even when SimpleX is off', (
    tester,
  ) async {
    await chat(tester);
    core.access = const CallAccess(
      SimplexCallStatus.disabled,
      MqttCallStatus.ready,
    );
    await tester.tap(
      find.byWidgetPredicate(
        (w) => w is RIconBtn && w.icon == LucideIcons.phone,
      ),
    );
    await tester.pumpAndSettle();
    expect(core.called, peer.id);
    expect(calls, isEmpty);
    expect(find.text(t('callChooseSim')), findsNothing);
  });

  testWidgets('offer one explicit MQTT retry only after a SimpleX failure', (
    tester,
  ) async {
    await chat(tester);
    core.access = const CallAccess(
      SimplexCallStatus.ready,
      MqttCallStatus.ready,
    );
    core.state.call = {
      'dir': 'out',
      'peer': peer.id,
      'status': 'ended',
      'reason': 'lost',
      'id': 'failed-rtc',
      'simplexCall': true,
    };
    await tester.pumpAndSettle();
    expect(core.mqtt, isNull);
    core.state.call = null;
    await tester.pumpAndSettle();
    expect(find.text(t('callRetryMqtt')), findsOneWidget);
    expect(core.mqtt, isNull);
    await tap(tester, t('callRetryMqtt'));
    expect(core.mqtt, peer.id);
    expect(core.called, isNull);
    expect(calls, isEmpty);
  });

  testWidgets('only a failed outgoing connection offers SIM once per call', (
    tester,
  ) async {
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
    expect(find.text(t('simCallOffer')), findsNothing);
    for (final reason in ['lost', 'unreachable']) {
      await finish('out', reason);
      expect(find.text(t('simCallOffer')), findsOneWidget);
      await tap(tester, t('cancel'));
      core.state.touch();
      await tester.pumpAndSettle();
      expect(find.text(t('simCallOffer')), findsNothing);
    }
    expect(calls, isEmpty);
  });
  testWidgets('no SMS shortcut on a file', (tester) async {
    await chat(tester, attachment: true);
    expect(find.text('SMS'), findsNothing);
  });
  testWidgets('no SMS shortcut on a conflict', (tester) async {
    await chat(tester, conflict: true);
    expect(find.text('SMS'), findsNothing);
  });
}
