import 'dart:io';
import 'dart:async';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ripplo/translations.dart';
import '../support/fixtures.dart';
import '../support/pump_screen.dart';
import 'people_view_golden_test.dart' show peopleScreen;
import 'live_map_test.dart' show capture;

class _Client extends Fake implements HttpClient {
  Uri? url;
  @override
  set userAgent(String? value) {}
  @override
  set connectionTimeout(Duration? value) {}
  @override
  Future<HttpClientRequest> getUrl(Uri url) async {
    this.url = url;
    return _Request();
  }

  @override
  void close({bool force = false}) {}
}

class _Request extends Fake implements HttpClientRequest {
  @override
  set followRedirects(bool value) => expect(value, isFalse);
  @override
  Future<HttpClientResponse> close() async => _Response();
}

class _Response extends Fake implements HttpClientResponse {
  @override
  int get statusCode => 200;
  @override
  StreamSubscription<List<int>> listen(
    void Function(List<int>)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) => Stream.value(File('test/support/berlin_route.json').readAsBytesSync())
      .listen(
        onData,
        onError: onError,
        onDone: onDone,
        cancelOnError: cancelOnError,
      );
}

void main() {
  setUpAll(setUpGoldens);
  for (final moved in ['none', 'origin', 'peer']) {
    testWidgets(
      'consent remains valid only for the same GPS position, moved=$moved',
      (tester) async {
        final s = scene('chat-messages');
        final state = s.state;
        final key = GlobalKey();
        state.contact(kBobId)!['ik'] = 'test';
        state.contact(kBobId)!['name'] = 'Vivian';
        void fix(int dt) => state.livePositions.receive(kBobId, 'test', {
          'ts': s.nowMs + dt,
          'lat': 52.529407 + dt * .001,
          'lon': 13.397634,
          'accuracy': 7,
        }, s.nowMs);
        fix(0);
        addTearDown(state.livePositions.clear);
        const gps = MethodChannel('messenger/chat_location');
        final platform = tester.binding.defaultBinaryMessenger;
        String? token;
        platform.setMockMethodCallHandler(gps, (c) async {
          if (c.method == 'radarStart') token = (c.arguments as Map)['token'];
          return c.method == 'current' ? [52.517037, 13.38886, 4] : true;
        });
        addTearDown(() => platform.setMockMethodCallHandler(gps, null));
        final client = _Client();
        final old = locale.value;
        locale.value = 'ro';
        addTearDown(() => locale.value = old);
        await HttpOverrides.runZoned(() async {
          await pumpScreen(
            tester,
            peopleScreen(s),
            scene: s,
            theme: Brightness.dark,
            accent: '#42e0ff',
            wrap: (child) => RepaintBoundary(key: key, child: child),
          );
          for (final label in ['chatLive', 'mapMe', 'mapRoute']) {
            await tester.tap(label=='chatLive'?find.byKey(const ValueKey('people.map')):label=='mapMe'?find.byKey(const ValueKey('live-atlas-location')):find.text(t(label)));
            await tester.pumpAndSettle();
          }
          expect(client.url, isNull);
          expect(token, isNotNull);
          final button = find.text(t('continue'));
          final tap = await tester.startGesture(tester.getCenter(button));
          await platform.handlePlatformMessage(
            'messenger/radar_gps',
            const StandardMethodCodec().encodeMethodCall(
              MethodCall('position', [
                token,
                moved == 'origin' ? 52.617037 : 52.517037,
                13.38886,
                4.0,
                0,
              ]),
            ),
            (_) {},
          );
          if (moved == 'peer') fix(1);
          await tap.up();
          await tester.pumpAndSettle();
          if (moved != 'none') {
            expect(client.url, isNull);
            expect(find.text(t('mapChanged')), findsOneWidget);
            // RouteRequest throttles across tests using a real stopwatch.
            await tester.runAsync(
              () => Future<void>.delayed(const Duration(milliseconds: 1250)),
            );
            await tester.tap(find.text(t('continue')));
            await tester.pumpAndSettle();
            expect(client.url?.host, 'router.project-osrm.org');
          } else {
            expect(client.url?.host, 'router.project-osrm.org');
            expect(
              client.url?.path,
              '/route/v1/driving/13.38886,52.51704;13.39763,52.52941',
            );
            expect(find.textContaining('Friedrichstraße'), findsWidgets);
            expect(find.textContaining(t('routeSlightRight')), findsOneWidget);
            await capture(tester, key, 'streets', 0);
            fix(1);
            await tester.pumpAndSettle();
            expect(find.textContaining('Friedrichstraße'), findsNothing);
          }
          await tester.pumpWidget(const SizedBox.shrink());
        }, createHttpClient: (_) => client);
      },
    );
  }
}
