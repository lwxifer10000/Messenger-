import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:ripplo/crypto/contact_card_codec.dart';
import 'package:ripplo/data/theme_language_prefs.dart';
import 'package:ripplo/translations.dart';
import 'package:ripplo/ui/components/add_contact_sheet.dart';
import 'package:ripplo/ui/components/rtc_settings.dart';
import 'package:ripplo/ui/shared_widgets.dart';
import 'package:ripplo/ui/theme.dart';
import 'package:ripplo/simplex/rtc.dart';
import 'package:ripplo/services/app_updater.dart';
import 'crypto_test.dart' show makeLink;
import 'support/pump_screen.dart';
import 'support/fixtures.dart';
import 'views/settings_view_golden_test.dart' show settingsScreen;

void main() {
  setUpAll(setUpGoldens);
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('reading size persists and composes with the system scaler', () async {
    final theme = await ThemeController.load(
      Prefs(theme: {'textPercent': 999}),
    );
    const system = TextScaler.linear(1.2);
    expect(theme.readingScaler(system), same(system));
    theme.setTextPercent(125);
    theme.setTextPercent(-1);
    theme.setAccent('#ea6a5f');
    await Future<void>.delayed(Duration.zero);
    final restored = await ThemeController.load();
    expect(restored.textPercent, 125);
    expect(restored.readingScaler(system).scale(20), closeTo(30, 0.001));
    restored.setTextPercent(100);
    await Future<void>.delayed(Duration.zero);
    expect((await ThemeController.load()).textPercent, 100);
  });

  for (final lang in ['ro', 'en']) {
    testWidgets('settings at 140% on 320dp, relay order ($lang)', (
      tester,
    ) async {
      final s = scene('settings-network');
      locale.value = lang;
      final controller = ScrollController();
      addTearDown(controller.dispose);
      final appearance = ThemeController();
      await pumpScreen(
        tester,
        settingsScreen(
          s,
          Brightness.dark,
          controller,
          offlinePreview: 3,
          appearance: appearance,
        ),
        theme: Brightness.dark,
        scene: s,
        wrap: (body) => ListenableBuilder(
          listenable: appearance,
          builder: (context, _) => MediaQuery(
            data: MediaQuery.of(context).copyWith(
              textScaler: appearance.readingScaler(
                MediaQuery.textScalerOf(context),
              ),
            ),
            child: body,
          ),
        ),
      );
      tester.view.physicalSize = const Size(640, 1360);
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('140%'));
      await tester.tap(find.text('140%'));
      await tester.pumpAndSettle();
      expect(appearance.textPercent, 140);
      double top(String key) => tester.getTopLeft(find.text(t(key)).first).dy;
      expect(top('mobileFallback'), lessThan(top('backgroundRelay')));
      expect(top('backgroundRelay'), lessThan(top('connected')));
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets(
    'paste a complete message, reject an installation URL and a damaged invitation',
    (tester) async {
      final s = scene('addcontact-code');
      locale.value = 'ro';
      await pumpScreen(
        tester,
        AddContactSheet(state: s.state, inviteLink: () => fixtureMyLink),
        theme: Brightness.dark,
        scene: s,
      );
      await tester.tap(find.text(t('pasteLink')));
      await tester.pumpAndSettle();
      final source = makeLink('Mara');
      final uri = shareInviteLink(source.link);
      final field = find.byType(TextField);
      RBtn add() => tester.widget<RBtn>(
        find.ancestor(of: find.text(t('add')), matching: find.byType(RBtn)),
      );
      for (final value in [
        '$projectUrl/releases',
        uri.substring(0, uri.length - 2),
      ]) {
        await tester.enterText(field, value);
        await tester.pump();
        expect(find.text(t('err_bad_link')), findsOneWidget);
        expect(add().onTap, isNull);
      }
      await tester.enterText(field, '${t('inviteShareText')}\n$uri');
      await tester.pump();
      expect(find.text('Mara'), findsOneWidget);
      expect(add().onTap, isNotNull);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'forgetting call settings requires confirmation and can be cancelled',
    (tester) async {
      int calls = 0;
      await pumpScreen(
        tester,
        RtcSettings(
          initial: const RtcOptions.direct(),
          apply: (options) async {
            calls++;
          },
        ),
        theme: Brightness.dark,
      );
      await tester.tap(find.text(t('rtcStop')));
      await tester.pumpAndSettle();
      expect(find.text(t('rtcForgetHint')), findsOneWidget);
      await tester.tap(find.text(t('cancel')));
      await tester.pumpAndSettle();
      expect(calls, 0);
      expect(find.text(t('rtcStop')), findsOneWidget);
    },
  );
}
