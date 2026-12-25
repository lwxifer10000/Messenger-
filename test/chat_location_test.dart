import 'package:ripplo/ui/components/chat_live_session.dart';
import 'package:material_ui/material_ui.dart'
    show CustomPaint, AppLifecycleState, Stack, StackFit, ValueKey;
import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ripplo/translations.dart';
import 'package:ripplo/ui/components/location_sheet.dart';
import 'package:ripplo/ui/shared_widgets.dart' show RIconBtn;
import 'package:ripplo/ui/views/conversation_view.dart';

import 'support/fixtures.dart';
import 'support/pump_screen.dart';

void main() {
  setUpAll(setUpGoldens);
  const channel = MethodChannel('messenger/chat_location');
  final sent = <String>[];
  setUp(() {
    sent.clear();
    locale.value = 'ro';
  });

  testWidgets('live selection requires a separate confirmation', (
    tester,
  ) async {
    final starts = <int>[];
    await pumpScreen(
      tester,
      AttachmentSheet(
        recipient: 'Ana',
        dismiss: () {},
        pickMedia: () {},
        locationOnly: true,
        startLive: starts.add,
        sendPoint: (_) => fail('no static point'),
      ),
      theme: Brightness.dark,
    );
    expect(find.text(t('pasteCoords')), findsNothing);
    await tester.tap(find.text(t('chatLive')));
    await tester.pumpAndSettle();
    for (final label in [
      '15 min',
      '30 min',
      '1 h',
      '24 h',
      t('chatLiveUnlimited'),
    ]) {
      await tester.tap(find.text(label));
      await tester.pumpAndSettle();
      expect(starts, isEmpty);
    }
    await tester.tap(find.text(t('chatLiveStart')));
    expect(starts, [0]);
  });
  for (final minutes in [15, 30, 60, 1440, 0]) {
    testWidgets('live session expiry and withdrawal $minutes', (tester) async {
      var now = 1000;
      final samples = <String>[];
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        channel,
        (call) async => [44.0, 26.0, 6],
      );
      final session = ChatLiveSession(
        allowed: () => true,
        now: () => now,
        failed: fail,
        publish: (point, valid) async {
          if (!valid()) return false;
          samples.add(point?.message ?? 'stop');
          return true;
        },
      );
      session.start(minutes);
      await tester.pump();
      expect(session.remaining, minutes == 0 ? null : minutes * 60);
      expect(samples, ['geo:44.00000,26.00000']);
      now += minutes == 0 ? 90000000 : minutes * 60000;
      await tester.pump(const Duration(seconds: 1));
      expect(session.active, minutes == 0);
      session.stop();
      session.dispose();
      await tester.pump(const Duration(seconds: 10));
      expect(samples, ['geo:44.00000,26.00000', 'stop']);
    });
  }
  testWidgets('discard late GPS result after consent ends', (tester) async {
    final fix = Completer<Object?>();
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      channel,
      (call) async => call.method == 'current' ? fix.future : null,
    );
    var sent = 0;
    final session = ChatLiveSession(
      allowed: () => true,
      now: () => 1000,
      failed: fail,
      publish: (point, valid) async {
        if (point != null) sent++;
        return true;
      },
    );
    session.start(15);
    await tester.pump();
    session.stop();
    fix.complete([44.0, 26.0, 6]);
    await tester.pump();
    expect(sent, 0);
    session.dispose();
  });
  test('only valid compact coordinates become location messages', () {
    expect(ChatPoint.parse('geo:-90,180')!.message, 'geo:-90.00000,180.00000');
    expect(
      ChatPoint.parse('44.4268, 26.1025', clipboard: true)!.coordinates,
      '44.42680,26.10250',
    );
    for (final value in [
      '44,26',
      'geo:91,0',
      'geo:0,-181',
      'geo:NaN,0',
      'geo:1,2?q=other',
      'geo:1,2/http',
      'geo:1,2\nopen',
      'geo:1.2.3,1',
    ]) {
      expect(ChatPoint.parse(value), isNull);
    }
    expect(ChatPoint.checked(double.infinity, 0), isNull);
  });

  Future<void> sheet(
    WidgetTester tester,
    Future<Object?> Function(MethodCall) handler,
  ) async {
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      channel,
      handler,
    );
    await pumpScreen(
      tester,
      AttachmentSheet(
        recipient: 'Ana',
        dismiss: () {},
        pickMedia: () {},
        sendPoint: (p) => sent.add(p.message),
      ),
      theme: Brightness.light,
    );
    await tester.tap(find.text(t('sharePoint')));
    await tester.pump();
  }

  testWidgets('a single fix is previewed before explicit confirmation', (
    tester,
  ) async {
    await sheet(tester, (_) async => [44.426812, 26.10251, 8.3]);
    expect(find.text('44.42681,26.10251'), findsOneWidget);
    expect(find.text('Precizie estimată ±9 m'), findsOneWidget);
    expect(sent, isEmpty);
    await tester.tap(find.text('Trimite'));
    await tester.tap(find.text('Trimite'));
    expect(sent, ['geo:44.42681,26.10251']);
  });

  testWidgets('an unconfirmed location is cleared when the app is hidden', (
    tester,
  ) async {
    await sheet(tester, (_) async => [44.426812, 26.10251, 8.3]);
    expect(find.text('44.42681,26.10251'), findsOneWidget);
    for (final s in [
      AppLifecycleState.inactive,
      AppLifecycleState.hidden,
      AppLifecycleState.paused,
      AppLifecycleState.hidden,
      AppLifecycleState.inactive,
      AppLifecycleState.resumed,
    ]) {
      tester.binding.handleAppLifecycleStateChanged(s);
      await tester.pump();
    }
    await tester.pumpAndSettle();
    expect(find.text('44.42681,26.10251'), findsNothing);
    expect(find.text(t('send')), findsNothing);
    expect(find.text(t('sharePoint')), findsOneWidget);
    expect(sent, isEmpty);
  });

  testWidgets('dismiss stops GPS and ignores late fixes', (tester) async {
    final fix = Completer<Object?>();
    final commands = <String>[];
    await sheet(tester, (call) async {
      commands.add(call.method);
      if (call.method == 'current') return fix.future;
      return null;
    });
    await tester.tap(find.text(t('cancel')));
    fix.complete([44.0, 26.0, 10.0]);
    await tester.pump();
    expect(commands, ['current', 'cancel']);
    expect(find.text('Trimite'), findsNothing);
    expect(sent, isEmpty);
  });

  for (final e in {
    'permission': 'gpsPermission',
    'disabled': 'gpsDisabled',
    'timeout': 'gpsTimeout',
  }.entries) {
    testWidgets('GPS ${e.key} still allows pasting coordinates', (
      tester,
    ) async {
      await sheet(tester, (_) async => throw PlatformException(code: e.key));
      expect(find.text(t(e.value)), findsOneWidget);
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async =>
            call.method == 'Clipboard.getData' ? {'text': '44.0,26.0'} : null,
      );
      await tester.tap(find.text(t('pastePoint')));
      await tester.pump();
      expect(find.text('44.00000,26.00000'), findsOneWidget);
      expect(sent, isEmpty);
    });
  }

  testWidgets(
    'chat can confirm approximate location or choose offline without GPS',
    (tester) async {
      var reads = 0;
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
        call,
      ) async {
        expect(call.arguments['chatPoint'], true);
        reads++;
        return [45.0, 26.0, 1800.0];
      });
      for (final manual in [true, false]) {
        await pumpScreen(
          tester,
          AttachmentSheet(
            key: ValueKey(manual),
            locationOnly: true,
            recipient: 'Ana',
            dismiss: () {},
            pickMedia: () {},
            sendPoint: (p) => sent.add(p.message),
          ),
          theme: Brightness.light,
        );
        await tester.tap(
          find.text(t(manual ? 'chooseMapPin' : 'currentPoint')),
        );
        await tester.pumpAndSettle();
        if (manual) {
          expect(find.text(t('send')), findsNothing);
          expect(reads, 0);
          await tester.tap(find.byKey(const ValueKey('chat-pin-map')));
          await tester.pumpAndSettle();
        } else {
          expect(find.text('Precizie estimată ±1800 m'), findsOneWidget);
          expect(reads, 1);
        }
        expect(sent, isEmpty);
        await tester.tap(find.text(t('send')));
        await tester.pump();
        expect(
          sent.single,
          manual ? 'geo:45.90000,24.95000' : 'geo:45.00000,26.00000',
        );
        sent.clear();
      }
    },
  );
  testWidgets('chat renders a map action and opens the attachment menu', (
    tester,
  ) async {
    final sc = scene('chat-messages');
    final message = sc.state
        .msgs(sc.id!)!
        .lastWhere((m) => m.att == null && m.text != null);
    message.text = 'geo:44.42680,26.10250';
    await pumpScreen(
      tester,
      ChatView(id: sc.id!, state: sc.state, live: false),
      theme: Brightness.dark,
      scene: sc,
    );
    expect(find.bySemanticsLabel(t('openMap')), findsOneWidget);
    expect(find.text('openstreetmap.org'), findsNothing);
    expect(find.byKey(const ValueKey('expand-live-map')), findsNothing);
    expect(find.bySemanticsLabel(t('openMapApp')), findsOneWidget);
    expect(find.text('44.42680,26.10250'), findsOneWidget);
    expect(
      ChatPoint.checked(44.4268, 26.1025)!.appLink.toString(),
      'geo:44.42680,26.10250?q=44.42680,26.10250',
    );
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<LocationBubble>(find.byType(LocationBubble))
          .point
          .mapLink
          .toString(),
      'https://www.openstreetmap.org/?mlat=44.42680&mlon=26.10250',
    );
    final map = find.byKey(const ValueKey('location-preview'));
    final marker = find.byKey(const ValueKey('location-beacon'));
    final before = tester.getSize(map);
    Future<void> checkPulse() async {
      tester.platformDispatcher.accessibilityFeaturesTestValue =
          const FakeAccessibilityFeatures(disableAnimations: false);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      final painter = tester.widget<CustomPaint>(marker).painter!;
      var frames = 0;
      void count() {
        frames++;
      }

      painter.addListener(count);
      await tester.pump(const Duration(milliseconds: 250));
      await tester.pump(const Duration(milliseconds: 250));
      expect(frames, greaterThanOrEqualTo(2));
      expect(tester.getCenter(marker), tester.getCenter(map));
      tester.platformDispatcher.accessibilityFeaturesTestValue =
          const FakeAccessibilityFeatures(disableAnimations: true);
      await tester.pumpAndSettle();
      frames = 0;
      await tester.pump(const Duration(milliseconds: 250));
      expect(frames, 0);
      painter.removeListener(count);
    }

    await checkPulse();
    await tester.ensureVisible(map);
    await tester.tap(map);
    await tester.pumpAndSettle();
    expect(tester.getSize(map).height, greaterThan(before.height));
    final square = tester.getSize(
      find.byKey(const ValueKey('location-preview')),
    );
    expect(square.width, square.height);
    await checkPulse();
    expect(square.width, greaterThan(100));
    await tester.tap(find.byKey(const ValueKey('composer-plus')));
    await tester.pumpAndSettle();
    expect(find.text(t('attach')), findsOneWidget);
    await tester.tap(find.text(t('location')).last);
    await tester.pumpAndSettle();
    expect(
      find.descendant(
        of: find.byType(AttachmentSheet),
        matching: find.text(t('currentPoint')),
      ),
      findsOneWidget,
    );
    expect(find.text(t('pasteCoords')), findsNothing);
    await tester.tap(
      find.byWidgetPredicate((w) => w is RIconBtn && w.label == t('cancel')),
    );
    await tester.pumpAndSettle();
    expect(find.byType(AttachmentSheet), findsNothing);
  });

  for (final theme in Brightness.values) {
    testWidgets('compact menu with all direct actions ${theme.name}', (
      tester,
    ) async {
      final sc = scene('chat-empty');
      await pumpScreen(
        tester,
        Stack(
          fit: StackFit.expand,
          children: [
            ChatView(id: sc.id!, state: sc.state, live: false),
            AttachmentSheet(
              recipient: 'Ana',
              dismiss: () {},
              pickMedia: () {},
              pickDocument: () {},
              pickTiny: () {},
              sendPoint: (_) {},
            ),
          ],
        ),
        scene: sc,
        theme: theme,
      );
      expect(tester.takeException(), isNull);
      await expectGolden(tester, 'messenger', 'attachments', theme);
      expect(tester.getSize(find.text(t('sharePoint'))).height, lessThan(48));
    });
  }
}
