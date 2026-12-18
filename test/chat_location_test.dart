import 'package:material_ui/material_ui.dart'
    show AppLifecycleState, Stack, StackFit, ValueKey;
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
    expect(find.text(t('openMap')), findsOneWidget);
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
    expect(find.text(t('pasteCoords')), findsOneWidget);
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
