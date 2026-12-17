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
      await tester.tap(find.byType(RSwitch));
      await tester.pumpAndSettle();
      expect(find.byType(EditableText), findsNWidgets(3));
      expect(
        tester
            .widgetList<EditableText>(find.byType(EditableText))
            .last
            .obscureText,
        true,
      );
      await tester.tap(find.text(t('mobileOn')));
      await tester.pumpAndSettle();
      expect(find.text(t('rtcInvalid')), findsOneWidget);
      expect(selected, isNull);
      expect(tester.takeException(), isNull);
    },
  );
}
