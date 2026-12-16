import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ripplo/core/app_state.dart';
import 'package:ripplo/core/call_audio_engine.dart';
import 'package:ripplo/core/call_manager.dart';
import 'package:ripplo/core/call_video.dart';
import 'package:ripplo/ui/components/call_overlay.dart';
import 'package:ripplo/util/js_compat.dart' as js;

import 'support/pump_screen.dart';

class _Voice implements CallAudio, AdaptiveAudio {
  late void Function(List<Uint8List>) capture;
  int rate = 0;
  int played = 0;
  bool stopped = false;
  @override
  Future<void> start(void Function(List<Uint8List>) callback) async =>
      capture = callback;
  void speak() => capture([
    Uint8List.fromList([1, 2, 3]),
  ]);
  @override
  void setBitrate(int value) => rate = value;
  @override
  void play(List<Uint8List> frames) => played++;
  @override
  void stop() => stopped = true;
  @override
  Future<void> fallback() async {}
  @override
  void setMuted(bool muted) {}
  @override
  Map<String, Object?> stats() => {'mic': 1, 'out': 1, 'recv': played};
}

final _image = Uint8List.fromList([1, 255, 216, 7, 8, 255, 217]);

class _Camera implements CallCamera {
  final starts = <bool>[];
  int stops = 0;
  bool allowed = true;
  Completer<bool>? grant;
  Completer<Uint8List?>? waiting;
  @override
  Future<bool> permission() => grant?.future ?? Future.value(allowed);
  @override
  Future<void> start(bool front) async => starts.add(front);
  @override
  Future<Uint8List?> next(int level) => waiting?.future ?? Future.value(_image);
  @override
  Future<void> stop() async => stops++;
}

const _fast = (medium: 'lan', kbps: 6000, rttMs: 20);
const _slow = (medium: 'wifi-aware', kbps: 850, rttMs: 170);
const _ble = (medium: 'ble', kbps: 130, rttMs: 120);

class _Phone {
  _Phone({bool video = true}) {
    calls = Calls(
      state: state,
      camera: video ? camera : null,
      supported: () => true,
      newAudio: () async => voice,
      hasNeighbor: (_, _) => path != null,
      path: (_, _) => path,
      sendMedia: (_, packet, _) {
        sent.add(packet);
        return true;
      },
      signal: (_, msg) async {
        signals.add(msg);
        return true;
      },
      log: (_, _, _) {},
      notify: (_) {},
      timing: {'hold': 100},
    );
  }
  CallPath? path = _fast;
  late Calls calls;
  final state = RipploState();
  final camera = _Camera();
  final voice = _Voice();
  final signals = <Map<String, Object?>>[];
  final sent = <Uint8List>[];

  Future<void> connect(_Phone other) async {
    await calls.start('b');
    await other.calls.onSignal('a', signals.first);
    await other.calls.accept();
    await calls.onSignal('b', other.signals.first);
  }
}

void main() {
  test(
    'quality reserves low throughput, high latency and Bluetooth for audio',
    () {
      expect(callQuality(_fast, false), (bitrate: 32000, level: 2));
      expect(callQuality(_slow, false), (bitrate: 24000, level: 1));
      expect(callQuality(_fast, true).level, 0);
      expect(callQuality(_ble, false).level, 0);
      expect(
        callQuality((medium: 'lan', kbps: 5000, rttMs: 401), false).level,
        0,
      );
      expect(
        callQuality((medium: 'lan', kbps: 590, rttMs: 11), false).level,
        0,
      );
    },
  );

  var now = 100000;
  late _Phone a, b;
  setUp(() {
    final previous = js.now;
    js.now = () => now;
    addTearDown(() => js.now = previous);
    a = _Phone();
    b = _Phone();
  });
  Future<void> tick(WidgetTester tester, [int seconds = 1]) async {
    for (var i = 0; i < seconds; i++) {
      now += 1000;
      await tester.pump(const Duration(seconds: 1));
    }
  }

  Future<void> end(WidgetTester tester) async {
    a.calls.hangup();
    b.calls.hangup();
    await tester.pump(const Duration(seconds: 6));
  }

  testWidgets('only fresh authenticated voice restores the original call', (
    tester,
  ) async {
    await a.connect(b);
    final started = a.state.call!.startedAt;
    a.calls.setMuted(true);
    b.voice.speak();
    await tester.pump();
    await a.calls.onMedia(b.sent.single, 'b');
    a.path = null;
    await tick(tester, 8);
    expect(a.state.call!['reconnecting'], true);
    expect(a.voice.rate, 12000);
    a.path = _ble;
    await a.calls.onMedia(b.sent.single, 'b');
    b.voice.speak();
    await tester.pump();
    final corrupt = Uint8List.fromList(b.sent.last);
    corrupt.last ^= 1;
    await a.calls.onMedia(corrupt, 'b');
    expect(a.state.call!['reconnecting'], true);
    expect(a.voice.played, 1);
    await a.calls.onMedia(b.sent.last, 'b');
    expect(a.state.call!['reconnecting'], false);
    expect(a.voice.played, 2);
    expect(a.state.call!.muted, true);
    expect(a.state.call!.startedAt, started);
    await tick(tester, 15);
    expect(a.state.call!.reason, 'lost');
    expect(a.voice.stopped, true);
    await end(tester);
  });

  testWidgets(
    'camera is opt-in in each direction and old frames cannot reopen video',
    (tester) async {
      await a.connect(b);
      expect(a.camera.starts, isEmpty);
      expect(b.camera.starts, isEmpty);
      a.calls.video!.toggle();
      await tester.pump();
      expect(a.sent.single.first, videoTag);
      final original = a.sent.single;
      final corrupt = Uint8List.fromList(original);
      corrupt.last ^= 1;
      await b.calls.onMedia(corrupt, 'a');
      expect(b.calls.video!.remote.value, isNull);
      await b.calls.onMedia(original, 'a');
      expect(b.calls.video!.remote.value, _image);
      expect(b.camera.starts, isEmpty);
      a.calls.video!.stop();
      await tester.pump();
      await b.calls.onMedia(a.sent.last, 'a');
      await b.calls.onMedia(original, 'a');
      expect(b.calls.video!.remote.value, isNull);
      expect(a.calls.video!.local.value, isNull);
      b.calls.video!.toggle();
      await tester.pump();
      await a.calls.onMedia(b.sent.single, 'b');
      expect(a.calls.video!.remote.value, _image);
      await tick(tester, 3);
      expect(a.calls.video!.remote.value, isNull);
      await end(tester);
    },
  );

  testWidgets(
    'camera switch, downgraded link and recovery never restart capture silently',
    (tester) async {
      await a.connect(b);
      a.calls.video!.toggle();
      await tester.pump();
      a.calls.video!.switchCamera();
      await tester.pump();
      expect(a.camera.starts, [true, false]);
      a.path = _slow;
      await tick(tester);
      expect(a.voice.rate, 24000);
      a.path = _ble;
      await tick(tester);
      expect(a.voice.rate, 12000);
      expect(a.camera.stops, 2);
      final count = a.sent.length;
      a.path = _fast;
      await tick(tester, 2);
      expect(a.voice.rate, 12000);
      await tick(tester);
      expect(a.voice.rate, 32000);
      expect(a.sent.length, count);
      expect(a.state.call!['cameraOn'], false);
      await end(tester);
    },
  );
  testWidgets(
    'permission denial and a late grant never start a camera after hangup',
    (tester) async {
      await a.connect(b);
      a.camera.allowed = false;
      a.calls.video!.toggle();
      await tester.pump();
      expect(a.state.call!['videoProblem'], 'callVideoPermission');
      a.camera.grant = Completer<bool>();
      a.calls.video!.toggle();
      a.calls.hangup();
      a.camera.grant!.complete(true);
      await tester.pump();
      expect(a.camera.starts, isEmpty);
      expect(a.sent, isEmpty);
      await end(tester);
    },
  );

  testWidgets('late frame is discarded after hangup', (tester) async {
    await a.connect(b);
    a.camera.waiting = Completer<Uint8List?>();
    a.calls.video!.toggle();
    await tester.pump();
    a.calls.hangup();
    a.camera.waiting!.complete(_image);
    await tester.pump();
    expect(a.camera.stops, 1);
    expect(a.sent, isEmpty);
    await end(tester);
  });

  testWidgets('older audio-only peer remains compatible', (tester) async {
    b = _Phone(video: false);
    await a.connect(b);
    expect(a.calls.video, isNull);
    expect(b.calls.video, isNull);
    a.voice.speak();
    await tester.pump();
    await b.calls.onMedia(a.sent.single, 'a');
    expect(b.voice.played, 1);
    await end(tester);
  });

  testWidgets(
    'call controls fit a compact landscape screen and pause closes the camera',
    (tester) async {
      await a.connect(b);
      a.camera.waiting = Completer<Uint8List?>();
      await pumpScreen(
        tester,
        CallOverlay(
          state: a.state,
          video: a.calls.video,
          onKeepAwake: (_) {},
          onRing: (_) {},
        ),
        theme: Brightness.dark,
        settle: false,
      );
      a.calls.video!.toggle();
      await tester.pump();
      tester.view.physicalSize = const Size(1280, 640);
      await tester.pump();
      expect(tester.takeException(), isNull);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      await tester.pump();
      expect(a.camera.stops, 1);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      a.camera.waiting!.complete(null);
      await tester.pumpWidget(const SizedBox.shrink());
      await end(tester);
    },
  );
}
