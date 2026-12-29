import 'dart:io';
import 'dart:convert';

import 'package:ripplo/translations.dart';
import 'package:ripplo/services/atlas_tiles.dart';

import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ripplo/routing/private_routes.dart';
import 'package:ripplo/ui/components/chat_live_session.dart';

import 'support/fixtures.dart';
import 'support/pump_screen.dart';
import 'views/people_view_golden_test.dart' show peopleScreen;

class SlowRead extends PrivateRoutes {
  final response = Completer<Map>();
  @override
  List<PrivateRoute> get routes => [PrivateRoute.nostr];
  @override
  bool sameMailbox(PrivateRoutes other) => identical(this, other);
  @override
  Future<Map> exchange(
    PrivateRoute route,
    String action,
    String data,
    bool Function() current,
  ) => response.future;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('foreground wake survives empty in-flight background read', () async {
    final r = SlowRead();
    expect(r.beginPoll(true), true);
    final op = r.read(PrivateRoute.nostr, () => true, (b) async => true);
    r.wakeNostr();
    r.response.complete({'packets': []});
    await op;
    r.endPoll(true);
    expect(r.pollAt, 0);
    expect(r.beginPoll(false), true);
    final clock = NostrInboxSchedule()
      ..complete(0, background: true, active: false);
    expect(clock.ready(119999), false);
    expect(clock.ready(120000), true);
    r.close();
  });
  const ch = MethodChannel('messenger/chat_location');
  for (final delayed in [false, true]) {
    testWidgets(
      delayed
          ? 'late sensor event preserves its age'
          : 'native preview retries once after startup failure',
      (t) async {
        final sc = scene('chat-messages');
        var calls = 0, ms = 0;
        String? token;
        t.binding.defaultBinaryMessenger.setMockMethodCallHandler(ch, (
          c,
        ) async {
          if (c.method == 'radarStart') {
            calls++;
            token = (c.arguments as Map)['token'];
            return delayed || calls > 1;
          }
          if (c.method == 'liveHealth') return 'running';
          if (c.method == 'liveFix') return [44.0, 26.0, 4.0, 0];
          return true;
        });
        final s = ChatLiveSession(
          state: sc.state,
          peer: kBobId,
          allowed: () => true,
          elapsedMs: () => ms,
          now: () => sc.nowMs + ms,
          publish: (p, v) async => v(),
          failed: fail,
        );
        addTearDown(s.dispose);
        final viewer = Object();
        s.start(15);
        await t.pump();
        s.followLocal(viewer);
        await t.pump();
        if (delayed) {
          ms = 10000;
          await t.binding.defaultBinaryMessenger.handlePlatformMessage(
            'messenger/radar_gps',
            const StandardMethodCodec().encodeMethodCall(
              MethodCall('position', [token, 45.0, 26.0, 3.0, 9000]),
            ),
            (_) {},
          );
          expect(s.localPoint?.lat, 45);
          expect(s.localRemainingMs, 6000);
          ms = 20000;
          expect(s.localPoint, isNull);
          expect(s.localRemainingMs, 0);
        } else {
          for (var i = 1; i <= 20; i++) {
            ms = i * 1000;
            await t.pump(const Duration(seconds: 1));
            s.followLocal(viewer);
          }
          expect(s.active, true);
          expect(s.latest, isNotNull);
          expect(calls, 2);
        }
        s.unfollowLocal(viewer);
      },
    );
  }
  testWidgets('last peer withdraws suspends radar until return', (
    tester,
  ) async {
    final sc = scene('chat-messages');
    sc.state.contact(kBobId)!['ik'] = 'key';
    final ts = sc.nowMs;
    void fix(int dt, double? lat) =>
        sc.state.livePositions.receive(kBobId, 'key', {
          'ts': ts + dt,
          if (lat == null) 'stop': true,
          'lat': lat,
          'lon': 26,
          'accuracy': 3,
        }, ts);
    fix(0, 44.001);
    final calls = <String>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(ch, (
      c,
    ) async {
      calls.add(c.method);
      if (c.method == 'current') return [44, 26, 4];
      return true;
    });
    await pumpScreen(
      tester,
      peopleScreen(sc),
      theme: Brightness.dark,
      scene: sc,
    );
    await tester.tap(find.byKey(const ValueKey('people.radar')));
    await tester.pumpAndSettle();
    expect(calls, contains('radarStart'));
    calls.clear();
    fix(2000, null);
    await tester.pumpAndSettle();
    expect(calls, contains('radarStop'));
    await tester.pump(const Duration(seconds: 16));
    await tester.pumpAndSettle();
    expect(calls, isNot(contains('current')));
    fix(3000, 44.002);
    await tester.pumpAndSettle();
    expect(calls, contains('current'));
    expect(calls, contains('radarStart'));
    await tester.pumpWidget(const SizedBox.shrink());
    sc.state.livePositions.clear();
  });

  testWidgets('slow atlas reports progress and stops at 60 seconds', (
    tester,
  ) async {
    final c = FakeClient();
    await HttpOverrides.runZoned(() async {
      var loaded = 0;
      final download = AtlasDownload(() => true);
      var parts = 0;
      final task = download
          .fetch(
            (x: 101, y: 101),
            progress: (done, total) {
              loaded = done;
              parts = total;
            },
          )
          .then<Object?>((_) => null, onError: (Object error) => error);
      await tester.pump();
      await tester.pump(const Duration(seconds: 14));
      await tester.pump(const Duration(seconds: 17));
      await tester.pump(const Duration(seconds: 17));
      expect(loaded, 2);
      await tester.pump(const Duration(seconds: 12));
      expect(await task, isA<TimeoutException>());
      expect(parts, 9);
      expect(download.cancelled, true);
      await tester.pump(const Duration(seconds: 17));
      expect(loaded, 2);
    }, createHttpClient: (_) => c);
  });
  test('user cancellation stops atlas before another tile', () async {
    final c = FakeClient();
    await HttpOverrides.runZoned(() async {
      final download = AtlasDownload(() => true);
      c.onRequest = download.cancel;
      await expectLater(
        download.fetch((x: 101, y: 101)),
        throwsFormatException,
      );
      expect(c.clientCalls, 1);
      expect(c.aborted, true);
    }, createHttpClient: (_) => c);
  });
  test('empty relay page with older cursor keeps reading', () async {
    final r = Paging();
    expect(r.beginPoll(true), true);
    var n = 0;
    await r.read(PrivateRoute.nostr, () => true, (b) async {
      n++;
      return true;
    });
    expect(n, 1);
    expect(r.pages, 2);
    r.close();
  });
  testWidgets('same coordinates skip route line repaint', (tester) async {
    final sc = scene('chat-messages');
    final s = sc.state;
    s.contact(kBobId)!['ik'] = 'test';
    s.livePositions.receive(kBobId, 'test', {
      'ts': sc.nowMs,
      'lat': 45.856,
      'lon': 27.127,
      'accuracy': 7,
    }, sc.nowMs);
    addTearDown(s.livePositions.clear);
    String? token;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(ch, (
      c,
    ) async {
      if (c.method == 'radarStart') token = (c.arguments as Map)['token'];
      return c.method == 'current' ? [45.694, 27.16, 4] : true;
    });
    await pumpScreen(
      tester,
      peopleScreen(sc),
      scene: sc,
      theme: Brightness.dark,
    );
    await tester.tap(find.byKey(const ValueKey('people.map')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('live-atlas-location')));
    await tester.pumpAndSettle();
    CustomPainter line() => tester
        .widgetList<CustomPaint>(find.byType(CustomPaint))
        .map((w) => w.painter)
        .whereType<CustomPainter>()
        .firstWhere((p) => p.runtimeType.toString() == '_RouteLine');
    final old = line();
    expect(token, isNotNull);
    await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
      'messenger/radar_gps',
      const StandardMethodCodec().encodeMethodCall(
        MethodCall('position', [token, 45.694, 27.16, 4.0]),
      ),
      (_) {},
    );
    await tester.pumpAndSettle();
    final now = line();
    expect((now as dynamic).points, (old as dynamic).points);
    expect(now.shouldRepaint(old), false);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}

class Reply extends Stream<List<int>> implements HttpClientResponse {
  final String text;
  Reply(this.text);
  @override
  int get statusCode => 200;
  @override
  StreamSubscription<List<int>> listen(
    void Function(List<int>)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) => Stream.value(utf8.encode(text)).listen(
    onData,
    onDone: onDone,
    onError: onError,
    cancelOnError: cancelOnError,
  );
  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

class Request implements HttpClientRequest {
  @override
  void abort([Object? exception, StackTrace? stackTrace]) {
    client.aborted = true;
  }

  final FakeClient client;
  final Uri url;
  Request(this.client, this.url);
  @override
  bool followRedirects = false;
  @override
  Future<HttpClientResponse> close() async {
    await Future<void>.delayed(
      Duration(seconds: url.path == '/planet' ? 14 : 17),
    );
    if (!client.allowed) client.sentAfterOptOut.add(url.path);
    return Reply(
      url.path == '/planet'
          ? jsonEncode({
              'tiles': [
                'https://tiles.openfreemap.org/planet/example/{z}/{x}/{y}.pbf',
              ],
            })
          : 'abc',
    );
  }

  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

class FakeClient implements HttpClient {
  void Function()? onRequest;
  int clientCalls = 0;
  bool aborted = false;
  bool allowed = true;
  final sentAfterOptOut = <String>[];
  @override
  Duration? connectionTimeout;
  @override
  String? userAgent;
  @override
  void close({bool force = false}) {}
  @override
  Future<HttpClientRequest> getUrl(Uri url) async {
    clientCalls++;
    onRequest?.call();
    return Request(this, url);
  }

  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

class Paging extends SlowRead {
  int pages = 0;
  @override
  Future<Map> exchange(
    PrivateRoute route,
    String action,
    String data,
    bool Function() current,
  ) async {
    if (action != 'read') return {};
    return ++pages == 1
        ? {'packets': [], 'older': true}
        : {
            'packets': [
              base64Encode([1, 2]),
            ],
          };
  }
}
