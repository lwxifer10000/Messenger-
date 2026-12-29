import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ripplo/mesh/meshtastic.dart';
import 'package:ripplo/mesh/native_mesh_bridge.dart';
import 'package:ripplo/translations.dart';
import 'package:ripplo/ui/components/radio_alerts.dart';
import 'package:ripplo/ui/components/radio_atlas.dart';
import 'package:ripplo/ui/components/radio_health.dart';
import 'package:ripplo/ui/components/radio_history.dart';
import 'package:ripplo/ui/components/radio_layout.dart';
import 'package:ripplo/ui/shared_widgets.dart';
import '../support/fixtures.dart';
import '../support/pump_screen.dart';
import 'settings_view_golden_test.dart' show settingsScreen, openSettingsPanel;

class _Station extends MeshBridge {
  _Station(this.status);
  final LoraStatus status;
  int disconnects = 0;
  int scans = 0;
  List<LoraRadio> results = const [];
  final connections = <String>[];
  @override
  Future<List<LoraRadio>> loraScan() async {
    scans++;
    return results;
  }

  @override
  Future<void> loraConnect(String id) async => connections.add(id);

  @override
  Unsub on(String event, void Function(Map<String, Object?>) cb) => () {};
  @override
  Future<LoraStatus> loraStatus() async => status;
  @override
  Future<LoraInfo> loraInfo() async => LoraInfo.empty;
  @override
  Future<void> loraDisconnect() async {
    disconnects++;
  }

  @override
  Future<RadioSnapshot?> radioAtlas() async => null;
  @override
  Future<Map<String, Object?>> radioArchive([int? node]) async => {'items': []};
  @override
  Future<Map<String, Object?>> radioAlerts([
    Map<String, Object?>? policy,
  ]) async => {'mode': 'off', 'start': 1200, 'end': 480};
}

const _connected = LoraStatus(
  state: 'connected',
  radioName: 'Meshtastic',
  link: 'ble',
  selected: true,
  auto: true,
);
const _waiting = LoraStatus(
  state: 'waiting',
  radioName: 'Meshtastic',
  selected: true,
);
const _tools = ['atlasTitle', 'radioHealth', 'raTitle', 'archiveTitle'];

Future<_Station> _show(
  WidgetTester tester, {
  LoraStatus status = LoraStatus.off,
  String language = 'ro',
  Brightness theme = Brightness.dark,
  double width = 412,
}) async {
  final before = locale.value;
  addTearDown(() => locale.value = before);
  final s = scene('settings-network');
  locale.value = language;
  final controller = ScrollController();
  addTearDown(controller.dispose);
  final radio = _Station(status);
  await pumpScreen(
    tester,
    settingsScreen(s, theme, controller, radio: radio),
    theme: theme,
    scene: s,
  );
  tester.view.physicalSize = Size(width * 2, 1830);
  await tester.pumpAndSettle();
  await openSettingsPanel(tester, 'monitor');
  final diagnostics = find.byKey(const ValueKey('monitor.advanced'));
  expect(find.text(t('diagnose')), findsNothing);
  await tester.ensureVisible(diagnostics);
  await tester.pumpAndSettle();
  await tester.tap(diagnostics);
  await tester.pumpAndSettle();
  _link(tester, 'diagnose');
  await tester.tap(find.byKey(const ValueKey('settings.back')));
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(const ValueKey('settings.back')));
  await tester.pumpAndSettle();
  await openSettingsPanel(tester, 'radio');
  return radio;
}

void _link(WidgetTester tester, String key) {
  final label = find.text(t(key));
  final row = find.ancestor(of: label, matching: find.byType(RRow));
  expect(row, findsOneWidget);
  expect(tester.widget<RRow>(row).onTap, isNotNull);
  expect(tester.getSize(row).height, greaterThanOrEqualTo(48));
  expect(
    find.descendant(of: row, matching: find.byType(RIconFrame)),
    findsOneWidget,
  );
  expect(
    find.descendant(
      of: row,
      matching: find.byWidgetPredicate(
        (w) => w is Lucide && w.icon == LucideIcons.chevronRight,
      ),
    ),
    findsOneWidget,
  );
  expect(find.ancestor(of: label, matching: find.byType(RBtn)), findsNothing);
}

void main() {
  setUpAll(setUpGoldens);
  for (final theme in Brightness.values) {
    for (final online in [false, true]) {
      testWidgets('LoRa settings ${theme.name} connected=$online', (
        tester,
      ) async {
        await _show(
          tester,
          theme: theme,
          status: online ? _connected : LoraStatus.off,
        );
        for (final key in [
          if (online) ..._tools,
          if (online) ...['radioChat', 'channelsTitle', 'nodeDirectory'],
        ]) {
          _link(tester, key);
        }
        expect(
          find.text(t('loraDisconnect')),
          online ? findsOneWidget : findsNothing,
        );
        expect(
          find.text(t('loraSetup')),
          online ? findsNothing : findsOneWidget,
        );
        final viewport = tester.getRect(
          find.byType(SingleChildScrollView).first,
        );
        expect(viewport.top, greaterThanOrEqualTo(kSafeTop));
        expect(
          viewport.bottom,
          lessThan(
            tester.getTopLeft(find.text(t('settings')).last).dy -
                kTabPadY -
                kTabBarPad,
          ),
        );
        expect(tester.takeException(), isNull);
        await expectGolden(
          tester,
          'settings',
          online ? 'radio-connected' : 'radio',
          theme,
        );
      });
    }
  }

  testWidgets('English radio settings match the original screenshot language', (
    tester,
  ) async {
    await _show(tester, language: 'en', status: _connected);
    await expectGolden(tester, 'settings', 'radio-english', Brightness.dark);
  });

  testWidgets('the four radio rows open their respective screens', (
    tester,
  ) async {
    await _show(tester, language: 'en', status: _connected);
    for (final (label, type) in [
      ('radioHealth', RadioHealthView),
      ('raTitle', RadioAlertSettings),
      ('archiveTitle', RadioHistoryView),
      ('atlasTitle', RadioAtlas),
    ]) {
      await tester.tap(find.text(t(label)));
      await tester.pumpAndSettle();
      expect(find.byType(type), findsOneWidget);
      Navigator.of(tester.element(find.byType(type))).pop();
      await tester.pumpAndSettle();
    }
  });

  for (final theme in Brightness.values) {
    testWidgets('station picker refreshes without connecting, ${theme.name}', (
      tester,
    ) async {
      final radio = await _show(tester, theme: theme);
      expect(radio.scans, 0);
      await tester.tap(find.text(t('loraSetup')));
      await tester.pumpAndSettle();
      expect(find.text(t('loraNoRadios')), findsOneWidget);
      expect(radio.scans, 1);
      radio.results = const [
        LoraRadio(id: 'north', name: 'Cabana', link: 'ble'),
        LoraRadio(id: 'east', name: 'Refugiu', link: 'tcp'),
        LoraRadio(id: 'west', name: 'Stația de bază', link: 'usb'),
      ];
      await tester.tap(
        find.descendant(
          of: find.byType(RadioSheet),
          matching: find.text(t('refresh')),
        ),
      );
      await tester.pumpAndSettle();
      expect(radio.scans, 2);
      expect(radio.connections, isEmpty);
      final entries = tester.widgetList<REntry>(find.byType(REntry)).toList();
      expect(entries.map((r) => r.icon), [
        LucideIcons.bluetooth,
        LucideIcons.wifi,
        LucideIcons.usbPlug,
        LucideIcons.refreshCw,
      ]);
      await expectGolden(tester, 'meshtastic', 'setup', theme);
      await tester.tap(find.text('Refugiu'));
      await tester.pumpAndSettle();
      expect(radio.connections, ['east']);
      expect(find.byType(RadioSheet), findsNothing);
    });
  }

  testWidgets('one disconnect action while reconnecting', (tester) async {
    final radio = await _show(tester, status: _waiting);
    final button = find.text(t('loraDisconnect'));
    expect(button, findsOneWidget);
    await tester.tap(button);
    await tester.pump();
    expect(radio.disconnects, 1);
  });

  for (final language in ['ro', 'en']) {
    for (final width in [320.0, 360.0]) {
      testWidgets('LoRa rows fit $language at $width', (tester) async {
        await _show(tester, width: width, language: language, status: _connected);
        for (final key in _tools) {
          _link(tester, key);
          final label = tester.getRect(find.text(t(key)));
          expect(label.left, greaterThan(0));
          expect(label.right, lessThan(width - kPagePadX));
        }
        expect(tester.takeException(), isNull);
      });
    }
  }
}
