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
import 'views/settings_view_golden_test.dart'
    show settingsScreen, openSettingsPanel;

void main() {
  setUpAll(setUpGoldens);
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('old size override is dropped when saving the appearance', () async {
    final theme = await ThemeController.load(
      Prefs(theme: {'textPercent': 140}),
    );
    theme.setAccent('#ea6a5f');
    await Future<void>.delayed(Duration.zero);
    final saved = (await Prefs.load()).theme;
    expect(saved, isNot(contains('textPercent')));
    expect(saved.values, contains('#ea6a5f'));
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
      );
      tester.platformDispatcher.textScaleFactorTestValue = 1.4;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      tester.view.physicalSize = const Size(640, 1360);
      await tester.pumpAndSettle();
      expect(find.text('140%'), findsNothing);
      await openSettingsPanel(tester, 'network');
      double top(String key) => tester.getTopLeft(find.text(t(key)).first).dy;
      expect(top('mobileFallback'), lessThan(top('nostrTransport')));
      expect(find.text(t('backgroundRelay')), findsNothing);
      expect(find.text(t('relayHint')), findsNothing);
      expect(find.text(t('mobileCount', {'n': 3})), findsNWidgets(3));
      Rect switchRect(String key) => tester.getRect(
        find.descendant(
          of: find
              .ancestor(of: find.text(t(key)), matching: find.byType(RRow))
              .first,
          matching: find.byType(RSwitch),
        ),
      );
      for (final icon in [
        LucideIcons.simplexChat,
        LucideIcons.nostrRelays,
        LucideIcons.bramblePeers,
        LucideIcons.torLayers,
      ]) {
        expect(
          find.byWidgetPredicate((w) => w is Lucide && w.icon == icon),
          findsOneWidget,
        );
        final bounds = LucidePainter.pathOf(icon).getBounds();
        expect(bounds.isEmpty, isFalse);
        expect(const Rect.fromLTWH(0, 0, 24, 24).intersect(bounds), bounds);
      }
      final primary = switchRect('mobileFallback');
      var previous = primary;
      for (final key in [
        'nostrTransport',
        'brambleTransport',
        'onionTransport',
      ]) {
        final backup = switchRect(key);
        expect(backup.size, primary.size);
        expect(backup.left, primary.left);
        expect(backup.top, greaterThan(previous.bottom));
        previous = backup;
      }
      expect(top('onionTransport'), lessThan(top('diagnose')));
      expect(find.text(t('connected')), findsNothing);
      expect(find.text(t('noNeighbors')), findsNothing);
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
