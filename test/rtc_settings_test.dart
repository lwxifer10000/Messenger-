import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ripplo/simplex/rtc.dart';
import 'package:ripplo/translations.dart';
import 'package:ripplo/ui/components/rtc_settings.dart';
import 'package:ripplo/ui/shared_widgets.dart';
import 'support/pump_screen.dart';

void main() {
  setUpAll(setUpGoldens);
  test('TURN settings reject invalid hosts and credentials', () {
    for (final host in [
      'a@relay.org:443',
      'relay.org:0',
      'turn:relay.org:443',
      'relay.org:65536',
      'relay.org:443?transport=udp',
    ]) {
      expect(() => RtcOptions.turn(host, 'a', 'b'), throwsFormatException);
    }
    expect(
      () => RtcOptions.turn('turn.example.org:443', '', 'b'),
      throwsFormatException,
    );
    expect(
      RtcOptions.turn('turn.example.org:443', 'user', 'pass').relayOnly,
      isTrue,
    );
  });
  test('direct and TURN default to handover for new and legacy settings', () {
    for (final config in [
      const RtcOptions.direct(),
      RtcOptions.turn('turn.example.org:443', 'user', 'pass'),
    ]) {
      expect(config.wifiHandover, isTrue);
      final saved = config.toStored();
      expect(saved['wifiHandover'], isTrue);
      final restored = RtcOptions.fromStored(saved..remove('wifiHandover'));
      expect(restored.wifiHandover, isTrue);
      expect(restored.relayOnly, config.relayOnly);
      expect(restored.values, config.values);
      expect(
        RtcOptions.fromStored({...saved, 'wifiHandover': 'bad'}).wifiHandover,
        isFalse,
      );
    }
  });

  test('direct and TURN opt-out remains explicit through repeated saves', () {
    for (final config in [
      const RtcOptions.direct(wifiHandover: false),
      RtcOptions.turn(
        'turn.example.org:443',
        'user',
        'pass',
        wifiHandover: false,
      ),
    ]) {
      final saved = config.toStored();
      expect(saved['wifiHandover'], false);
      expect(RtcOptions.fromStored(saved).toStored(), saved);
    }
  });

  testWidgets(
    'direct disclosure and invalid TURN never save a direct configuration',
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
      await tester.tap(find.byType(RSwitch).first);
      await tester.pumpAndSettle();
      expect(find.byType(EditableText), findsNWidgets(3));
      expect(tester.widget<RSwitch>(find.byType(RSwitch).last).value, true);
      expect(
        tester
            .widgetList<EditableText>(find.byType(EditableText))
            .last
            .obscureText,
        true,
      );
      await tester.ensureVisible(find.text(t('mobileOn')));
      await tester.tap(find.text(t('mobileOn')));
      await tester.pumpAndSettle();
      expect(find.text(t('rtcInvalid')), findsOneWidget);
      expect(selected, isNull);
      expect(tester.takeException(), isNull);
    },
  );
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
        expect(selected?.relayOnly, false);
        expect(tester.takeException(), isNull);
      },
    );
  }
}
