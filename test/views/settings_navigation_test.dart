import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ripplo/data/theme_language_prefs.dart';
import 'package:ripplo/mesh/native_mesh_bridge.dart';
import 'package:ripplo/services/power_mode.dart';
import 'package:ripplo/translations.dart';
import 'package:ripplo/ui/shared_widgets.dart';
import 'package:ripplo/ui/theme.dart';
import 'package:ripplo/ui/ui_request_state.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../support/fixtures.dart';
import '../support/pump_screen.dart';
import 'settings_view_golden_test.dart' show settingsScreen, openSettingsPanel;

class _Station extends MeshBridge {
  bool auto = false;
  @override
  Future<List<LoraRadio>> loraScan() async => [];
  @override
  Future<Map<String, Object?>> alertStatus({bool test = false, bool ro = false, bool preview = false}) async => {};
  @override
  Future<List<Map<String, Object?>>> getTransports() async => [
    {'name': 'broadcast', 'running': true},
  ];
  @override
  Future<({bool coded, bool extended})> getBleCaps() async =>
      (coded: false, extended: false);
  @override
  Future<String> getDiag() async => '';
  @override
  Future<LoraInfo> loraInfo() async => LoraInfo.empty;
  @override
  Future<bool> loraOnly() async => false;
  @override
  Unsub on(String event, void Function(Map<String, Object?>) cb) => () {};
  @override
  Future<LoraStatus> loraStatus() async => LoraStatus(state: 'off', auto: auto);
  @override
  Future<void> loraAuto(bool enabled) async {
    auto = enabled;
  }

  @override
  Future<Map<String, Object?>> backupStatus() async => {'enabled': false};
}

const _back = ValueKey('settings.back');
const _channel = MethodChannel('ripplo/mesh', JSONMethodCodec());

Future<void> _tap(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

Future<_Station> _show(
  WidgetTester tester,
  String lang,
  Brightness brightness, {
  Widget Function(Widget child)? wrap,
}) async {
  final before = locale.value;
  addTearDown(() => locale.value = before);
  final s = scene('settings-network');
  s.state.settings['dev'] = true;
  s.state.update.current = '0.66.106';
  locale.value = lang;
  final controller = ScrollController();
  addTearDown(controller.dispose);
  final station = _Station();
  await pumpScreen(
    tester,
    settingsScreen(s, brightness, controller, radio: station),
    wrap: wrap,
    theme: brightness,
    scene: s,
  );
  return station;
}

void main() {
  setUpAll(setUpGoldens);
  testWidgets('Notifications keep Buzz without floating chats', (tester) async {
    await _show(tester, 'ro', Brightness.dark);
    await openSettingsPanel(tester, 'alerts');
    expect(find.text('Buzz'), findsOneWidget);
    expect(find.text('Bule de chat'), findsNothing);
  });
  setUp(() => SharedPreferences.setMockInitialValues({}));
  testWidgets('one system back closes only the overlay above a panel', (
    tester,
  ) async {
    await _show(
      tester,
      'en',
      Brightness.light,
      wrap: (child) => PopScope(
        canPop: false,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop && ui.hasSheet) {
            ui.closeTop();
          }
        },
        child: child,
      ),
    );
    await openSettingsPanel(tester, 'privacy');
    ui.add = const AddRequest();
    await tester.pumpAndSettle();
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(ui.hasSheet, isFalse);
    expect(find.byKey(_back), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.byKey(_back), findsNothing);
  });
  for (final (lang, brightness) in [
    ('ro', Brightness.dark),
    ('en', Brightness.light),
  ]) {
    testWidgets(
      'open settings panels on a small Android screen and return ($lang)',
      (tester) async {
        await _show(tester, lang, brightness);
        await expectGolden(tester, 'settings', 'android-$lang', brightness);
        tester.view.physicalSize = const Size(640, 1360);
        tester.platformDispatcher.textScaleFactorTestValue = 1.4;
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('settings.advanced')), findsNothing);
        for (final hidden in ['calls','power','radio','atlas','developer','monitor']) {
          expect(find.byKey(ValueKey('settings.$hidden')), findsNothing);
        }
        for (final root in ['profile','privacy','chats','alerts','appearance','network','backup','about']) {
          expect(find.byKey(ValueKey('settings.$root')), findsOneWidget);
        }
        for (final panel in [
          'profile',
          'privacy',
          'chats',
          'alerts',
          'monitor',
          'advanced',
          'files',
          'appearance',
          'network',
          'radio',
          'power',
          'backup',
          'atlas',
          'about',
          'developer',
        ]) {
          await openSettingsPanel(tester, panel);
          expect(tester.takeException(), isNull, reason: panel);
          if (panel == 'atlas') {
            final map = find.byKey(const ValueKey('atlas-settings-map'));
            expect(map, findsOneWidget);
            expect(find.text(lang == 'ro' ? 'Hărți offline' : 'Offline maps'), findsOneWidget);
            await tester.drag(map, const Offset(45, 0));
            await tester.pumpAndSettle();
            expect(tester.takeException(), isNull);
          }
          if (panel == 'about') {
            expect(find.text('0.66.106'), findsOneWidget);
          }
          if (panel == 'developer') {
            expect(find.text('broadcast'), findsOneWidget);
          }
          if (panel == 'privacy') expect(find.text(t('relayOnly')), findsOneWidget);
          if (panel == 'monitor') {
            final diagnostics = find.byKey(const ValueKey('monitor.advanced'));
            expect(find.text(t('diagnose')), findsNothing);
            await tester.ensureVisible(diagnostics);
            await tester.pumpAndSettle();
            await tester.tap(diagnostics);
            await tester.pumpAndSettle();
            expect(find.text(t('diagnose')), findsOneWidget);
          }
          final depth = switch (panel) {
            'radio' => 3,
            'power' || 'developer' || 'files' || 'monitor' || 'advanced' || 'atlas' => 2,
            _ => 1,
          };
          for (var level = depth; level > 0; level--) {
            await tester.binding.handlePopRoute();
            await tester.pumpAndSettle();
            expect(find.byKey(_back), level == 1 ? findsNothing : findsOneWidget, reason: panel);
          }
        }
      },
    );
  }
  testWidgets('appearance and language survive preference reload', (
    tester,
  ) async {
    await _show(tester, 'en', Brightness.dark);
    await openSettingsPanel(tester, 'appearance');
    await _tap(tester, find.text(t('mode_light')));
    await _tap(tester, find.text('120%'));
    final accent = kAccents.last;
    await _tap(
      tester,
      find.byWidgetPredicate((w) => w is RSwatch && w.label == accent),
    );
    await _tap(tester, find.text('Română'));
    final prefs = await Prefs.load();
    final restored = await ThemeController.load(prefs);
    expect(restored.mode, 'light');
    expect(restored.textPercent, 120);
    expect(restored.accent, accent.toLowerCase());
    expect(prefs.lang, 'ro');
  });
  testWidgets(
    'radio reads back discovery status and native power mode is saved',
    (tester) async {
      var power = 'balanced';
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(_channel, (
        call,
      ) async {
        if (call.method == 'setPowerMode') {
          power = call.arguments['mode'] as String;
        }
        return {'mode': power};
      });
      final radio = await _show(tester, 'en', Brightness.dark);
      await openSettingsPanel(tester, 'radio');
      await _tap(tester, find.text(t('loraSetup')));
      await _tap(tester, find.byType(RSwitch));
      expect(radio.auto, isTrue);
      expect(tester.widget<RSwitch>(find.byType(RSwitch)).value, isTrue);
      Navigator.of(tester.element(find.byType(RSwitch))).pop();
      await tester.pumpAndSettle();
      await _tap(tester, find.byKey(_back));
      await _tap(tester, find.byKey(_back));
      await openSettingsPanel(tester, 'power');
      await _tap(tester, find.text(t('power_saver')));
      expect(await PowerModeService().read(), PowerMode.saver);
      await _tap(tester, find.byKey(_back));
      expect(find.text(t('power_saver')), findsOneWidget);
    },
  );
  testWidgets('power write errors reach the settings panel', (tester) async {
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(_channel, (
      call,
    ) async {
      throw PlatformException(code: 'cannot-save');
    });
    await expectLater(
      PowerModeService().write(PowerMode.saver),
      throwsA(isA<PlatformException>()),
    );
  });
}
