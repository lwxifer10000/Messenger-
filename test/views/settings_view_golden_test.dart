import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ripplo/translations.dart';
import 'package:ripplo/mesh/native_mesh_bridge.dart' as bridge;
import 'package:ripplo/ui/theme.dart';
import 'package:ripplo/ui/components/scene_background.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:ripplo/ui/shared_widgets.dart';
import 'package:ripplo/ui/views/settings_view.dart';

import '../support/fixtures.dart';
import '../support/pump_screen.dart';

class FakeMesh implements bridge.Mesh {
  @override
  bool get isNative => false;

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
  bridge.Unsub on(String event, void Function(Map<String, Object?>) cb) =>
      () {};

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Widget settingsScreen(
  Scene s,
  Brightness theme,
  ScrollController controller, {
  bridge.MeshBridge? radio,
  ThemeController? appearance,
  int? offlinePreview,
}) => Stack(
  fit: StackFit.expand,
  children: [
    SettingsView(
      state: s.state,
      mesh: radio ?? FakeMesh(),
      controller: controller,
      android: radio != null,
      offlinePreview: offlinePreview,
      theme:
          appearance ??
          ThemeController(
            mode: theme.name,
            accent: s.accent,
            gradient: s.gradient,
          ),
    ),
    RTabBar(
      current: 'settings',
      onSelect: (_) {},
      items: [
        RTabItem(
          path: 'chats',
          icon: LucideIcons.messageCircle,
          label: t('chats'),
        ),
        RTabItem(path: 'calls', icon: LucideIcons.phone, label: t('callsTab')),
        RTabItem(
          path: 'people',
          icon: LucideIcons.users,
          label: t('contactsTab'),
        ),
        RTabItem(
          path: 'settings',
          icon: LucideIcons.settings,
          label: t('settings'),
        ),
      ],
    ),
  ],
);

Future<void> openSettingsPanel(WidgetTester tester, String panel) async {
  const parents = {
    'monitor': 'privacy', 'advanced': 'network', 'radio': 'advanced',
    'power': 'network', 'atlas': 'chats',
    'developer': 'about', 'files': 'chats',
  };
  final entry = find.byKey(ValueKey('settings.$panel'));
  if (entry.evaluate().isEmpty && parents.containsKey(panel)) {
    await openSettingsPanel(tester, parents[panel]!);
  }
  expect(entry, findsOneWidget);
  await tester.ensureVisible(entry);
  await tester.pumpAndSettle();
  await tester.tap(entry);
  await tester.pumpAndSettle();
  expect(find.byKey(const ValueKey('settings.back')), findsOneWidget);
}

Future<void> loadMonoFont() async {
  final f = [
    File('/usr/share/fonts/TTF/DejaVuSansMono.ttf'),
    File('/usr/share/fonts/noto/NotoSansMono-Regular.ttf'),
  ].where((f) => f.existsSync()).firstOrNull;
  if (f == null) return;
  final loader = FontLoader('monospace')
    ..addFont(Future.value(ByteData.sublistView(f.readAsBytesSync())));
  await loader.load();
}

void main() {
  setUpAll(() async {
    await setUpGoldens();
    await loadMonoFont();
  });
  testWidgets(
    'appearance separates language, mode, accent and the three scene collections',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final s = scene('settings-appearance');
      final controller = ScrollController();
      final th = ThemeController();
      addTearDown(controller.dispose);
      addTearDown(th.dispose);
      await pumpScreen(
        tester,
        settingsScreen(s, Brightness.dark, controller, appearance: th),
        theme: Brightness.dark,
        scene: s,
      );
      await openSettingsPanel(tester, 'appearance');
      final previous = locale.value;
      addTearDown(() => locale.value = previous);
      await tester.tap(find.text('Română'));
      await tester.pumpAndSettle();
      expect(locale.value, 'ro');
      await expectGolden(tester, 'settings', 'appearance-ro', Brightness.dark);
      for (final key in ['language', 'displayTheme', 'accent', 'background']) {
        expect(find.text(t(key)), findsOneWidget);
      }
      for (final (category, art) in [
        ('artStill', BackdropArt.jade),
        ('artAnimated', BackdropArt.forest),
        ('artUltra', BackdropArt.orbit),
      ]) {
        for (final key in [category, art.label]) {
          expect(find.text('${t(category)} · 20'), findsNothing);
          final label = find.text(t(key));
          expect(label, findsOneWidget);
          await tester.ensureVisible(label);
          await tester.pumpAndSettle();
          await tester.tap(label);
          await tester.pumpAndSettle();
        }
        expect(th.art, art);
        if (art == BackdropArt.orbit) {
          await tester.ensureVisible(find.byKey(ValueKey(art)));
          await tester.pumpAndSettle();
          await expectGolden(tester, 'settings', 'orbit-ro', Brightness.dark);
        }
        expect(tester.takeException(), isNull);
      }
    },
  );
  for (final name in const [
    'settings-top',
    'settings-top-accent',
    'settings-appearance',
    'settings-network',
    'settings-security',
    'settings-updates',
    'settings-about',
    'settings-dev',
  ]) {
    for (final theme in Brightness.values) {
      testWidgets('$name ${theme.name}', (tester) async {
        final s = scene(name);
        final controller = ScrollController();
        addTearDown(controller.dispose);
        await pumpScreen(
          tester,
          settingsScreen(s, theme, controller),
          theme: theme,
          scene: s,
        );
        await tester.pump(const Duration(milliseconds: 100));
        final panel = const {
          'settings-appearance': 'appearance',
          'settings-network': 'network',
          'settings-security': 'privacy',
          'settings-updates': 'about',
          'settings-about': 'about',
          'settings-dev': 'developer',
        }[name];
        if (panel != null) {
          await openSettingsPanel(tester, panel);
          if (name == 'settings-about') {
            await tester.ensureVisible(find.text('AGPL-3.0'));
            await tester.pumpAndSettle();
          }
        }
        await expectGolden(tester, s.screen, s.variant, theme);
      });
    }
  }
}
