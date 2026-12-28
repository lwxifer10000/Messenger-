import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ripplo/translations.dart';
import 'package:ripplo/ui/views/contact_profile_view.dart'
    show SessionProtectionCard;
import 'package:ripplo/ui/components/contact_internet.dart';
import 'package:ripplo/ui/shared_widgets.dart';
import 'support/pump_screen.dart';

void main() {
  setUpAll(setUpGoldens);
  final smpChanges = <bool>[];
  setUp(() {
    locale.value = 'ro';
    smpChanges.clear();
  });
  testWidgets(
    'contact shows post-quantum messaging only for a confirmed session',
    (tester) async {
      var checks = 0;
      for (final active in [false, true]) {
        await pumpScreen(
          tester,
          Column(
            children: [
              SessionProtectionCard(
                key: ValueKey(active),
                active: active,
                single: true,
                onRefresh: () => checks++,
              ),
            ],
          ),
          theme: Brightness.dark,
        );
        expect(find.text(t(active ? 'pqActive' : 'pqPending')), findsOneWidget);
        expect(find.text(t('pqHint')), findsNothing);
        await tester.tap(find.text(t(active ? 'pqActive' : 'pqPending')));
        await tester.pumpAndSettle();
        expect(find.text(t('pqHint')), active ? findsOneWidget : findsNothing);
        expect(
          find.text(t('pqSingle')),
          active ? findsOneWidget : findsNothing,
        );
        await tester.tap(find.byType(RIconBtn));
        await tester.pump();
      }
      expect(checks, 2);
    },
  );

  testWidgets(
    'missing evidence remains visible while protocol details are collapsed',
    (tester) async {
      await pumpScreen(
        tester,
        Column(
          children: [
            SessionProtectionCard(active: true, evidence: 36, onRefresh: () {}),
          ],
        ),
        theme: Brightness.light,
      );
      expect(find.textContaining(t('trCheckShort')), findsOneWidget);
      expect(find.textContaining(t('trBothShort')), findsNothing);
      expect(find.text(t('trMissing')), findsNothing);
      await tester.tap(find.text(t('pqActive')));
      await tester.pumpAndSettle();
      expect(find.text(t('trMissing')), findsOneWidget);
    },
  );

  testWidgets(
    'Direct messages require a separate opt-in and stop in Maximum Privacy',
    (tester) async {
      final changes = <bool>[];
      Future<void> open(bool restricted) => pumpScreen(
        tester,
        SingleChildScrollView(
          child: ContactInternet(
            onSmpChanged: (_) async {},
            smpEnabled: true,
            smpPaired: true,
            chatAllowed: restricted,
            chatRestricted: restricted,
            onChatChanged: (value) async => changes.add(value),
            onRtc: () {},
            rtcEnabled: true,
          ),
        ),
        theme: Brightness.dark,
      );
      await open(false);
      expect(find.text(t('directChatHint')), findsOneWidget);
      expect(find.text(t('directCallShort')), findsOneWidget);
      expect(changes, isEmpty);
      await tester.tap(find.byType(RSwitch).last);
      await tester.pumpAndSettle();
      expect(changes, [true]);
      await open(true);
      expect(find.text(t('directChatBlocked')), findsOneWidget);
      final control = tester.widget<RSwitch>(find.byType(RSwitch).last);
      expect(control.value, isFalse);
      expect(control.onChanged, isNull);
      expect(changes, [true]);
    },
  );

  test('P2P and XFTP receipts remain distinct from SimpleX text', () {
    expect(routeName('p2p'), 'P2P · WebRTC');
    expect(routeName('xftp'), 'SimpleX XFTP');
    expect(routeName('smp'), 'SimpleX');
  });

  Future<void> panel(
    WidgetTester tester, {
    bool active = false,
    bool smp = false,
    bool failed = false,
  }) async {
    await pumpScreen(
      tester,
      SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const RSection('Mara'),
              ContactInternet(
                onSmpChanged: smp
                    ? (value) async => smpChanges.add(value)
                    : null,
                smpEnabled: active,
                smpPaired: active,
                smpFailed: failed,
                onRtc: () {},
                onReconnect: () {},
              ),
            ],
          ),
        ),
      ),
      theme: Brightness.dark,
    );
  }

  testWidgets(
    'SimpleX is selectable without entering or saving MQTT addresses',
    (tester) async {
      await panel(tester, smp: true);
      expect(find.text(t('smpRelays')), findsOneWidget);
      expect(find.byType(EditableText), findsNothing);
      expect(smpChanges, isEmpty);
      await tester.tap(find.byType(RSwitch));
      await tester.pumpAndSettle();
      expect(smpChanges, [true]);
      expect(find.text('MQTT'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('reconnect is available after a relay failure', (tester) async {
    await panel(tester, active: true, smp: true, failed: true);
    expect(find.text(t('mobileReconnect')), findsOneWidget);
  });

  testWidgets('paired contacts avoid unnecessary reconnections', (
    tester,
  ) async {
    await panel(tester, active: true, smp: true);
    expect(find.text(t('mobileReconnect')), findsNothing);
    expect(find.text(t('rtcTitle')), findsOneWidget);
    expect(find.byType(EditableText), findsNothing);
    await tester.tap(find.byType(RSwitch));
    await tester.pumpAndSettle();
    expect(smpChanges, [false]);
  });
}
