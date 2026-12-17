import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ripplo/core/app_state.dart';
import 'package:ripplo/core/call_video.dart';
import 'package:ripplo/translations.dart' show locale, t;
import 'package:ripplo/ui/components/call_controls.dart';
import 'package:ripplo/ui/components/call_overlay.dart';

import '../support/call_portraits.dart';
import '../support/pump_screen.dart';
import '../support/fixtures.dart';

void main() {
  setUpAll(setUpGoldens);

  for (final name in ['call-incoming', 'call-outgoing', 'call-active']) {
    testWidgets('$name keeps call buttons visible on short screens', (
      tester,
    ) async {
      final s = scene(name);
      await pumpScreen(
        tester,
        CallOverlay(state: s.state, onRing: (_) {}, onKeepAwake: (_) {}),
        theme: Brightness.light,
        scene: s,
      );
      tester.view.physicalSize =
          const Size(640, 320) * tester.view.devicePixelRatio;
      await tester.pump();
      expect(tester.takeException(), isNull);
      final controls = find.byType(CallButton);
      expect(controls.hitTestable(), findsNWidgets(2));
      expect(
        tester.getBottomLeft(find.byType(CallControls)).dy,
        lessThanOrEqualTo(320 - kSafeBottom),
      );
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }

  testWidgets(
    'audio, camera start and video preserve labels and touch targets',
    (tester) async {
      final oldLocale = locale.value;
      locale.value = 'ro';
      addTearDown(() => locale.value = oldLocale);
      const pip = MethodChannel('messenger/callPip');
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(
        pip,
        (m) async => m.method == 'supported' ? true : null,
      );
      addTearDown(() => messenger.setMockMethodCallHandler(pip, null));
      const clock = 200000;
      final state = RipploState()
        ..contacts = {
          'demo': {'id': 'demo', 'name': 'Ana'},
        }
        ..call = {
          'id': 'demo-call',
          'peer': 'demo',
          'status': 'active',
          'startedAt': clock - 162000,
          'videoCapable': true,
          'cameraOn': false,
          'speaker': false,
          'directRtc': true,
          'mediaRoute': 'mobile',
          'callMedium': 'mobile',
          'muted': true,
        };
      final video = CallVideo(
        AndroidCallCamera(),
        (_) {},
        (_, _) async => true,
        () => 3,
        hd: true,
        speed: () => 14400,
        medium: () => 'mobile',
      );
      addTearDown(video.close);
      await pumpScreen(
        tester,
        CallOverlay(
          state: state,
          video: video,
          onKeepAwake: (_) {},
          onRing: (_) {},
        ),
        theme: Brightness.dark,
        nowMs: clock,
      );
      void check(CallSymbol symbol, String label, {bool? toggled}) {
        final match = find.byWidgetPredicate(
          (w) => w is CallButton && w.symbol == symbol,
        );
        expect(match, findsOneWidget);
        expect(tester.widget<CallButton>(match).toggled, toggled);
        expect(find.bySemanticsLabel(t(label)), findsOneWidget);
        expect(tester.getSize(match), const Size.square(48));
      }

      check(CallSymbol.muted, 'callUnmute', toggled: true);
      check(CallSymbol.videoOff, 'callCameraOn', toggled: false);
      check(CallSymbol.speaker, 'callSpeaker', toggled: false);
      check(CallSymbol.pip, 'callPip');
      expect(find.bySemanticsLabel(t('callCameraSwitch')), findsNothing);
      await expectGolden(tester, 'messenger', 'audio72', Brightness.dark);
      state.call = {
        ...?state.call,
        'cameraPending': true,
        'videoProblem': 'callDirectConnecting',
      };
      await tester.pumpAndSettle();
      check(CallSymbol.pending, 'callCancelCheck', toggled: true);
      check(CallSymbol.hangUp, 'callEnd');
      video.local.value = await tester.runAsync(() => picture(2));
      video.remote.value = await tester.runAsync(() => picture(9));
      video.receivedFps = 28;
      state.call = {
        ...?state.call,
        'muted': false,
        'speaker': true,
        'cameraOn': true,
        'cameraPending': false,
        'videoProblem': null,
        'videoStats': {'fps': 30},
      };
      await tester.pumpAndSettle();
      final frames = find.byWidgetPredicate(
        (w) => w is RawImage && w.image != null,
      );
      for (var i = 0; i < 80 && frames.evaluate().length < 2; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 25)),
        );
        await tester.pump();
      }
      expect(frames, findsNWidgets(2));
      check(CallSymbol.mic, 'callMute', toggled: false);
      check(CallSymbol.video, 'callCameraOff', toggled: true);
      check(CallSymbol.speaker, 'callSpeaker', toggled: true);
      check(CallSymbol.swap, 'callCameraSwitch');
      check(CallSymbol.mirror, 'callMirror', toggled: false);
      await expectGolden(tester, 'messenger', 'call72', Brightness.dark);
      for (final size in [
        const Size(320, 640),
        const Size(640, 320),
        const Size(1024, 768),
      ]) {
        tester.view.physicalSize = size * tester.view.devicePixelRatio;
        await tester.pump();
        final buttons = find.descendant(
          of: find.byType(CallControls),
          matching: find.byType(CallButton),
        );
        expect(buttons, findsNWidgets(5));
        final rects = [
          for (var i = 0; i < 5; i++) tester.getRect(buttons.at(i)),
        ];
        expect(rects.map((r) => r.top).toSet().length, 1);
        expect(rects.first.left, greaterThanOrEqualTo(16));
        expect(rects.last.right, lessThanOrEqualTo(size.width - 16));
        for (var i = 0; i < 5; i++) {
          expect(rects[i].size, const Size.square(48));
          if (i > 0) expect(rects[i].left, greaterThan(rects[i - 1].right));
        }
        expect(tester.takeException(), isNull);
      }
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets('each incoming call action is independently tappable', (
    tester,
  ) async {
    final actions = <CallSymbol>[];
    await pumpScreen(
      tester,
      Center(
        child: CallControls(
          incoming: true,
          children: [
            for (final symbol in [CallSymbol.hangUp, CallSymbol.answer])
              CallButton(
                incoming: true,
                symbol: symbol,
                label: symbol.name,
                onTap: () => actions.add(symbol),
              ),
          ],
        ),
      ),
      theme: Brightness.light,
    );
    for (final symbol in [CallSymbol.hangUp, CallSymbol.answer]) {
      final target = find.bySemanticsLabel(symbol.name);
      expect(tester.getSize(target), const Size.square(64));
      await tester.tap(target);
      await tester.pump();
    }
    expect(actions, [CallSymbol.hangUp, CallSymbol.answer]);
  });
}
