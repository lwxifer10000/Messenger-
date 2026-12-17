import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ripplo/simplex/rtc.dart';
import 'package:ripplo/translations.dart';
import 'package:ripplo/ui/components/rtc_settings.dart';
import 'package:ripplo/ui/shared_widgets.dart';
import 'support/pump_screen.dart';

void main() {
  setUpAll(setUpGoldens);
  test('legacy relay-only profiles cannot silently opt into direct calls', () {
    expect(
      () => RtcOptions.fromStored({'mode': 'turn', 'user': 'private'}),
      throwsFormatException,
    );
    expect(RtcOptions.fromStored({'mode': 'direct'}).wifiHandover, isTrue);
    final off = RtcOptions.fromStored({
      'mode': 'direct',
      'wifiHandover': false,
      'password': 'obsolete',
    });
    expect(off.toStored(), {
      'mode': 'direct',
      'v': 1,
      'wifiHandover': false,
      'stun': true,
    });
  });
  test(
    'TURN-only settings stay private after upgrade and automatic backup is opt-in',
    () {
      final prior = RtcOptions.fromStored({
        'mode': 'turn',
        'server': 'turn.example.org:5349',
        'user': 'login',
        'password': 'secret',
      });
      expect(prior.relayOnly, isTrue);
      expect(prior.stun, isFalse);
      for (final config in [
        prior,
        const RtcOptions.direct(stun: false),
        RtcOptions.turn(
          prior.server,
          prior.user,
          prior.password,
          relayOnly: false,
        ),
      ]) {
        expect(RtcOptions.fromStored(config.toStored()).values, config.values);
      }
      expect(
        () => RtcOptions.fromStored({...prior.toStored(), 'mode': 'unknown'}),
        throwsFormatException,
      );
    },
  );
  test('session descriptions allow UDP host, STUN and TURN candidates', () {
    const base =
        'v=0\r\nm=application 9 UDP/DTLS/SCTP webrtc-datachannel\r\na=fingerprint:sha-256 01:02\r\na=candidate:1 1 UDP 1 2001:db8::1 10001 typ ';
    expect(validRtcSdp('${base}host'), true);
    for (final type in ['relay', 'srflx']) {
      expect(validRtcSdp('$base$type raddr 192.168.1.5 rport 50000'), true);
    }
    for (final type in ['prflx', 'host raddr 10.1.1.1']) {
      expect(validRtcSdp('$base$type'), false);
    }
  });
  testWidgets('direct permission does not require credentials', (tester) async {
    locale.value = 'ro';
    RtcOptions? selected;
    await pumpScreen(
      tester,
      Builder(
        builder: (context) => Center(
          child: RBtn(
            text: 'Open',
            onTap: () => showGeneralDialog<void>(
              context: context,
              transitionDuration: Duration.zero,
              pageBuilder: (context, _, _) => RtcSettings(
                initial: null,
                apply: (v) async {
                  selected = v;
                },
              ),
            ),
          ),
        ),
      ),
      theme: Brightness.dark,
    );
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    expect(find.text(t('rtcDirectHint')), findsOneWidget);
    expect(tester.widget<RSwitch>(find.byType(RSwitch).last).value, true);
    expect(find.byType(EditableText), findsNothing);
    await tester.ensureVisible(find.text(t('mobileOn')));
    await tester.tap(find.text(t('mobileOn')));
    await tester.pumpAndSettle();
    expect(selected?.wifiHandover, isTrue);
    expect(tester.takeException(), isNull);
  });
  for (final theme in Brightness.values) {
    testWidgets(
      'Wi-Fi handover starts on and allows opting out on a small screen ($theme)',
      (tester) async {
        locale.value = 'ro';
        RtcOptions? selected;
        await pumpScreen(
          tester,
          Builder(
            builder: (context) => Center(
              child: RBtn(
                text: 'Open',
                onTap: () => showGeneralDialog<void>(
                  context: context,
                  transitionDuration: Duration.zero,
                  pageBuilder: (context, _, _) => RtcSettings(
                    initial: const RtcOptions.direct(),
                    apply: (v) async {
                      selected = v;
                    },
                  ),
                ),
              ),
            ),
          ),
          theme: theme,
        );
        tester.view.physicalSize = const Size(640, 1360);
        await tester.tap(find.text('Open'));
        await tester.pumpAndSettle();
        final handover = find.byType(RSwitch).last;
        expect(tester.widget<RSwitch>(handover).value, isTrue);
        await tester.ensureVisible(handover);
        await tester.tap(handover);
        await tester.pumpAndSettle();
        expect(tester.widget<RSwitch>(handover).value, isFalse);
        await tester.ensureVisible(find.text(t('save')));
        await tester.tap(find.text(t('save')));
        await tester.pumpAndSettle();
        expect(selected?.wifiHandover, false);
        expect(tester.takeException(), isNull);
      },
    );
  }
}
