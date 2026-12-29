import 'package:ripplo/ui/components/chat_live_session.dart';
import 'package:ripplo/ui/components/offline_atlas.dart';
import 'dart:io';
import 'dart:ui' as ui;
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ripplo/core/app_instances.dart' as api;
import 'package:ripplo/core/app_state.dart';
import 'package:ripplo/crypto/database_vault.dart';
import 'package:ripplo/data/app_database.dart';
import 'package:ripplo/mesh/internet_routes.dart';
import 'package:ripplo/mesh/native_mesh_bridge.dart' as bridge;
import 'package:ripplo/translations.dart';
import 'package:ripplo/ui/views/conversation_view.dart';
import 'package:ripplo/ui/views/nearby_people_view.dart';
import 'package:ripplo/services/street_route.dart';
import '../services/sec_mesh.dart';
import '../support/fixtures.dart';
import '../support/pump_screen.dart';
import 'people_view_golden_test.dart' show peopleScreen;

const frames = String.fromEnvironment('LIVE_FRAMES');
Future<void> capture(
  WidgetTester tester,
  GlobalKey key,
  String name,
  int i,
) async {
  if (frames.isEmpty) return;
  await tester.runAsync(() async {
    final image =
        await (key.currentContext!.findRenderObject()! as RenderRepaintBoundary)
            .toImage(pixelRatio: 1.5);
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    await File('$frames/$name$i.png').writeAsBytes(bytes!.buffer.asUint8List());
    image.dispose();
  });
}

void animate(WidgetTester tester) {
  tester.platformDispatcher.accessibilityFeaturesTestValue =
      const FakeAccessibilityFeatures(disableAnimations: false);
}

void main() {
  setUpAll(setUpGoldens);
  setUp(() {
    final old = locale.value;
    locale.value = 'ro';
    addTearDown(() => locale.value = old);
  });
  test('route validates geometry and extracts distance and street names', () {
    final line = {
      'type': 'LineString',
      'coordinates': [
        [26.1, 44.4],
        [26.11, 44.41],
      ],
    };
    final data = {
      'code': 'Ok',
      'routes': [
        {
          'geometry': line,
          'distance': 1490,
          'legs': [
            {
              'steps': [
                {
                  'maneuver': {'type': 'turn', 'modifier': 'right'},
                  'name': 'Strada Florilor',
                  'distance': 115,
                },
              ],
            },
          ],
        },
      ],
    };
    final r = StreetRoute.parse(data);
    expect(r.steps.first.turn, 'routeRight');
    expect(r.steps.first.street, 'Strada Florilor');
    expect(r.path.first.lat, 44.4);
    line['coordinates'] = [
      [26, 99],
      [26, 45],
    ];
    expect(() => StreetRoute.parse(data), throwsFormatException);
    expect(() => StreetRoute.parse({'code': 'NoRoute'}), throwsFormatException);
  });
  for (final radar in [false, true]) {
    testWidgets(
      radar
          ? 'one radar follows phone heading and a moving peer'
          : 'map uses local GPS on request and clears withdrawn pins',
      (tester) async {
        final sc = scene('chat-messages');
        final key = GlobalKey();
        final s = sc.state;
        final ts = sc.nowMs;
        s.contact(kBobId)!['ik'] = 'test';
        s.contact(kBobId)!['name'] = 'Vivian';
        void fix(String peer, double lat, double lon, int i) {
          s.livePositions.receive(peer, peer == kBobId ? 'test' : peer, {
            'ts': ts + i,
            'lat': lat,
            'lon': lon,
            'accuracy': 7,
          }, ts);
        }

        fix(kBobId, 45.856, 27.127, 0);
        if (!radar) {
          s.contacts['ana'] = {'id': 'ana', 'ik': 'ana', 'name': 'Ana'};
          s.chats = [
            ...s.chats,
            Chat(s.map({'id': 'ana', 'type': 'direct', 'name': 'Ana'})),
          ];
          fix('ana', 45.705, 27.352, 0);
        }
        addTearDown(s.livePositions.clear);
        const channel = MethodChannel('messenger/chat_location');
        final platform = tester.binding.defaultBinaryMessenger;
        int gps = 0;
        platform.setMockMethodCallHandler(channel, (c) async {
          if (c.method == 'current') {
            gps++;
            return [45.694, 27.16, 4];
          }
          return true;
        });
        addTearDown(() => platform.setMockMethodCallHandler(channel, null));
        await pumpScreen(
          tester,
          peopleScreen(sc),
          scene: sc,
          theme: Brightness.dark,
          accent: '#42e0ff',
          wrap: (child) => RepaintBoundary(key: key, child: child),
        );
        await tester.tap(find.byKey(ValueKey(radar ? 'people.radar' : 'people.map')));
        await tester.pumpAndSettle();
        expect(gps, radar ? 1 : 0);
        if (!radar) await tester.tap(find.byKey(const ValueKey('live-atlas-location')));
        await tester.pumpAndSettle();
        expect(gps, 1);
        if (!radar) {
          expect(find.byKey(const ValueKey('my-live-dot')), findsOneWidget);
          expect(find.textContaining(t('mapDirect')), findsOneWidget);
          expect(find.byKey(const ValueKey('live-atlas')), findsOneWidget);
          double zoom() =>
              (tester
                          .widget<CustomPaint>(
                            find
                                .byWidgetPredicate(
                                  (w) =>
                                      w is CustomPaint &&
                                      w.painter is AtlasPainter,
                                )
                                .first,
                          )
                          .painter
                      as AtlasPainter)
                  .camera
                  .zoom;
          final initial = zoom();
          for (final increase in [true, false]) {
            await tester.tap(
              find.bySemanticsLabel(
                t(increase ? 'atlasZoomIn' : 'atlasZoomOut'),
              ),
            );
            await tester.pumpAndSettle();
            expect(zoom(), closeTo(initial + (increase ? 1 : 0), .001));
          }
          await tester.pump(const Duration(seconds: 5));
          tester.binding.handleAppLifecycleStateChanged(
            AppLifecycleState.inactive,
          );
          await tester.pump(const Duration(seconds: 2));
          tester.binding.handleAppLifecycleStateChanged(
            AppLifecycleState.resumed,
          );
          await tester.pump();
          await tester.pump(const Duration(seconds: 13));
          expect(gps, greaterThan(1));
          expect(find.byKey(const ValueKey('my-live-dot')), findsOneWidget);
        }
        animate(tester);
        for (var i = 0; i < (frames.isEmpty ? 4 : 60); i++) {
          if (radar) {
            await platform.handlePlatformMessage(
              'messenger/chat_location',
              const StandardMethodCodec().encodeMethodCall(
                MethodCall('heading', 22.0 + i * .6),
              ),
              (_) {},
            );
          }
          if (i % 10 == 0) {
            fix(kBobId, 45.856 + i * .00012, 27.127 + i * .00036, i + 1);
          }
          await tester.pump(const Duration(milliseconds: 80));
          await capture(tester, key, radar ? 'radar' : 'map', i);
        }
        if (!radar) {
          await tester.tap(find.text(t('mapRoute')));
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 300));
          expect(find.text(t('mapConsent')), findsOneWidget);
        }
        s.livePositions.receive(kBobId, 'test', {
          'ts': ts + 100,
          'stop': true,
        }, ts);
        await tester.pump();
        await tester.pump();
        expect(find.byKey(const ValueKey(kBobId)), findsNothing);
        expect(find.text(t('mapConsent')), findsNothing);
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );
  }
  testWidgets(
    'Contacts and radar reuse a live session after leaving the chat',
    (tester) async {
      final sc = scene('chat-messages');
      final state = sc.state;
      const channel = MethodChannel('messenger/chat_location');
      final platform = tester.binding.defaultBinaryMessenger;
      var extra = 0;
      platform.setMockMethodCallHandler(channel, (c) async {
        if (c.method == 'current') extra++;
        if (c.method == 'liveFix') return [45.694, 27.16, 4];
        return true;
      });
      final session = ChatLiveSession(
        state: state,
        peer: kBobId,
        allowed: () => true,
        now: () => sc.nowMs,
        publish: (point, valid) async => valid(),
        failed: fail,
      );
      addTearDown(() {
        session.dispose();
        platform.setMockMethodCallHandler(channel, null);
      });
      session.start(30);
      await tester.pump();
      await pumpScreen(
        tester,
        peopleScreen(sc),
        scene: sc,
        theme: Brightness.dark,
      );
      await tester.tap(find.byKey(const ValueKey('people.radar')));
      await tester.pumpAndSettle();
      await tester.pump(const Duration(seconds: 6));
      expect(session.active, isTrue);
      await tester.tap(find.byKey(const ValueKey('people.map')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('my-live-dot')), findsOneWidget);
      expect(extra, 0);
      await tester.tap(
        find.text(t('liveStop', {'name': state.contact(kBobId)!.name})),
      );
      await tester.pumpAndSettle();
      expect(session.active, isFalse);
      expect(find.byKey(const ValueKey('my-live-dot')), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
  for (final variant in ['light', 'amoled', 'dark']) {
    testWidgets('map actions retain labels and stop GPS in $variant', (
      tester,
    ) async {
      final sc = scene('chat-messages');
      final s = sc.state;
      final key = GlobalKey();
      s.contact(kBobId)!['ik'] = 'test';
      s.contact(kBobId)!['name'] = 'Vivian';
      s.livePositions.receive(kBobId, 'test', {
        'ts': sc.nowMs,
        'lat': 45.856,
        'lon': 27.127,
        'accuracy': 7,
      }, sc.nowMs);
      addTearDown(s.livePositions.clear);
      const channel = MethodChannel('messenger/chat_location');
      final platform = tester.binding.defaultBinaryMessenger;
      platform.setMockMethodCallHandler(
        channel,
        (c) async => c.method == 'current' ? [45.694, 27.16, 4] : true,
      );
      addTearDown(() => platform.setMockMethodCallHandler(channel, null));
      await pumpScreen(
        tester,
        peopleScreen(sc),
        scene: sc,
        theme: variant == 'light' ? Brightness.light : Brightness.dark,
        amoled: variant == 'amoled',
        accent: variant == 'dark' ? '#42e0ff' : '#ac75ff',
        wrap: (child) => RepaintBoundary(key: key, child: child),
      );
      await tester.tap(find.byKey(const ValueKey('people.map')));
      await tester.pumpAndSettle();
      expect(find.bySemanticsLabel(t('mapFitAll')), findsNothing);
      expect(find.bySemanticsLabel(t('mapMe')), findsOneWidget);
      final dimension = find.byKey(const ValueKey('live-atlas-dimension'));
      expect(find.text('3D'), findsOneWidget);
      await tester.tap(dimension);
      await tester.pumpAndSettle();
      expect(find.text('2D'), findsOneWidget);
      await tester.tap(dimension);
      await tester.pumpAndSettle();
      expect(find.text('3D'), findsOneWidget);
      if (variant == 'dark') animate(tester);
      int frame = 0;
      Future<void> pump(int count) async {
        for (int i = 0; i < count; i++) {
          await tester.pump(const Duration(milliseconds: 60));
          if (variant == 'dark') await capture(tester, key, 'actions', frame++);
        }
      }

      Future<void> press(Finder button) async {
        final gesture = await tester.startGesture(tester.getCenter(button));
        await pump(6);
        await gesture.up();
        await pump(10);
      }

      await pump(6);
      await press(find.byKey(const ValueKey('live-atlas-location')));
      expect(find.bySemanticsLabel(t('openMap')), findsOneWidget);
      expect(find.bySemanticsLabel(t('friendStop')), findsOneWidget);
      await capture(tester, key, variant, 0);
      await press(find.text(t('mapRoute')));
      expect(find.text(t('mapConsent')), findsOneWidget);
      await press(find.text(t('cancel')));
      expect(find.text(t('mapConsent')), findsNothing);
      await press(find.bySemanticsLabel(t('friendStop')));
      expect(find.byKey(const ValueKey('my-live-dot')), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }
  testWidgets(
    'only live messages can expand to Contacts and track the same peer',
    (tester) async {
      final key = GlobalKey();
      const id = 'liveDemo';
      const ts = 1782656100000;
      bridge.mesh = SecMesh();
      api.core.internet = InternetRoutes(changed: () {});
      api.core.dbOrNull = Db(MemoryRawStore(), Vault(Uint8List(32)));
      final s = api.state;
      s.chats = [];
      s.settings.appLock = false;
      api.core.ensureChat(id, 'direct', 'Vivian');
      s.contacts[id] = {
        'id': id,
        'ik': 'key',
        'name': 'Vivian',
        'cardAck': true,
      };
      addTearDown(() {
        s.livePositions.clear();
        s.contacts.remove(id);
        api.core.dbOrNull = null;
      });
      void fix(int dt) {
        s.livePositions.receive(id, 'key', {
          'ts': ts + dt,
          'lat': 45.8978 + dt * .00001,
          'lon': 27.1005 + dt * .00002,
          'accuracy': 6,
        }, ts);
      }

      for (final (i, txt) in [
        'Ne vedem în centru?',
        'Da, sunt pe drum.',
        'Îți trimit locația mea.',
      ].indexed) {
        await api.core.db.putMsg({
          'chatId': id,
          'from': i == 1 ? 'me' : id,
          'status': i == 1 ? 'delivered' : 'received',
          'id': 'm$i',
          'text': txt,
          'ts': ts - 60000 * (3 - i),
        });
      }
      fix(0);
      await pumpScreen(
        tester,
        const ChatView(id: id),
        theme: Brightness.dark,
        nowMs: ts,
        accent: '#42e0ff',
        wrap: (child) => RepaintBoundary(key: key, child: child),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('expand-live-map')), findsNothing);
      expect(find.byKey(const ValueKey('location-radar')), findsNothing);
      for (final action in ['openMap', 'openMapApp', 'copyPoint']) {
        expect(find.bySemanticsLabel(t(action)), findsOneWidget);
      }
      final expand = find.byKey(const ValueKey('live-map-surface'));
      expect(expand, findsOneWidget);
      final height = tester.getSize(expand).height;
      final coordinates = find.text('45.89780,27.10050');
      await tester.tap(coordinates);
      await tester.pumpAndSettle();
      expect(tester.getSize(expand).height, greaterThan(height));
      expect(find.byType(LiveContactsMap), findsNothing);
      await tester.tap(coordinates);
      await tester.pumpAndSettle();
      expect(tester.getSize(expand).height, height);
      animate(tester);
      for (var i = 0; i < (frames.isEmpty ? 2 : 40); i++) {
        if (i == 19) fix(10);
        await tester.pump(const Duration(milliseconds: 80));
        await capture(tester, key, 'chat', i);
      }
      await tester.tap(expand);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));
      expect(
        tester
            .widget<LiveContactsMap>(find.byType(LiveContactsMap))
            .initialPeer,
        id,
      );
      await tester.pump();
      expect(find.byKey(const ValueKey('live-atlas')), findsOneWidget);
      await capture(tester, key, 'big', 0);
      await tester.tap(find.bySemanticsLabel(t('back')).last);
      await tester.pump();
      expect(find.byType(LiveContactsMap), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 1));
    },
  );
}
