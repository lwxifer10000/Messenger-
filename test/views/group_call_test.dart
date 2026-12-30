import 'dart:async';
import 'package:ripplo/ui/views/conversation_view.dart';
import 'dart:convert';
import 'package:flutter/services.dart' show MethodChannel;
import 'package:ripplo/ui/components/call_overlay.dart'
    show callInPip, groupPipAction;
import 'package:ripplo/ui/shared_widgets.dart' show RIconBtn;
import '../group_calls_test.dart' show GroupTestAudio;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ripplo/core/messenger_core.dart';
import 'package:ripplo/core/app_state.dart';
import 'package:ripplo/data/app_database.dart';
import 'package:ripplo/translations.dart';
import 'package:ripplo/ui/components/group_call.dart';
import 'package:ripplo/util/js_compat.dart' as js;
import '../support/pump_screen.dart';
import '../core_msgs_test.dart' hide main;

void main() {
  setUpAll(setUpGoldens);
  for (final theme in Brightness.values) {
    testWidgets(
      'group invitation, microphone denial, consent, revocation and expiry ${theme.name}',
      (tester) async {
        nodes.clear();
        final old = locale.value;
        locale.value = 'ro';
        addTearDown(() => locale.value = old);
        var permission = false;
        final core = Core(
          mesh: FakeMesh(),
          raw: MemoryRawStore(),
          timing: timing,
          notifier: (_) {},
          audio: CoreAudio(
            supported: () => true,
            ensureMic: () async {
              if (!permission) throw StateError('permission denied');
            },
            create: () async => GroupTestAudio(),
          ),
        );
        await core.init();
        await core.createProfile('Ioana');
        final b = await user('Dan'), c = await user('Mara');
        final state = core.state, calls = core.groupCalls;
        for (final u in [b, c]) {
          await core.addContactFromLink(u.link);
          state.neighbors.add(
            Neighbor(
              state.map({
                'node': u.mesh.node,
                'medium': 'lan',
                'card': {'id': u.id},
              }),
            ),
          );
        }
        final group = core.ensureChat('team', 'group', 'Familia', [b.id, c.id]);
        await pumpScreen(
          tester,
          ChatView(id: group.id, state: state, callCore: core, live: false),
          theme: theme,
        );
        final centers = [
          for (final key in ['search', 'gcVoice', 'gcVideo'])
            tester.getCenter(
              find.byWidgetPredicate((w) => w is RIconBtn && w.label == t(key)),
            ),
        ];
        expect(centers.map((c) => c.dy).toSet(), hasLength(1));
        expect(centers[1].dx - centers[0].dx, greaterThanOrEqualTo(40));
        expect(centers[2].dx - centers[1].dx, greaterThanOrEqualTo(40));
        await pumpScreen(
          tester,
          Stack(
            children: [
              Builder(
                builder: (ctx) => TextButton(
                  onPressed: () => pickParticipants(ctx, core, group.id, false),
                  child: Text(t('gcVoice')),
                ),
              ),
              GroupOverlay(core),
            ],
          ),
          theme: theme,
        );
        await tester.tap(find.text(t('gcVoice')));
        await tester.pumpAndSettle();
        await tester.tap(find.text(t('gcAll')));
        await tester.pumpAndSettle();
        expect(find.text(t('gcStart', {'n': 2})), findsOneWidget);
        await tester.tap(find.text(t('cancel')));
        await tester.pumpAndSettle();
        expect(calls.busy, false);
        final offer = {
          'g': 'team',
          'id': '0123456789abcdef',
          'members': [b.id, core.me.id, c.id],
          'ts': js.now(),
          'video': true,
          'a': 'invite',
        };
        calls.signal(c.id, offer);
        expect(calls.busy, false);
        calls.signal(b.id, offer);
        await tester.pumpAndSettle();
        expect(find.text(t('gcJoin')), findsOneWidget);
        await expectGolden(tester, 'group', 'invite', theme);
        await tester.tap(find.text(t('gcJoin')));
        await tester.pumpAndSettle();
        expect(calls.busy, isFalse);
        calls.signal(b.id, offer);
        expect(calls.busy, isFalse);
        permission = true;
        final next = {...offer, 'id': '1234567890abcdef'};
        calls.signal(b.id, next);
        await tester.pumpAndSettle();
        await tester.tap(find.text(t('gcJoin')));
        await tester.pumpAndSettle();
        for (final u in [b, c]) {
          calls.signal(u.id, {
            ...next,
            'a': 'join',
            'key': base64Encode(List.filled(32, u == b ? 1 : 2)),
          });
        }
        expect(calls.live, isTrue);
        const channel = MethodChannel('messenger/callPip');
        final messenger = tester.binding.defaultBinaryMessenger;
        final actions = <String>[];
        messenger.setMockMethodCallHandler(channel, (call) async {
          actions.add(call.method);
          return true;
        });
        addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
        await tester.pumpAndSettle();
        await tester.tap(
          find.byWidgetPredicate(
            (w) => w is RIconBtn && w.label == t('callPip'),
          ),
        );
        await tester.pumpAndSettle();
        expect(callInPip.value, true);
        expect(actions, contains('enter'));
        expect(groupPipAction!('mute', 'old'), false);
        expect(calls.muted, false);
        groupPipAction!('mute', calls.sessionId);
        await tester.pump();
        expect(calls.muted, true);
        expect(actions, contains('update'));
        groupPipAction!('unmute', calls.sessionId);
        expect(calls.muted, false);
        expect(groupPipAction!('lock', 'stale'), false);
        expect(calls.muted, false);
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
        groupPipAction!('lock', calls.sessionId);
        for (final stage in [
          AppLifecycleState.inactive, AppLifecycleState.hidden, AppLifecycleState.paused,
        ]) {
          tester.binding.handleAppLifecycleStateChanged(stage);
        }
        groupPipAction!('unmute', calls.sessionId);
        expect(calls.muted, true);
        expect(calls.live, true);
        expect(callInPip.value, true);
        for (final stage in [
          AppLifecycleState.hidden, AppLifecycleState.inactive, AppLifecycleState.resumed,
        ]) {
          tester.binding.handleAppLifecycleStateChanged(stage);
        }
        // Resume can arrive before the lock-screen PiP surface has exited.
        groupPipAction!('unmute', calls.sessionId);
        expect(calls.muted, true);
        groupPipAction!('exit', calls.sessionId);
        await tester.pumpAndSettle();
        expect(callInPip.value, false);
        expect(calls.live, true);
        final session = calls.sessionId;
        expect(calls.muted, true);
        calls.mute();
        expect(calls.muted, false);
        // Lock while Android has not yet replied to the PiP request.
        final entering = Completer<bool>();
        messenger.setMockMethodCallHandler(channel, (call) async {
          actions.add(call.method);
          if (call.method == 'enter') return entering.future;
          return true;
        });
        await tester.tap(find.byWidgetPredicate(
          (w) => w is RIconBtn && w.label == t('callPip'),
        ));
        await tester.pump();
        await tester.pump();
        expect(actions.where((a) => a == 'enter'), hasLength(2));
        for (final stage in [
          AppLifecycleState.inactive, AppLifecycleState.hidden,
          AppLifecycleState.paused,
        ]) {
          tester.binding.handleAppLifecycleStateChanged(stage);
        }
        expect(calls.muted, isTrue);
        expect(callInPip.value, isFalse);
        expect(groupPipAction!('unmute', session), isFalse);
        entering.complete(true);
        await tester.pump();
        expect(actions.last, 'finish');
        for (final stage in [
          AppLifecycleState.hidden, AppLifecycleState.inactive,
          AppLifecycleState.resumed,
        ]) {
          tester.binding.handleAppLifecycleStateChanged(stage);
        }
        expect(calls.sessionId, session);
        expect(calls.muted, isTrue);
        calls.mute();
        expect(calls.muted, isFalse);
        // Minimize an ordinary active group call without entering PiP.
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
        expect(calls.live, isTrue);
        expect(calls.away, isFalse);
        expect(calls.muted, isTrue);
        calls.mute();
        expect(calls.muted, isTrue);
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
        expect(calls.sessionId, session);
        expect(calls.muted, isTrue);
        calls.mute();
        expect(calls.muted, isFalse);
        calls.stepOut();
        expect(calls.away, isTrue);
        for (final stage in [
          AppLifecycleState.inactive, AppLifecycleState.hidden,
          AppLifecycleState.paused, AppLifecycleState.hidden,
          AppLifecycleState.inactive, AppLifecycleState.resumed,
        ]) {
          tester.binding.handleAppLifecycleStateChanged(stage);
        }
        await tester.pumpAndSettle();
        expect(calls.sessionId, session);
        expect(calls.away, isTrue);
        expect(calls.muted, isTrue);
        expect(calls.cameraOn, isFalse);
        await tester.tap(find.text('Reintră în apel'));
        await tester.pumpAndSettle();
        expect(calls.live, isTrue);
        expect(calls.away, isFalse);
        expect(calls.muted, isTrue);
        void vote(String a) =>
            calls.signal(b.id, {...next, 'a': a, 'days': 7, 'vote': 'a' * 32});
        vote('ask');
        vote('go');
        await tester.pumpAndSettle();
        expect(calls.live, isTrue);
        expect(find.text('REC'), findsNothing);
        expect(find.text('Record'), findsNothing);
        expect(find.text('I agree to recording'), findsNothing);
        calls.leave();
        await tester.pumpWidget(const SizedBox.shrink());
        for (final u in [core, b.core, c.core]) {
          await u.close();
        }
        await tester.pump(const Duration(seconds: 4));
      },
    );
  }
}
