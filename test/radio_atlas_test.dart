import 'dart:async';
import 'dart:io';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ripplo/mesh/meshtastic.dart';
import 'package:ripplo/mesh/native_mesh_bridge.dart';
import 'package:ripplo/ui/components/offline_atlas.dart';
import 'package:ripplo/ui/components/radio_atlas.dart';
import 'package:ripplo/ui/components/radar.dart';
import 'package:ripplo/ui/components/friend_dial.dart';
import 'package:ripplo/translations.dart';
import 'package:ripplo/ui/shared_widgets.dart';
import 'support/pump_screen.dart';

final now = DateTime(2026, 1, 14, 15, 20).millisecondsSinceEpoch;

class Station implements Mesh, AtlasRadio {
  bool enabled = true, offline = false;
  String? position = 'geo:45.646,25.603';
  void Function(Map<String, Object?>)? event;
  @override
  Unsub on(String name, void Function(Map<String, Object?>) cb) {
    expect(name, 'lora');
    event = cb;
    return () => event = null;
  }

  @override
  Future<RadioSnapshot?> radioAtlas() async => offline
      ? null
      : RadioSnapshot({
          'enabled': enabled,
          'self': 42,
          'session': 'radio',
          'messages': [],
          'channels': [],
          'nodes': {
            '42': {
              'name': 'Cabana',
              'geo': 'geo:45.521,25.582',
              'fixAt': now - 80000,
              'battery': 101,
            },
            '123': {
              'name': 'Ioana',
              'geo': position,
              'fixAt': now - 90000,
              'altitude': 634,
              'battery': 76,
              'voltage': 4.03,
              'temperature': -2.5,
              'humidity': 58.5,
              'pressure': 942.25,
              'uptime': 54321,
              'metricsAt': now,
              'environmentAt': now,
              'utilization': 6.2,
              'airTx': .82,
              'hops': 1,
              'samples': [
                for (final (i, rx) in [
                  -88,
                  -90,
                  -97,
                  -96,
                  -95,
                  -98,
                  -97,
                  -91,
                  -93,
                  -86,
                  -84,
                  -87,
                  -91,
                  -89,
                  -87,
                  -85,
                ].indexed)
                  [now - (16 - i) * 60000, rx, (rx + 91) * .7 + (i % 3) * 1.5],
              ],
            },
            '124': {
              'name': 'Radu',
              'geo': 'geo:45.577,25.43',
              'fixAt': now - 8000000,
            },
            '125': {
              'name': 'Mara',
              'geo': 'geo:45.616,25.74',
              'fixAt': now - 90000,
            },
            '127': {'name': 'Dan'},
          },
        });
  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

void main() {
  setUpAll(setUpGoldens);
  late OfflineAtlas atlas;
  setUpAll(() async {
    atlas = OfflineAtlas.decode(
      ByteData.sublistView(await File('assets/maps/earth.bin').readAsBytes()),
    );
  });
  test('bundled map, projection and dateline crossing', () {
    expect(atlas.placeCount, greaterThan(25000));
    expect(() => OfflineAtlas.decode(ByteData(4)), throwsFormatException);
    final a = projectPoint(45, 179.9), b = projectPoint(45, -179.9);
    final camera = AtlasCamera.fit([a, b]);
    expect(camera.zoom, greaterThan(9));
    expect(camera.offset(a).distance, lessThan(100));
    expect(camera.offset(b).distance, lessThan(100));
    final offset = camera.offset(a);
    expect(
      (camera.move(offset, offset, 2).offset(a) - offset).distance,
      lessThan(.001),
    );
    expect(projectPoint(90, 180).dy.isFinite, isTrue);
  });
  test('fit keeps points in both hemispheres on the map', () {
    final nodes = [
      projectPoint(44.43, 26.1),
      projectPoint(-41.3, 174.77),
      projectPoint(-33.9, -70.6),
    ];
    final camera = AtlasCamera.fit(nodes);
    for (final n in nodes) {
      expect(camera.offset(n).dx.abs(), lessThan(100));
      expect(camera.offset(n).dy.abs(), lessThan(100));
    }
  });

  test(
    'local trail accepts WGS84 and rejects invalid points and remote references',
    () {
      final route = LocalTrails.parse(
        '{"type":"FeatureCollection","features":[{"type":"Feature","geometry":{"type":"LineString","coordinates":[[25,45,300],[26,46]]}}]}',
      );
      expect(route.lines.single.first, projectPoint(45, 25));
      expect(
        () => LocalTrails.parse(
          '{"type":"LineString","coordinates":[[0,92],[26,46]]}',
        ),
        throwsFormatException,
      );
      expect(
        () =>
            LocalTrails.parse('{"type":"url","url":"https://example.invalid"}'),
        throwsFormatException,
      );
      expect(() => LocalTrails.parse(' ' * 2097153), throwsFormatException);
    },
  );
  test('sample limits, missing fields and invalid measurements', () {
    final node = MeshNode(123, {
      'samples': [
        [1, null, 3],
        [2, -98, null],
        [3, -204, 300],
        [4, null, null],
        [5],
      ],
    });
    expect(node.samples, hasLength(2));
    expect(node.samples.first.rssi, isNull);
    expect(node.samples.last.snr, isNull);
    final history = MeshNode(123, {
      'samples': [
        for (int i = 1; i <= 60; i++) [i, -85, 8.5],
      ],
    });
    expect(history.samples, hasLength(32));
    expect(history.samples.first.time, 29);
  });

  const gps = MethodChannel('messenger/chat_location');
  final calls = <String>[];
  setUp(() {
    locale.value = 'ro';
    calls.clear();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(gps, (call) async {
          calls.add(call.method);
          return switch (call.method) {
            'current' => [45.56, 25.54, 8.0],
            'startCompass' => true,
            _ => null,
          };
        });
  });
  tearDown(
    () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(gps, null),
  );
  Future<void> open(
    WidgetTester tester,
    Station radio, {
    Brightness mode = Brightness.dark,
  }) async {
    await pumpScreen(
      tester,
      RadioAtlas(radio, base: atlas),
      theme: mode,
      nowMs: now,
    );
    await tester.pumpAndSettle();
  }

  testWidgets('landscape retains working map recenter after zoom', (
    tester,
  ) async {
    await open(tester, Station());
    tester.view.physicalSize = const Size(1480, 680);
    await tester.pumpAndSettle();
    double zoom() =>
        (tester
                    .widget<CustomPaint>(
                      find.byWidgetPredicate(
                        (w) => w is CustomPaint && w.painter is AtlasPainter,
                      ),
                    )
                    .painter
                as AtlasPainter)
            .camera
            .zoom;
    final initial = zoom();
    await tester.tap(find.text('+'));
    await tester.pumpAndSettle();
    expect(zoom(), greaterThan(initial));
    final reset = find.byWidgetPredicate(
      (w) => w is RIconBtn && w.label == t('atlasCenter'),
    );
    await tester.ensureVisible(reset);
    await tester.pumpAndSettle();
    await tester.tap(reset);
    await tester.pumpAndSettle();
    expect(zoom(), closeTo(initial, .001));
    expect(calls, isEmpty);
  });

  testWidgets('map and signal graphs stay local and honor disconnect', (
    tester,
  ) async {
    final radio = Station();
    await open(tester, radio);
    expect(find.text('Pe hartă 4 · Noduri 5'), findsOneWidget);
    expect(calls, isEmpty);
    await expectGolden(tester, 'meshtastic', 'atlas', Brightness.dark);
    await tester.tap(find.text(t('atlasStats')));
    await tester.pumpAndSettle();
    expect(find.text('RSSI'), findsOneWidget);
    expect(find.text('SNR'), findsOneWidget);
    expect(find.text('76%'), findsWidgets);
    await expectGolden(tester, 'meshtastic', 'metrics', Brightness.dark);
    await tester.drag(find.byType(ListView), const Offset(0, -500));
    await tester.pumpAndSettle();
    expect(find.text('-2.5 °C'), findsOneWidget);
    expect(calls, isEmpty);
    radio.event!({'state': 'off'});
    await tester.pumpAndSettle();
    expect(find.text('RSSI'), findsNothing);
    expect(find.text(t('atlasConnect')), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    expect(radio.event, isNull);
  });
  testWidgets('map marker selection, pan and zoom never request GPS', (
    tester,
  ) async {
    await open(tester, Station());
    final finder = find.byKey(const Key('atlasCanvas'));
    AtlasPainter map() =>
        tester
                .widget<CustomPaint>(
                  find
                      .descendant(
                        of: finder,
                        matching: find.byType(CustomPaint),
                      )
                      .first,
                )
                .painter!
            as AtlasPainter;
    final mara = map().pins.firstWhere((p) => p.name == 'Mara');
    await tester.tapAt(
      tester.getCenter(finder) + map().camera.offset(mara.point),
    );
    await tester.pumpAndSettle();
    expect(map().selected, 125);
    final old = map().camera;
    await tester.timedDrag(
      finder,
      const Offset(85, 0),
      const Duration(milliseconds: 350),
    );
    await tester.pumpAndSettle();
    expect(map().camera.center.dx, lessThan(old.center.dx));
    await tester.timedDrag(
      finder,
      const Offset(0, 85),
      const Duration(milliseconds: 350),
    );
    await tester.pumpAndSettle();
    expect(map().camera.center.dy, lessThan(old.center.dy));
    await tester.tap(find.text('+'));
    await tester.pumpAndSettle();
    expect(map().camera.zoom, greaterThan(old.zoom));
    expect(calls, isEmpty);
  });

  testWidgets('backgrounding the atlas cancels GPS and discards a late fix', (
    tester,
  ) async {
    final fix = Completer<List<num>>();
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(gps, (
      call,
    ) async {
      calls.add(call.method);
      if (call.method == 'current') return fix.future;
      return null;
    });
    await open(tester, Station());
    await tester.tap(find.text(t('atlasFix')));
    await tester.pump();
    expect(calls, ['current']);
    for (final state in [
      AppLifecycleState.inactive,
      AppLifecycleState.hidden,
      AppLifecycleState.paused,
      AppLifecycleState.hidden,
      AppLifecycleState.inactive,
      AppLifecycleState.resumed,
    ]) {
      tester.binding.handleAppLifecycleStateChanged(state);
      await tester.pump();
    }
    fix.complete([45.56, 25.54, 8.0]);
    await tester.pumpAndSettle();
    expect(calls, ['current', 'cancel']);
    expect(find.textContaining('km · '), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'LoRa needle tracks a moving station and drops a missing position',
    (tester) async {
      final radio = Station();
      await open(tester, radio);
      await tester.tap(find.text(t('atlasFix')));
      await tester.pumpAndSettle();
      await tester.tap(find.text(t('atlasRadar')));
      await tester.pumpAndSettle();
      FriendDial dial() => tester.widget<FriendDial>(find.byType(FriendDial));
      expect(dial().selected, radioId(123));
      expect(
        dial().pins.firstWhere((p) => p.id == radioId(123)).bearing.degrees,
        inInclusiveRange(10, 45),
      );
      radio.position = 'geo:45.56,25.56';
      radio.event!({'state': 'connected'});
      await tester.pump(const Duration(seconds: 1));
      await tester.pumpAndSettle();
      expect(
        dial().pins.firstWhere((p) => p.id == radioId(123)).bearing.degrees,
        closeTo(90, 1),
      );
      await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
        'messenger/chat_location',
        const StandardMethodCodec().encodeMethodCall(
          const MethodCall('heading', 60.0),
        ),
        (_) {},
      );
      await tester.pumpAndSettle();
      expect(find.text(t('needleRight', {'angle': 30})), findsOneWidget);
      radio.position = null;
      radio.event!({'state': 'connected'});
      await tester.pump(const Duration(seconds: 1));
      await tester.pumpAndSettle();
      expect(dial().pins, isEmpty);
      expect(
        find.descendant(
          of: find.byType(ChatRadar),
          matching: find.text(t('atlasNoPoint')),
        ),
        findsOneWidget,
      );
      await tester.pump(const Duration(seconds: 4));
      await tester.pumpAndSettle();
      expect(calls.where((c) => c == 'current'), hasLength(2));
      radio.event!({'state': 'off'});
      await tester.pumpAndSettle();
      expect(find.byType(ChatRadar), findsNothing);
      expect(calls.last, 'stopCompass');
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets('GPS button supplies compass locally without a second fix', (
    tester,
  ) async {
    await open(tester, Station());
    await tester.tap(find.text(t('atlasFix')));
    await tester.pumpAndSettle();
    expect(calls, ['current']);
    expect(find.textContaining('km · '), findsWidgets);
    await tester.tap(find.text(t('atlasRadar')));
    await tester.pumpAndSettle();
    expect(find.byType(ChatRadar), findsOneWidget);
    expect(calls, ['current', 'startCompass']);
    await tester.tap(find.text('Radar'));
    await tester.pumpAndSettle();
    expect(find.textContaining(t('radius')), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    await tester.pump();
    expect(calls.last, 'stopCompass');
  });
  testWidgets(
    'map works without a station and hides automatic radio positions',
    (tester) async {
      final radio = Station()..offline = true;
      await open(tester, radio, mode: Brightness.light);
      expect(find.byKey(const Key('atlasCanvas')), findsOneWidget);
      expect(find.text(t('atlasConnect')), findsOneWidget);
      await tester.tap(find.text('+'));
      await tester.pumpAndSettle();
      radio
        ..offline = false
        ..enabled = false;
      radio.event!({'state': 'connected'});
      await tester.pump(const Duration(seconds: 1));
      await tester.pumpAndSettle();
      expect(find.text('Pe hartă 0 · Noduri 5'), findsOneWidget);
      expect(find.text(t('atlasRadar')), findsNothing);
      expect(calls, isEmpty);
    },
  );
}
