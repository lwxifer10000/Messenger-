import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ripplo/core/call_video.dart';
import 'package:ripplo/core/messenger_core.dart' show reserveDelayMs;

class _Permission implements CallCamera {
  @override
  Future<bool> permission() async => true;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('messenger/callVideo');
  final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  final jpeg = Uint8List.fromList([0, 255, 216, 255, 217]);
  Map<String, Object> frame() => {
    'bytes': jpeg, 'width': 320, 'height': 240, 'deviceLimited': false,
  };

  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  test('236 first camera failure retries same lens at smaller size', () async {
    final starts = <Map<Object?, Object?>>[];
    final targets = <int>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      switch (call.method) {
        case 'reserveStart':
          starts.add(call.arguments as Map<Object?, Object?>);
          return true;
        case 'reserveNext':
          targets.add(call.arguments as int);
          if (starts.length == 1) {
            throw PlatformException(code: 'camera', message: 'configure');
          }
          return frame();
        default:
          return null;
      }
    });
    final camera = ReserveCamera(_Permission(), () => 399);
    await camera.start(true, hd: true);
    expect(await camera.next(3), jpeg);
    expect(starts, [
      {'front': true, 'smaller': false},
      {'front': true, 'smaller': true},
    ]);
    expect(targets, [360, 360]);
    expect(camera.stage, 'ready');
    expect(camera.actualHeight, 240);
    await camera.stop();
  });

  test('236 camera retry is bounded even when both HAL configurations fail', () async {
    var starts = 0;
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'reserveStart') {
        starts++;
        return true;
      }
      if (call.method == 'reserveNext') {
        throw PlatformException(code: 'camera', message: 'open2');
      }
      return null;
    });
    final camera = ReserveCamera(_Permission(), () => 240);
    await camera.start(false, hd: false);
    expect(await camera.next(1), isNull);
    expect(starts, 2);
    expect(camera.stage, 'open2');
    await camera.stop();
  });

  test('236 camera cancellation never retries a stopped foreground request', () async {
    var starts = 0;
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'reserveStart') {
        starts++;
        return true;
      }
      if (call.method == 'reserveNext') {
        throw PlatformException(code: 'cameraCancelled');
      }
      return null;
    });
    final camera = ReserveCamera(_Permission(), () => 240);
    await camera.start(true, hd: false);
    await expectLater(camera.next(1), throwsA(isA<PlatformException>()));
    expect(starts, 1);
    expect(camera.stage, 'cancelled');
    await camera.stop();
  });

  test('236 stop while first frame is outstanding prevents late restart', () async {
    final pending = Completer<Object?>();
    final reading = Completer<void>();
    var starts = 0;
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'reserveStart') {
        starts++;
        return true;
      }
      if (call.method == 'reserveNext') {
        reading.complete();
        return pending.future;
      }
      return null;
    });
    final camera = ReserveCamera(_Permission(), () => 240);
    await camera.start(true, hd: false);
    final first = camera.next(1);
    await reading.future;
    await camera.stop();
    pending.complete(null);
    expect(await first, isNull);
    expect(starts, 1);
  });

  test('236 running video does not silently reopen the camera', () async {
    var starts = 0, reads = 0;
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'reserveStart') {
        starts++;
        return true;
      }
      if (call.method == 'reserveNext') {
        if (++reads == 1) return frame();
        throw PlatformException(code: 'camera', message: 'disconnected');
      }
      return null;
    });
    final camera = ReserveCamera(_Permission(), () => 240);
    await camera.start(true, hd: false);
    expect(await camera.next(1), jpeg);
    expect(await camera.next(1), isNull);
    expect(starts, 1);
    await camera.stop();
  });

  test('236 negotiated reserve starts sooner without removing ICE grace', () {
    expect(reserveDelayMs(mobile: true, hot: true), 1250);
    expect(reserveDelayMs(mobile: false, hot: true), 2500);
    expect(reserveDelayMs(mobile: true, hot: false), 3000);
    expect(reserveDelayMs(mobile: false, hot: false), 5000);
  });
  test('238 clarity-first JPEG target and actual packet pacing share audio reserve', () async {
    final requests = <Map<Object?, Object?>>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'reserveStart') return true;
      if (call.method == 'reserveNext') {
        requests.add(call.arguments as Map<Object?, Object?>);
        return frame();
      }
      return null;
    });
    var height = 144;
    final camera = ReserveCamera(_Permission(), () => height, constrained: true);
    await camera.start(true, hd: true);
    for (final h in [144, 240, 360, 480, 720]) {
      height = h;
      expect(await camera.next(3), jpeg);
      expect(requests.last, {'height': h, 'maxBytes': reserveJpegTarget(h)});
      final bytes = reserveJpegTarget(h);
      expect(bytes, inInclusiveRange(1800, 57000));
      final interval = reserveIntervalMs(h, bytes);
      expect((bytes + 70) * 8 / interval, lessThanOrEqualTo(reserveBudgetKbps(h) * 0.55));
      expect(reserveIntervalMs(h, 60000), greaterThan(interval));
    }
    expect(reserveJpegTarget(144), 3023);
    expect(reserveIntervalMs(144, reserveJpegTarget(144)), 250);
    // Flat scenes can still reach the faster cadence without overspending.
    expect(reserveIntervalMs(144, 1200), 167);
    expect(reserveIntervalMs(144, 4000), greaterThan(300));
    await camera.stop();
  });

}
