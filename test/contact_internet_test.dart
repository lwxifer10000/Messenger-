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

  testWidgets('paired contacts have one shared connection and a direct call disclosure', (tester) async {
    final changes = <bool>[];
    await pumpScreen(tester, SingleChildScrollView(child: ContactInternet(
      onSmpChanged: (v) async => changes.add(v),
      smpEnabled: true, smpPaired: true, rtcEnabled: true,
    )), theme: Brightness.dark);
    expect(find.text(t('directCallShort')), findsOneWidget);
    expect(find.byType(RSwitch), findsOneWidget);
    await tester.tap(find.byType(RSwitch));
    await tester.pumpAndSettle();
    expect(changes, [false]);
  });

  testWidgets('203 a ready proxy does not imply a paired peer', (tester) async {
    await pumpScreen(tester, SingleChildScrollView(child: ContactInternet(
      onSmpChanged: (_) async {},
      smpEnabled: true, rtcEnabled: true, status: 'rtcInvite',
    )), theme: Brightness.dark);
    expect(find.textContaining(t('rtcInvite')), findsOneWidget);
    expect(find.textContaining(t('mobileReady')), findsNothing);
    expect(find.text(t('directCallShort')), findsNothing);
    expect(find.text('Asociază telefoanele'), findsNothing);
    expect(find.text('Repară conexiunea'), findsNothing);
    expect(find.byType(RSwitch), findsOneWidget);
  });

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
    expect(find.text(t('mobileReady')), findsOneWidget);
    expect(find.text('Apeluri WebRTC'), findsNothing);
    expect(find.byType(EditableText), findsNothing);
    await tester.tap(find.byType(RSwitch));
    await tester.pumpAndSettle();
    expect(smpChanges, [false]);
  });
}
