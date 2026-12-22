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
        groupPipAction!('exit', calls.sessionId);
        await tester.pumpAndSettle();
        expect(callInPip.value, false);
        expect(calls.live, true);
        void vote(String a) =>
            calls.signal(b.id, {...next, 'a': a, 'days': 7, 'vote': 'a' * 32});
        vote('ask');
        vote('go');
        await tester.pumpAndSettle();
        expect(calls.recording, isFalse);
        await expectGolden(tester, 'group', 'consent', theme);
        await tester.tap(find.text(t('gcAgree')));
        await tester.pump();
        expect(calls.approved, isTrue);
        expect(find.text(t('gcApproved')), findsOneWidget);
        expect(find.text('REC'), findsNothing);
        vote('go');
        await tester.pump();
        expect(find.text('REC'), findsOneWidget);
        await expectGolden(tester, 'group', 'recording', theme);
        await tester.tap(find.text(t('gcStop')));
        await tester.pump();
        vote('ask');
        vote('go');
        expect(calls.requested, isFalse);
        expect(find.text('REC'), findsNothing);
        final pending = {...next, 'days': 7, 'vote': 'b' * 32};
        calls.signal(b.id, {...pending, 'a': 'ask'});
        calls.agree();
        expect(calls.approved, isTrue);
        await tester.pump(const Duration(seconds: 31));
        expect(calls.live, isTrue);
        expect(calls.requested, isFalse);
        calls.signal(b.id, {...pending, 'a': 'go'});
        expect(calls.recording, isFalse);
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
