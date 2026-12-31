import 'package:ripplo/core/subscription_sampler.dart';

import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/services.dart' show MethodChannel, MethodCall;
import 'package:ripplo/translations.dart' show t;
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:material_ui/material_ui.dart';
import 'package:ripplo/core/app_state.dart';
import 'package:ripplo/core/call_audio_engine.dart';
import 'package:ripplo/core/call_manager.dart';
import 'package:ripplo/core/call_diagnostics.dart';
import 'package:ripplo/core/call_video.dart';
import 'package:ripplo/core/direct_call.dart';
import 'package:ripplo/ui/components/call_overlay.dart';
import 'package:ripplo/util/js_compat.dart' as js;

import 'support/pump_screen.dart';
import 'support/fixtures.dart' show fixturePng;

class _Voice implements CallAudio, AdaptiveAudio, LossConcealment {
  int concealed = 0;
  @override
  void concealBatch([int frames = callBatch]) => concealed++;
  void batch() =>
      capture(List.generate(callBatch, (_) => Uint8List.fromList([1, 2, 3])));
  late void Function(List<Uint8List>) capture;
  int rate = 0;
  int played = 0;
  final order = <int>[];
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
  void play(List<Uint8List> frames) {
    played++;
    order.add(frames.first.first);
  }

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

class _Camera implements FrameCamera {
  final starts = <bool>[];
  final hdStarts = <bool>[];
  final levels = <int>[];
  int stops = 0;
  bool allowed = true;
  Completer<bool>? grant;
  Completer<Uint8List?>? waiting;
  @override
  Future<bool> permission() => grant?.future ?? Future.value(allowed);
  @override
  Future<void> start(bool front, {required bool hd}) async {
    starts.add(front);
    hdStarts.add(hd);
  }

  @override
  Future<Uint8List?> next(int level) {
    levels.add(level);
    return waiting?.future ?? Future.value(_image);
  }

  @override
  Future<void> stop() async => stops++;
}

class _ReserveStats extends ReserveCamera {
  _ReserveStats() : super(_Camera(), () => 720);

  @override
  Future<void> start(bool front, {required bool hd}) async {}
  @override
  Future<void> stop() async {}
  @override
  Future<Uint8List?> next(int level) async {
    width = 1280;
    actualHeight = 720;
    return _image;
  }
}

const _hd = (medium: 'lan', kbps: 18000, rttMs: 15);
const _fast = (medium: 'lan', kbps: 6000, rttMs: 20);
const _slow = (medium: 'wifi-aware', kbps: 850, rttMs: 170);
const _ble = (medium: 'ble', kbps: 130, rttMs: 120);

// Virtual time advances independently of adjustments to the wall clock.
int _testElapsed = 100000;

class _Phone {
  _Phone({
    Future<void> Function()? microphone,
    Future<bool> Function(String, String)? negotiate,
    int Function()? elapsedMs,
    bool video = true,
    bool repair = false,
    bool handover = false,
    CallCamera? android,
    DirectConfig? config,
  }) {
    calls = Calls(
      ensureMic: microphone ?? () async {},
      beforeMedia: negotiate,
      elapsedMs: elapsedMs ?? () => _testElapsed,
      state: state,
      allowWifiHandover: (_) => handover,
      canRepairMedia: (_) => routeReady,
      recoverRtc: repair ? (_, _, ms) => ms >= 2000 : null,
      camera: video ? android ?? camera : null,
      directConfig: config == null
          ? null
          : (_, _) => path?.medium == 'mobile'
                ? const DirectConfig(lan: false)
                : config,
      supported: () => true,
      newAudio: () async => voice,
      hasNeighbor: (_, _) => path != null,
      path: (_, _) => path,
      checkVideoPath: (peer, node) => checks.add((peer, node)),
      sendMedia: (_, packet, _) {
        if (!writable) return false;
        sent.add(packet);
        return true;
      },
      signal: (_, msg) async {
        signals.add(msg);
        return true;
      },
      log: (_, _, _) => loggedQuality = calls.finishedQuality,
      notify: (_) {},
      timing: {'hold': 100},
    );
  }
  bool writable = true;
  bool routeReady = false;
  final checks = <(String, String?)>[];
  CallPath? path = _fast;
  late Calls calls;
  Map<String, int>? loggedQuality;
  final state = RipploState();
  final camera = _Camera();
  final voice = _Voice();
  final signals = <Map<String, Object?>>[];
  final sent = <Uint8List>[];

  Future<void> connect(_Phone other) async {
    await calls.start('b');
    await other.calls.onSignal('a', signals.first);
    await other.calls.accept();
    for (final signal in other.signals) {
      await calls.onSignal('b', signal);
    }
  }
}

void main() {
  testWidgets('232 Tor video stores actual accepted frames only, never local previews', (tester) async {
    final prior = js.now;
    var now = 10000;
    js.now = () => now;
    addTearDown(() => js.now = prior);
    final diagnostics = CallDiagnostics()..route('Tor · Onion Video');
    var blocked = true;
    final video = CallVideo(
      _ReserveStats(), diagnostics.update, (frame, token) async => true,
      () => 3, hd: true, speed: () => 2700,
      reserveHeight: () => 720, previewOnly: () => blocked,
    );
    video.tick(3);
    video.toggle();
    await tester.pump();
    expect(video.local.value, isNotNull);
    now += 1000;
    video.tick(3);
    expect(diagnostics.snapshot(), {'tor': 1});
    blocked = false;
    await tester.pump(const Duration(milliseconds: 200));
    now += 1000;
    video.tick(3);
    expect(diagnostics.snapshot(), {'tor': 1, 'height': 720, 'fps': 1});
    now += 1000;
    video.tick(3);
    expect(diagnostics.snapshot(), {'tor': 1, 'height': 720, 'fps': 1});
    video.close();
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets('226 preview started under Tor pressure stays local after recovery', (tester) async {
    final preview = Completer<Uint8List?>();
    final source = _Camera()..waiting = preview;
    var blocked = true;
    final sent = <Uint8List>[];
    final video = CallVideo(
      source, (_) {}, (frame, token) async {
        sent.add(frame);
        return true;
      }, () => 3, hd: true, speed: () => 2700,
      reserveHeight: () => 720, previewOnly: () => blocked,
    );
    video.tick(3);
    video.toggle();
    await tester.pump();
    expect(source.levels, [1]);
    blocked = false;
    source.waiting = null;
    preview.complete(Uint8List.fromList(_image)..[3] = 77);
    await tester.pump();
    expect(source.levels, [1, 3]);
    expect(sent.single, same(_image));
    video.close();
    await tester.pump();
  });

  testWidgets('226 brief peer pause and handover invalidate pending frames', (tester) async {
    final beforePause = Completer<Uint8List?>();
    final source = _Camera()..waiting = beforePause;
    final sent = <Uint8List>[];
    final video = CallVideo(
      source, (_) {}, (frame, token) async {
        sent.add(frame);
        return true;
      }, () => 3, hd: true, speed: () => 8000,
    );
    video.tick(3);
    video.toggle();
    await tester.pump();
    final original = video.streamEpoch;
    expect(video.canSendFrame(original), isTrue);
    expect(video.receive(1, Uint8List.fromList([254])), isTrue);
    expect(video.receive(2, Uint8List.fromList([253])), isTrue);
    expect(video.canSendFrame(original), isFalse);
    final beforeChange = Completer<Uint8List?>();
    source.waiting = beforeChange;
    beforePause.complete(Uint8List.fromList(_image)..[3] = 88);
    await tester.pump();
    expect(sent, isEmpty);
    expect(source.levels, [3, 3]);
    final resumed = video.streamEpoch;
    expect(video.canSendFrame(resumed), isTrue);
    video.suspendForHandover();
    video.tick(3);
    expect(video.canSendFrame(resumed), isFalse);
    source.waiting = null;
    beforeChange.complete(Uint8List.fromList(_image)..[3] = 99);
    await tester.pump();
    expect(sent.single, same(_image));
    video.close();
    await tester.pump();
    expect(video.canSendFrame(video.streamEpoch), isFalse);
  });

  testWidgets('225 Tor pressure keeps local preview and resumes without a burst', (tester) async {
    final source = _Camera();
    var blocked = true;
    var uploaded = 0;
    final video = CallVideo(
      source, (_) {}, (frame, token) async {
        if (frame.length > 1) uploaded++;
        return true;
      }, () => 3, hd: true, speed: () => 2700,
      reserveHeight: () => 720, previewOnly: () => blocked,
    );
    video.tick(3);
    video.toggle();
    await tester.pump();
    expect(source.levels, [1]);
    expect(video.local.value, isNotNull);
    expect(uploaded, 0);
    blocked = false;
    await tester.pump(const Duration(milliseconds: 200));
    expect(source.levels, [1, 3]);
    expect(uploaded, 1);
    video.close();
    await tester.pump(const Duration(seconds: 1));
    expect(uploaded, 1);
    expect(source.stops, 1);
  });

  testWidgets('211 blocked alert never rings until presentation is confirmed', (tester) async {
    final a = _Phone(), b = _Phone();
    await a.calls.start('b');
    final offer = a.signals.first;
    await b.calls.onSignal('a', offer);
    final receipt = b.signals.single;
    b.calls.presented('a', offer['id'] as String, blocked: true);
    final blocked = b.signals.last;
    await a.calls.onSignal('b', blocked);
    await a.calls.onSignal('b', receipt);
    expect(a.state.call?['remoteBlocked'], true);
    expect(a.state.call?['remotePresented'], false);
    b.calls.presented('a', offer['id'] as String);
    await a.calls.onSignal('b', b.signals.last);
    await a.calls.onSignal('b', blocked);
    expect(a.state.call?['remotePresented'], true);
    expect(a.state.call?['remoteBlocked'], false);
    a.calls.hangup();
    b.calls.hangup();
    await tester.pump(const Duration(milliseconds: 150));
  });

  testWidgets('198 progress is bound to the peer and call and never regresses', (tester) async {
    final a = _Phone(), b = _Phone();
    await a.calls.start('b');
    final offer = a.signals.first;
    await b.calls.onSignal('a', offer);
    final receipt = b.signals.single;
    expect(receipt['k'], 'received198');
    await a.calls.onSignal('other', receipt);
    await a.calls.onSignal('b', {...receipt, 'id': 'wrong'});
    expect(a.state.call?['remoteReceived'], isNot(true));
    await a.calls.onSignal('b', receipt);
    expect(a.state.call?['remoteReceived'], true);
    expect(a.state.call?['remotePresented'], false);
    b.calls.presented('a', offer['id'] as String);
    expect(b.signals.last['k'], 'presented198');
    await a.calls.onSignal('b', b.signals.last);
    await a.calls.onSignal('b', receipt);
    expect(a.state.call?['remotePresented'], true);
    a.calls.hangup();
    b.calls.hangup();
    await tester.pump(const Duration(milliseconds: 150));
    await a.calls.onSignal('b', receipt);
    expect(a.state.call, isNull);
  });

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

  late _Phone a, b;
  setUp(() {
    _testElapsed = 100000;
    final previous = js.now;
    js.now = () => _testElapsed;
    addTearDown(() => js.now = previous);
    a = _Phone();
    b = _Phone();
  });
  Future<void> tick(WidgetTester tester, [int seconds = 1]) async {
    for (var i = 0; i < seconds; i++) {
      _testElapsed += 1000;
      await tester.pump(const Duration(seconds: 1));
    }
  }

  Future<void> end(WidgetTester tester) async {
    a.calls.hangup();
    b.calls.hangup();
    await tester.pump(const Duration(seconds: 6));
  }

  for (final medium in ['ble', 'l2cap', 'wifi-direct', 'wifi-aware']) {
    testWidgets('local recovery negotiated before losing $medium', (
      tester,
    ) async {
      a = _Phone(handover: true);
      b = _Phone(handover: true);
      a.path = b.path = (medium: medium, kbps: 2000, rttMs: 20);
      await a.connect(b);
      final id = a.state.call!.id!;
      a.path = b.path = null;
      expect(a.calls.wifiRole('b', id), 0);
      expect(b.calls.wifiRole('a', id), 1);
      await end(tester);
    });
  }

  for (final video in [false, true]) {
    testWidgets('220 one virtual hour of two-way audio, camera=$video', (tester) async {
      await a.connect(b);
      if (video) a.calls.video!.toggle();
      // One synthetic voice sample per second per peer. This exercises the
      // session clock, media counters and watchdogs, not real-time throughput.
      for (var second = 0; second < 3600; second++) {
        a.voice.speak();
        b.voice.speak();
        await tester.pump();
        for (final packet in a.sent.toList()) {
          await b.calls.onMedia(packet, 'a');
        }
        for (final packet in b.sent.toList()) {
          await a.calls.onMedia(packet, 'b');
        }
        a.sent.clear();
        b.sent.clear();
        await tick(tester);
        if (second % 60 == 59) {
          expect(a.state.call?.status, 'active');
          expect(b.state.call?.status, 'active');
        }
      }
      expect(a.voice.played, 3600);
      expect(b.voice.played, 3600);
      if (video) {
        expect(b.calls.video!.usedVideo, isTrue);
        expect(a.camera.starts, hasLength(1));
        expect(b.camera.starts, isEmpty);
      }
      await end(tester);
      expect(a.voice.stopped && b.voice.stopped, isTrue);
    }, timeout: const Timeout(Duration(minutes: 3)));
  }

  testWidgets('220 outgoing microphone timeout releases the dial guard', (tester) async {
    final permission = Completer<void>();
    final phone = _Phone(microphone: () => permission.future);
    final first = expectLater(phone.calls.start('b'), throwsA(anything));
    await expectLater(phone.calls.start('b'), throwsA(anything));
    await tester.pump(const Duration(seconds: 46));
    await first;
    permission.complete();
    await tester.pump();
    expect(phone.signals, isEmpty);
    expect(phone.state.call, isNull);
    await phone.calls.start('b');
    expect(phone.state.call, isNotNull);
    phone.calls.hangup();
    await tester.pump(const Duration(seconds: 2));
  });

  testWidgets('220 cancelled microphone request cannot dial later', (tester) async {
    final permission = Completer<void>();
    final phone = _Phone(microphone: () => permission.future);
    final start = phone.calls.start('b');
    phone.calls.hangup();
    permission.complete();
    await start;
    expect(phone.signals, isEmpty);
    expect(phone.state.call, isNull);
  });

  testWidgets('219 stalled microphone cannot activate after timeout', (tester) async {
    final permission = Completer<void>();
    final phone = _Phone(microphone: () => permission.future);
    await a.calls.start('b');
    await phone.calls.onSignal('a', a.signals.first);
    final answer = phone.calls.accept();
    await tester.pump(const Duration(seconds: 45));
    await answer;
    expect(phone.state.call?.reason, 'mic');
    permission.complete();
    await tester.pump(const Duration(seconds: 1));
    expect(phone.state.call, isNull);
    await end(tester);
  });

  testWidgets('219 failed negotiation closes the accepted call', (tester) async {
    final phone = _Phone(negotiate: (_, _) async => throw StateError('offline'));
    await a.calls.start('b');
    await phone.calls.onSignal('a', a.signals.first);
    await phone.calls.accept();
    expect(phone.state.call?.reason, 'unreachable');
    await end(tester);
  });

  testWidgets('video invitation starts only the consenting caller camera', (
    tester,
  ) async {
    await a.calls.start('b', video: true);
    expect(a.camera.starts, isEmpty);
    await b.calls.onSignal('a', a.signals.first);
    expect(b.state.call?['videoRequested'], true);
    await b.calls.accept();
    for (final signal in b.signals) {
      await a.calls.onSignal('b', signal);
    }
    await tester.pump();
    expect(a.camera.starts, hasLength(1));
    expect(b.camera.starts, isEmpty);
    await end(tester);
  });

  testWidgets('audit126 late outgoing accept', (tester) async {
    var ms = 0;
    a = _Phone(elapsedMs: () => ms);
    await a.calls.start('b');
    ms = 50000;
    _testElapsed += 50000;
    await a.calls.onSignal('b', {'k': 'accept', 'id': a.signals.first['id']});
    final status = a.state.call?.status;
    await end(tester);
    expect(status, isNot('active'));
  });
  for (final delta in [60000, -60000]) {
    testWidgets('audit126 clock shift active $delta', (tester) async {
      await a.connect(b);
      b.voice.speak();
      await tester.pump();
      await a.calls.onMedia(b.sent.single, 'b');
      expect(a.state.call?.status, 'active');
      js.now = () => _testElapsed + delta;
      await tick(tester, delta > 0 ? 1 : 40);
      final status = a.state.call?.status;
      await end(tester);
      if (delta > 0) {
        expect(status, 'active');
      } else {
        expect(status, isNot('active'));
      }
    });
  }
  testWidgets('221 double answer and stale decline cannot end the new session', (tester) async {
    await a.calls.start('b');
    await b.calls.onSignal('a', a.signals.first);
    await Future.wait([b.calls.accept(), b.calls.accept()]);
    expect(b.signals.where((s) => s['k'] == 'accept'), hasLength(1));
    b.calls.declineRelay('a', 'stale');
    expect(b.state.call?.status, isNot('ended'));
    await end(tester);
  });
  testWidgets('221 decline propagates once and stops both calls', (tester) async {
    await a.calls.start('b');
    await b.calls.onSignal('a', a.signals.first);
    b.calls.hangup();
    b.calls.hangup();
    final decline = b.signals.singleWhere((s) => s['k'] == 'decline');
    await a.calls.onSignal('b', decline);
    await a.calls.onSignal('b', decline);
    expect(a.state.call?.status, isNot('ringing'));
    expect(b.state.call?.status, isNot('ringing'));
    await end(tester);
  });
  testWidgets('audit125 undated local offer', (tester) async {
    await a.calls.start('b');
    await b.calls.onSignal('a', {...a.signals.first}..remove('ts'));
    expect(b.state.call, isNull);
    await end(tester);
  });
  testWidgets('audit125 clock forward during ringing', (tester) async {
    await a.calls.start('b');
    await b.calls.onSignal('a', a.signals.first);
    expect(b.state.call?.status, 'ringing');
    js.now = () => _testElapsed + 60000;
    await b.calls.accept();
    expect(b.signals.where((s) => s['k'] == 'accept'), hasLength(1));
    await end(tester);
  });
  testWidgets('accept before overdue timer dispatch', (tester) async {
    var elapsed = 0;
    b = _Phone(elapsedMs: () => elapsed);
    await a.calls.start('b');
    await b.calls.onSignal('a', {
      ...a.signals.first,
      'ts': _testElapsed - 44900,
    });
    expect(b.calls.ringRemaining, 100);
    elapsed += 1000;
    await b.calls.accept();

    expect(b.signals.where((s) => s['k'] == 'accept'), isEmpty);
    expect(b.state.call?.status, isNot('active'));
    await end(tester);
  });
  testWidgets('future local offer', (tester) async {
    await a.calls.start('b');
    await b.calls.onSignal('a', {
      ...a.signals.first,
      'ts': _testElapsed + 600000,
    });
    expect(b.state.call, isNull);
    await end(tester);
  });
  testWidgets('local cancellation arrives first', (tester) async {
    await a.calls.start('b');
    a.calls.hangup();
    expect(a.signals.last['k'], 'end');
    await b.calls.onSignal('a', a.signals.last);
    await b.calls.onSignal('a', a.signals.first);
    expect(b.state.call, isNull);
    await a.calls.start('b');
    await b.calls.onSignal('a', a.signals.last);
    expect(b.state.call?.status, 'ringing');
    await end(tester);
  });
  testWidgets('local offer delayed 60s', (tester) async {
    await a.calls.start('b');
    await tick(tester, 60);
    expect(a.state.call, isNull);
    await b.calls.onSignal('a', a.signals.first);
    expect(b.state.call, isNull);
    await end(tester);
  });
  test('sampling coverage with nine healthy routes', () {
    final sampler = SubscriptionSampler();
    final paths = List.generate(9, (i) => i);
    final observed = <int, int>{};
    for (final t in [0, 16000, 32000, 48000, 64000]) {
      for (final k in sampler.sample(paths, (_) => false)) {
        observed[k] = t;
      }
    }
    final window = sampler.freshnessMs(paths.length, 15000);
    expect(observed.values.where((t) => 64000 - t <= window), hasLength(9));
    expect(window, lessThanOrEqualTo(120000));
  });
  const staleWifi = (medium: 'lan', kbps: 87, rttMs: 1500);

  testWidgets('camera button shows the local route and cancels a Wi-Fi check', (
    tester,
  ) async {
    a.path = staleWifi;
    await a.connect(b);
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
    tester.view.physicalSize = const Size(640, 1300);
    await tester.pump();
    expect(find.textContaining('Wi-Fi LAN'), findsOneWidget);
    expect(find.textContaining('12 kbps'), findsOneWidget);
    await tester.tap(find.bySemanticsLabel(t('callCameraOn')));
    await tester.pump();
    await tester.pump();
    expect(find.text(t('callVideoChecking')), findsOneWidget);
    await tester.tap(find.bySemanticsLabel(t('callCancelCheck')));
    await tester.pump();
    await tester.pump();
    expect(find.text(t('callVideoChecking')), findsNothing);
    expect(find.bySemanticsLabel(t('callCameraOn')), findsOneWidget);
    expect(a.camera.starts, isEmpty);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
    await end(tester);
  });

  testWidgets('12 kbps audio on stale Wi-Fi starts video from one tap', (
    tester,
  ) async {
    a.path = b.path = staleWifi;
    await a.connect(b);
    final video = a.calls.video!;
    final start = a.state.call!.startedAt;
    expect(a.voice.rate, 12000);
    expect(a.checks.single.$1, 'b');
    expect(b.checks.single.$1, 'a');
    await tick(tester, 20);
    video.toggle();
    expect(a.checks.length, 3);
    expect(a.state.call!['videoProblem'], 'callVideoChecking');
    expect(a.camera.starts, isEmpty);
    a.path = b.path = _hd;
    await tick(tester);
    expect(a.camera.starts, [true]);
    expect(a.camera.levels.first, 1);
    expect(a.state.call!['videoProblem'], isNull);
    expect(a.state.call!['cameraOn'], true);
    await b.calls.onMedia(a.sent.first, 'a');
    expect(b.calls.video!.remote.value, _image);
    expect(b.camera.starts, isEmpty);
    await tick(tester, 2);
    expect(video.captureLevel, 3);
    expect(a.camera.starts.length, 1);
    expect(a.state.call!.startedAt, start);
    await end(tester);
  });

  testWidgets('recent voice unlocks a paced Wi-Fi preview on both phones', (
    tester,
  ) async {
    a.path = b.path = (medium: 'wifi-direct', kbps: 261, rttMs: 502);
    await a.connect(b);
    a.calls.video!.toggle();
    expect(a.camera.starts, isEmpty);
    a.voice.speak();
    b.voice.speak();
    await tester.pump();
    final bad = Uint8List.fromList(b.sent.first)..last ^= 1;
    await a.calls.onMedia(bad, 'b');
    await tick(tester);
    expect(a.camera.starts, isEmpty);
    await a.calls.onMedia(b.sent.single, 'b');
    await b.calls.onMedia(a.sent.single, 'a');
    await tick(tester);
    expect(a.camera.levels, [1]);
    await b.calls.onMedia(a.sent.last, 'a');
    expect(b.calls.video!.remote.value, _image);
    expect(a.voice.played, 1);
    expect(b.voice.played, 1);
    expect(a.voice.rate, 12000);
    expect(a.state.call!['callMedium'], 'wifi-direct');
    await end(tester);
  });

  testWidgets('Wi-Fi packet loss lowers video before stopping capture', (
    tester,
  ) async {
    await a.connect(b);
    final video = a.calls.video!..toggle();
    await tester.pump();
    b.voice.speak();
    await tester.pump();
    await a.calls.onMedia(b.sent.single, 'b');
    for (var batch = 0; batch < 2; batch++) {
      for (var i = 0; i < 3; i++) {
        b.voice.speak();
        await tester.pump();
      }
      await a.calls.onMedia(b.sent.last, 'b');
      await tick(tester);
      expect(video.level, batch == 0 ? 1 : 0);
      expect(a.camera.stops, batch);
    }
    expect(a.state.call!['videoProblem'], 'callVideoWeakWifi');
    expect(a.voice.stopped, isFalse);
    await tick(tester, 5);
    expect(a.camera.starts.length, 1);
    await end(tester);
  });

  testWidgets(
    'Wi-Fi recovery cannot open a cancelled camera or bypass consent',
    (tester) async {
      a.path = staleWifi;
      await a.connect(b);
      final video = a.calls.video!;
      video.toggle();
      await tick(tester, 2);
      video.toggle();
      a.path = _fast;
      await tick(tester, 3);
      expect(a.state.call!['cameraPending'], false);
      expect(a.camera.starts, isEmpty);
      a.path = staleWifi;
      await tick(tester);
      video.toggle();
      a.camera.allowed = false;
      a.path = _fast;
      await tick(tester);
      expect(a.state.call!['videoProblem'], 'callVideoPermission');
      expect(a.camera.starts, isEmpty);
      await end(tester);
    },
  );

  for (final link in [staleWifi, _ble]) {
    testWidgets('bounded video request on ${link.medium} leaves only audio', (
      tester,
    ) async {
      a.path = link;
      await a.connect(b);
      a.calls.video!.toggle();
      await tick(tester, 9);
      expect(a.state.call!['cameraPending'], false);
      expect(
        a.state.call!['videoProblem'],
        link == _ble ? 'callVideoBluetooth' : 'callVideoWeakWifi',
      );
      expect(a.checks.length, lessThanOrEqualTo(4));
      expect(a.voice.stopped, isFalse);
      expect(a.sent, isEmpty);
      a.path = _fast;
      await tick(tester, 5);
      expect(a.state.call!['videoProblem'], isNull);
      expect(a.camera.starts, isEmpty);
      await end(tester);
    });
  }

  testWidgets(
    'Bluetooth waits for a verified Wi-Fi path before sending video',
    (tester) async {
      a.path = _ble;
      await a.connect(b);
      a.calls.video!.toggle();
      await tick(tester, 6);
      expect(a.state.call!['callMedium'], 'ble');
      expect(a.sent, isEmpty);
      expect(a.camera.starts, isEmpty);
      a.path = _fast;
      await tick(tester);
      expect(a.state.call!['callMedium'], 'lan');
      expect(a.camera.starts, [true]);
      expect(a.sent.single.first, videoTag);
      await end(tester);
    },
  );

  testWidgets('hangup or audio-only mode cancels an outstanding check', (
    tester,
  ) async {
    a.path = b.path = staleWifi;
    await a.connect(b);
    a.calls.video!.toggle();
    b.calls.video!.toggle();
    b.calls.video!.dismissVideo();
    a.calls.hangup();
    a.path = b.path = _hd;
    await tick(tester, 10);
    expect(a.state.call, isNull);
    expect(b.state.call!['cameraPending'], false);
    expect(a.camera.starts, isEmpty);
    expect(b.camera.starts, isEmpty);
    await end(tester);
  });

  testWidgets(
    'Android only offers WebRTC and an older peer remains audio-only',
    (tester) async {
      a = _Phone(
        android: AndroidCallCamera(),
        config: const DirectConfig(lan: true),
      );
      await a.connect(b);
      final offer = a.signals.first;
      expect(offer['directRtc'], 1);
      for (final k in ['video', 'avc', 'adaptiveFps']) {
        expect(offer.containsKey(k), false);
      }
      expect(a.calls.video, isNull);
      expect(b.calls.video, isNull);
      expect(a.state.call?.status, 'active');
      await end(tester);
    },
  );

  testWidgets(
    'confirmed media stall repairs only a resumable call and preserves its identity',
    (tester) async {
      const channel = MethodChannel('messenger/directRtc');
      final bridge = tester.binding.defaultBinaryMessenger;
      bridge.setMockMethodCallHandler(channel, (_) async => true);
      addTearDown(() => bridge.setMockMethodCallHandler(channel, null));
      a = _Phone(
        android: AndroidCallCamera(),
        config: const DirectConfig(lan: true),
        handover: true,
        repair: true,
      );
      await a.calls.start('b');
      final id = a.signals.single['id'] as String;
      await a.calls.onSignal('b', {
        'k': 'accept',
        'id': id,
        'directRtc': 1,
        'wifiRtc': 1,
        'reopenVideo': 1,
      });
      await tester.pump();
      final video = a.calls.video!;
      final old = video.media!;
      await old.onNative(MethodCall('connected', {'token': id}));
      MethodCall stall(String token, int ms) =>
          MethodCall('mediaStall', {'token': token, 'data': ms});
      await old.onNative(stall(id, 6000));
      expect(old.closed, false);
      a.routeReady = true;
      expect(await old.onNative(stall(id, 4000)), false);
      expect(await old.onNative(stall('other', 8000)), false);
      expect(old.closed, false);
      await old.onNative(stall(id, 6000));
      expect(old.closed, true);
      expect(a.state.call?['repairRtc'], true);
      a.path = (medium: 'mobile', kbps: 4000, rttMs: 50);
      a.calls.transportReady('b', id);
      await tester.pump();
      final next = video.media!;
      await next.start();
      await next.onNative(MethodCall('connected', {'token': next.token}));
      await next.onNative(stall(next.token, 8000));
      expect(next.closed, false);
      expect(a.state.call?.id, id);
      expect(a.voice.stopped, false);
      expect(a.signals.where((s) => s['k'] == 'end'), isEmpty);
      await end(tester);
    },
  );

  for (final stopped in [false, true]) {
    testWidgets(
      'Android Wi-Fi to cellular preserves active camera unless stopped=$stopped',
      (tester) async {
        const channel = MethodChannel('messenger/directRtc');
        const permission = MethodChannel('messenger/callVideo');
        final bridge = tester.binding.defaultBinaryMessenger;
        final commands = <MethodCall>[];
        bridge.setMockMethodCallHandler(channel, (call) async {
          commands.add(call);
          return true;
        });
        bridge.setMockMethodCallHandler(permission, (_) async => true);
        addTearDown(() {
          bridge.setMockMethodCallHandler(channel, null);
          bridge.setMockMethodCallHandler(permission, null);
        });
        a = _Phone(
          android: AndroidCallCamera(),
          config: const DirectConfig(lan: true),
        );
        await a.calls.start('b');
        final id = a.signals.single['id'] as String;
        await a.calls.onSignal('b', {
          'k': 'accept',
          'id': id,
          'directRtc': 1,
          'reopenVideo': 1,
        });
        final video = a.calls.video!;
        video.toggle();
        await tester.pump();
        final old = video.media!;
        await old.onNative(MethodCall('connected', {'token': id}));
        await tester.pump();
        video.switchCamera();
        await tester.pump();
        expect(a.state.call?['cameraOn'], true);
        await old.onNative(
          MethodCall('reconnecting', {'token': id, 'data': true}),
        );
        await tick(tester);
        await old.onNative(
          MethodCall('reconnecting', {'token': id, 'data': false}),
        );
        expect(old.closed, false);
        expect(a.state.call?['cameraOn'], true);
        a.calls.repairingControl('b', id);
        await tick(tester);
        expect(video.media, same(old));
        expect(old.closed, false);
        expect(a.state.call?['cameraOn'], true);
        expect(commands.where((c) => c.method == 'end'), isEmpty);
        await old.onNative(
          MethodCall('reconnecting', {'token': id, 'data': true}),
        );
        a.calls.repairingControl('b', id);
        expect(old.closed, true);
        expect(a.state.call?['cameraPending'], true);
        if (stopped) video.toggle();
        a.path = (medium: 'mobile', kbps: 4000, rttMs: 50);
        a.calls.transportReady('b', id);
        await tester.pump();
        final next = video.media!;
        expect(a.calls.video, same(video));
        expect(next.token, isNot(id));
        expect(next.config.lan, isFalse);
        expect(a.voice.stopped, isFalse);
        expect(a.state.call?.id, id);
        expect(next.started, !stopped);
        await next.start();
        await next.onNative(MethodCall('connected', {'token': next.token}));
        await tester.pump();
        final capture = commands.where(
          (c) => c.method == 'camera' && c.arguments['token'] == next.token,
        );
        expect(capture.length, stopped ? 0 : 1);
        if (!stopped) expect(capture.single.arguments['front'], false);
        expect(a.state.call?['cameraOn'], !stopped);
        expect(a.state.call?['repairRtc'], false);
        await end(tester);
      },
    );
  }

  testWidgets(
    'Wi-Fi retains a working video button after a failed media start',
    (tester) async {
      const channel = MethodChannel('messenger/directRtc');
      final bridge = tester.binding.defaultBinaryMessenger;
      final methods = <MethodCall>[];
      bridge.setMockMethodCallHandler(channel, (c) async {
        methods.add(c);
        return true;
      });
      addTearDown(() => bridge.setMockMethodCallHandler(channel, null));
      a = _Phone(
        android: AndroidCallCamera(),
        config: const DirectConfig(lan: true),
      );
      a.path = (medium: 'lan', kbps: 20000, rttMs: 4);
      await a.calls.start('b');
      final id = a.signals.single['id'];
      expect(a.signals.single['reopenVideo'], 1);
      await a.calls.onSignal('b', {
        'k': 'accept',
        'directRtc': 1,
        'reopenVideo': 1,
        'id': id,
      });
      await tester.pump();
      expect(methods, isEmpty);
      final old = a.calls.video!;
      old.toggle();
      await tester.pump();
      expect(methods.single.method, 'start');
      await old.media!.onNative(MethodCall('failed', {'token': id}));
      await tester.pump();
      expect(a.state.call?['videoCapable'], true);
      expect(a.state.call?['cameraOn'], false);
      expect(a.state.call?.status, 'active');
      expect(a.state.call?['videoProblem'], 'rtcVideoRetry');
      final current = a.calls.video!;
      expect(current, isNot(same(old)));
      current.toggle();
      await tester.pump();
      expect(methods.map((m) => m.method), ['start', 'end', 'start']);
      final next = methods.last.arguments['token'];
      expect(next, isNot(id));
      expect(
        await current.media!.onNative(MethodCall('failed', {'token': id})),
        false,
      );
      expect(current.media!.closed, false);
      a.calls.hangup();
      await tester.pump(const Duration(seconds: 1));
    },
  );

  testWidgets('Wi-Fi Aware keeps audio after a video service failure', (
    tester,
  ) async {
    const channel = MethodChannel('messenger/directRtc');
    final bridge = tester.binding.defaultBinaryMessenger;
    final methods = <String>[];
    bridge.setMockMethodCallHandler(channel, (c) async {
      methods.add(c.method);
      return true;
    });
    addTearDown(() => bridge.setMockMethodCallHandler(channel, null));
    a = _Phone(
      android: AndroidCallCamera(),
      config: const DirectConfig(lan: true),
    );
    a.path = (medium: 'wifi-aware', kbps: 20000, rttMs: 4);
    await a.calls.start('b');
    final id = a.signals.single['id'];
    await a.calls.onSignal('b', {'k': 'accept', 'directRtc': 1, 'id': id});
    await tester.pump();
    expect(methods, isEmpty);
    final video = a.calls.video!;
    video.toggle();
    await tester.pump();
    expect(methods, ['start']);
    await video.media!.onNative(MethodCall('failed', {'token': id}));
    await tester.pump();
    expect(a.state.call?.status, 'active');
    expect(a.state.call?['videoProblem'], 'callAwareUnavailable');
    expect(a.state.call?['cameraOn'], false);
    expect(methods, ['start', 'end']);
    a.calls.hangup();
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets(
    'WebRTC starts only after acceptance, respects permission and releases on hangup',
    (tester) async {
      const channel = MethodChannel('messenger/directRtc');
      const permission = MethodChannel('messenger/callVideo');
      final bridge = tester.binding.defaultBinaryMessenger;
      final methods = <String>[];
      bridge.setMockMethodCallHandler(channel, (c) async {
        methods.add(c.method);
        return true;
      });
      bridge.setMockMethodCallHandler(permission, (c) async => false);
      addTearDown(() {
        bridge.setMockMethodCallHandler(channel, null);
        bridge.setMockMethodCallHandler(permission, null);
      });
      a = _Phone(
        android: AndroidCallCamera(),
        config: const DirectConfig(lan: true),
      );
      await a.calls.start('b');
      expect(methods, isEmpty);
      final id = a.signals.single['id'];
      await a.calls.onSignal('b', {'k': 'accept', 'directRtc': 1, 'id': id});
      await tester.pump();
      expect(methods, ['start']);
      final video = a.calls.video!;
      Future<Object?> notify(String name, Object? data) =>
          video.media!.onNative(MethodCall(name, {'token': id, 'data': data}));
      await notify('mediaRoute', 'wifi');
      await video.media!.onNative(MethodCall('connected', {'token': id}));
      expect(a.state.call?['directRtc'], true);
      expect(a.state.call?['mediaRoute'], 'wifi');
      await notify('voiceStats', {'roundTripMs': 138, 'voiceJitterMs': 17,
          'lossPercent': 3, 'unexpected': 'omit'});
      expect(a.state.call?.stats?['roundTripMs'], 138);
      expect(a.state.call?.stats?['voiceJitterMs'], 17);
      expect(a.state.call?.stats?['lossPercent'], 3);
      expect(a.state.call?.stats?['unexpected'], isNull);
      await notify('uploadLimited', true);
      expect(a.state.call?['uploadLimited'], true);
      await tester.pump();
      var changes = 0;
      void onChange() => changes++;
      a.state.addListener(onChange);
      for (var i = 0; i < 30; i++) {
        await notify('uploadLimited', true);
        await tester.pump();
      }
      expect(changes, 0);
      a.state.call!['cameraOn'] = true;
      for (var i = 0; i < 30; i++) {
        await notify('videoStats', <String, Object?>{'fps': 30});
        await tester.pump();
      }
      expect(changes, 1);
      await notify('videoStats', <String, Object?>{'fps': 20});
      await tester.pump();
      expect(changes, 2);
      a.state.call!['cameraOn'] = false;
      changes = 0;
      await notify('uploadLimited', false);
      await tester.pump();
      expect(changes, 1);
      a.state.removeListener(onChange);
      await notify('uploadLimited', true);
      video.receivedFps = 30;
      await notify('reconnecting', true);
      expect(video.receivedFps, 0);
      await notify('reconnecting', false);
      expect(a.state.call?['uploadLimited'], false);
      video.toggle();
      await tester.pump();
      expect(a.state.call?['videoProblem'], 'callVideoPermission');
      expect(methods, ['start']);
      a.calls.hangup();
      await tester.pump(const Duration(seconds: 1));
      expect(methods, ['start', 'end']);
      expect(a.loggedQuality, {
        'webrtc': 1, 'rtt': 138, 'jitter': 17, 'loss': 3, 'peakLoss': 3,
        'interruptions': 1, 'upload': 1,
      });
      expect(a.calls.finishedQuality, isNull);
      expect(await video.media!.camera(true, true), false);
    },
  );

  Future<void> startPackets(
    WidgetTester tester, {
    int frames = fastCallBatch,
  }) async {
    a.path = b.path = (medium: 'mobile', kbps: 3200, rttMs: 40);
    await a.connect(b);
    for (final tag in [1, 2, 3, 4]) {
      b.voice.capture(List.generate(frames, (_) => Uint8List.fromList([tag])));
      await tester.pump();
    }
    await a.calls.onMedia(b.sent[0], null, relayPeer: 'b');
    expect(a.voice.order, [1]);
  }

  test('voice spacing follows batch duration and resets across discontinuities', () {
    final timing = VoiceTiming();
    expect(timing.jitterMs, isNull);
    expect(timing.reorderMs, 18);
    for (var i = 0; i < 8; i++) {
      timing.observe(i.isEven ? 40 : 60, i.isEven ? fastCallBatch : callBatch);
    }
    expect(timing.jitterMs, 0);
    expect(timing.reorderMs, 8);
    expect(timing.videoLimit, 3);
    for (var i = 0; i < 32; i++) {
      timing.observe(i.isEven ? 75 : 5, fastCallBatch);
    }
    expect(timing.jitterMs, greaterThan(32));
    expect(timing.videoLimit, 1);
    expect(timing.reorderMs, 18);
    timing.observe(1000, callBatch);
    expect(timing.jitterMs, isNull);
    expect(timing.videoLimit, 3);
    expect(timing.reorderMs, 18);
  });

  testWidgets('short inversion restores genuine speech once, in order', (
    tester,
  ) async {
    await startPackets(tester);
    _testElapsed += 45;
    var acknowledgements = 0;
    for (final index in [2, 2]) {
      await a.calls.onMedia(
        b.sent[index],
        null,
        relayPeer: 'b',
        onAudio: () => acknowledgements++,
      );
    }
    await tester.pump(const Duration(milliseconds: 12));
    expect(a.voice.order, [1]);
    expect(acknowledgements, 1);
    await a.calls.onMedia(b.sent[1], null, relayPeer: 'b');
    await a.calls.onMedia(b.sent[1], null, relayPeer: 'b');
    expect(a.voice.order, [1, 2, 3]);
    await tick(tester);
    expect(a.voice.concealed, 0);
    expect(a.state.call!.stats!['reordered'], 1);
    expect(a.state.call!.stats!['missed'], 0);
    expect(a.voice.rate, 48000);
    await end(tester);
  });

  testWidgets(
    'an invalid predecessor cannot delay or replace loss concealment',
    (tester) async {
      await startPackets(tester, frames: callBatch);
      _testElapsed += 42;
      await a.calls.onMedia(b.sent[2], null, relayPeer: 'b');
      await tester.pump(const Duration(milliseconds: 17));
      final corrupt = Uint8List.fromList(b.sent[1]);
      corrupt.last ^= 1;
      await a.calls.onMedia(corrupt, null, relayPeer: 'b');
      await a.calls.onMedia(b.sent[2], null, relayPeer: 'b');
      expect(a.voice.order, [1]);
      await tester.pump(const Duration(milliseconds: 1));
      expect(a.voice.order, [1, 3]);
      expect(a.voice.concealed, 1);
      await a.calls.onMedia(b.sent[1], null, relayPeer: 'b');
      await tick(tester);
      expect(a.voice.order, [1, 3]);
      expect(a.state.call!.stats!['missed'], 1);
      expect(a.state.call!.stats!['reordered'], 0);
      await end(tester);
    },
  );

  testWidgets('40 ms voice packets cannot wait past a second packet duration', (
    tester,
  ) async {
    await startPackets(tester);
    _testElapsed += 76;
    await a.calls.onMedia(b.sent[2], null, relayPeer: 'b');
    await tester.pump(const Duration(milliseconds: 3));
    expect(a.voice.order, [1]);
    await tester.pump(const Duration(milliseconds: 1));
    expect(a.voice.order, [1, 3]);
    expect(a.voice.concealed, 1);
    await end(tester);
  });

  testWidgets(
    'another packet releases the pending batch without extending the queue',
    (tester) async {
      await startPackets(tester);
      for (final i in [2, 3, 1]) {
        await a.calls.onMedia(b.sent[i], null, relayPeer: 'b');
      }
      expect(a.voice.order, [1, 3, 4]);
      await end(tester);
      expect(a.voice.concealed, 1);
    },
  );

  testWidgets('retired links, handover and hangup discard queued speech', (
    tester,
  ) async {
    await startPackets(tester);
    var active = true;
    await a.calls.onMedia(
      b.sent[2],
      null,
      relayPeer: 'b',
      active: () => active,
    );
    active = false;
    await tester.pump(const Duration(milliseconds: 25));
    expect(a.voice.order, [1]);
    await a.calls.onMedia(b.sent[2], null, relayPeer: 'b');
    a.calls.reconnectingRtc('b', a.state.call!.id!);
    await tester.pump(const Duration(milliseconds: 25));
    expect(a.voice.order, [1]);
    await a.calls.onMedia(b.sent[1], null, relayPeer: 'b');
    await a.calls.onMedia(b.sent[3], null, relayPeer: 'b');
    await end(tester);
    expect(a.voice.order, [1, 2]);
    expect(a.voice.concealed, 0);
  });

  test('JPEG targets follow the transport budget and the frame interval', () {
    for (final speed in [relayFastBudget, mediumFrameBudget, relayHdBudget]) {
      final bytes = relayJpegTarget(3, speed, 40);
      expect(bytes, inInclusiveRange(36000, 42000));
      expect(frameIntervalMs(3, bytes, speed), frameIntervalMs(3, 0, speed));
    }
    expect(relayJpegTarget(2, 3200, 40), inInclusiveRange(14000, 15000));
    expect(relayJpegTarget(1, 240, 850), 4000);
    expect(relayJpegTarget(2, 0, 0), 0);
  });

  testWidgets('live video rates fit the compact call details', (tester) async {
    a.path = b.path = (medium: 'mobile', kbps: 3200, rttMs: 65);
    await a.connect(b);
    final video = a.calls.video!;
    for (var i = 0; i < 21; i++) {
      video.receive(i, _image);
      video.receive(i, _image); // Duplicate frames must not inflate FPS.
    }
    await tick(tester);
    expect(video.receivedFps, 21);
    video.remote.value = null;
    a.state.call = {
      ...?a.state.call,
      'simplexCall': true,
      'stats': {...?a.state.call?.stats, 'reordered': 3, 'missed': 1,
          'voiceJitterMs': 13, 'concealed': 2, 'playoutDrops': 1},
    };
    await pumpScreen(
      tester,
      CallOverlay(
        state: a.state,
        video: video,
        onRing: (_) {},
        onKeepAwake: (_) {},
      ),
      theme: Brightness.dark,
      settle: false,
    );
    tester.view.physicalSize = const Size(640, 1300);
    await tester.pump();
    await tester.tap(find.textContaining('48 kbps'));
    await tester.pump();
    expect(
      find.textContaining(t('callVideoRates', {'in': 21, 'out': 0})),
      findsOneWidget,
    );
    expect(
      find.textContaining(t('callVoiceGaps', {'reordered': 3, 'missed': 1})),
      findsOneWidget,
    );
    expect(find.textContaining('48 kbps'), findsOneWidget);
    expect(find.textContaining(t('callVoiceJitter', {'ms': 13})), findsOneWidget);
    expect(find.textContaining(t('callVoiceRecovery',
        {'concealed': 2, 'dropped': 1})), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
    await end(tester);
  });

  testWidgets('packet loss reduces internet quality without killing video', (
    tester,
  ) async {
    a.path = b.path = (medium: 'mobile', kbps: 3200, rttMs: 40);
    await a.connect(b);
    final video = a.calls.video!;
    video.toggle();
    await tester.pump();
    b.voice.speak();
    await tester.pump();
    await a.calls.onMedia(b.sent.single, null, relayPeer: 'b');
    for (var i = 0; i < 3; i++) {
      b.voice.speak();
      await tester.pump();
    }
    await a.calls.onMedia(b.sent.last, null, relayPeer: 'b');
    await tick(tester);
    expect(a.voice.rate, 16000);
    expect(video.captureLevel, 1);
    expect(a.camera.stops, 0);
    await end(tester);
  });

  testWidgets('a slow first Wi-Fi sample recovers to SD and HD in one call', (
    tester,
  ) async {
    a.path = b.path = (medium: 'lan', kbps: 1878, rttMs: 70);
    await a.connect(b);
    final video = a.calls.video!;
    video.toggle();
    await tester.pump();
    expect(a.camera.levels.single, 1);
    expect(a.voice.rate, 24000);
    a.path = (medium: 'lan', kbps: 2922, rttMs: 45);
    await tick(tester, 3);
    expect(video.captureLevel, 2);
    a.path = (medium: 'lan', kbps: 8753, rttMs: 30);
    await tick(tester, 2);
    expect(video.captureLevel, 2);
    await tick(tester);
    expect(video.captureLevel, 3);
    expect(a.voice.rate, 32000);
    await tester.pump(const Duration(seconds: 2));
    expect(a.camera.levels.last, 3);
    expect(a.camera.starts.length, 1);
    a.path = (medium: 'lan', kbps: 1874, rttMs: 210);
    expect(video.captureLevel, 1);
    await end(tester);
  });

  testWidgets('top right video status follows receive-only, route and FPS', (
    tester,
  ) async {
    await a.connect(b);
    final video = a.calls.video!;
    video.remote.value = textureFrame(7, 6, 1);
    video.receivedFps = 21;
    await pumpScreen(
      tester,
      CallOverlay(
        state: a.state,
        video: video,
        onKeepAwake: (_) {},
        onRing: (_) {},
      ),
      theme: Brightness.dark,
      settle: false,
    );
    await tester.pump();
    expect(find.text('Wi-Fi LAN'), findsOneWidget);
    expect(find.text('21'), findsOneWidget);
    expect(find.text('0 FPS'), findsOneWidget);
    final status = find.byKey(const ValueKey('callVideoStatus'));
    expect(tester.getTopRight(status).dx, greaterThan(350));
    a.path = (medium: 'mobile', kbps: 14400, rttMs: 60);
    a.state.call = {...a.state.call!, 'simplexCall': true, 'cameraOn': true};
    video.sentFps = 19;
    video.local.value = textureFrame(9, 4, 1);
    final original = video.local.value;
    await tester.pump();
    expect(find.textContaining('WebRTC'), findsWidgets);
    expect(find.text('19 FPS'), findsOneWidget);
    expect(find.byType(Texture), findsNWidgets(2));
    await tester.tap(status);
    await tester.pump();
    expect(find.text('HD 720p'), findsNothing);
    expect(find.textContaining('Auto'), findsNothing);
    expect(find.textContaining('Econom'), findsNothing);
    expect(video.local.value, same(original));
    a.state.call = {
      ...a.state.call!,
      'directRtc': true,
      'mediaRoute': 'wifi',
      'videoStats': {
        'fps': 25,
        'width': 1280,
        'height': 720,
        'codec': 'VP8',
        'kbps': 3800,
        'cap': 60,
      },
      'uploadLimited': true,
    };
    // State notifications are coalesced in a microtask. The texture itself
    // does not change, so the first pump only schedules the overlay rebuild.
    await tester.pump();
    await tester.pump();
    expect(find.text('Wi-Fi'), findsOneWidget);
    expect(find.text('Slow upload'), findsOneWidget);
    expect(find.text('25 FPS'), findsOneWidget);
    expect(find.text('VP8 · 3800 kbps'), findsOneWidget);
    await tester.tap(status);
    await tester.pump();
    expect(find.text('VP8 · 3800 kbps'), findsNothing);
    a.state.call = {
      ...a.state.call!,
      'mediaRoute': 'mobile',
      'videoStats': null,
      'uploadLimited': false,
    };
    await tester.pump();
    await tester.pump();
    expect(find.text('– FPS'), findsOneWidget);
    expect(find.text('19 FPS'), findsNothing);
    expect(find.text('mobile data'), findsOneWidget);
    expect(find.text('Slow upload'), findsNothing);
    expect(video.local.value, same(original));
    await tester.pumpWidget(const SizedBox.shrink());
    await end(tester);
  });

  testWidgets('transport simulator updates pacing on a slow mobile reply', (
    tester,
  ) async {
    a.path = b.path = (medium: 'mobile', kbps: 2000, rttMs: 50);
    await a.connect(b);
    final video = a.calls.video!;
    a.path = (medium: 'mobile', kbps: relayHdBudget, rttMs: 120);
    await tick(tester, 2);
    expect(video.level, 2);
    await tick(tester);
    expect(video.level, 3);
    expect(video.captureLevel, 3);
    a.path = (medium: 'mobile', kbps: relayHdBudget, rttMs: 240);
    expect(video.captureLevel, 3);
    a.path = (medium: 'mobile', kbps: relayHdBudget, rttMs: 321);
    expect(video.captureLevel, 2);
    await end(tester);
  });

  test('fast relay HD keeps the byte cap and backs off on slower links', () {
    final small = frameIntervalMs(3, 18000, relayHdBudget);
    final large = frameIntervalMs(3, 59000, relayHdBudget);
    expect(relayIntervalMs(small, 65), 67);
    expect(relayIntervalMs(small, 90), 67);
    expect(relayIntervalMs(small, 121), 100);
    expect(relayIntervalMs(small, 0), 100);
    expect(relayIntervalMs(large, 30), large);
    expect(large, greaterThan(100));
    expect(relayIntervalMs(frameIntervalMs(1, 2000, 600), 30), 200);
  });

  test('Wi-Fi raises frame rate only within the measured bandwidth', () {
    expect(frameIntervalMs(3, 24000, 14000, local: true), 42);
    expect(frameIntervalMs(2, 15000, 5000, local: true), 50);
    expect(frameIntervalMs(3, 60000, 12000, local: true), greaterThan(67));
    expect(frameIntervalMs(1, 5000, 1000, local: true), 200);
  });

  test('HD needs a measured fast link and video is paced by frame size', () {
    expect(callQuality(_hd, false).level, 3);
    expect(callQuality((medium: 'lan', kbps: 20000, rttMs: 0), false).level, 2);
    expect(
      callQuality((medium: 'wifi-aware', kbps: 12000, rttMs: 81), false).level,
      2,
    );
    expect(
      callQuality((medium: 'wifi-direct', kbps: 12000, rttMs: 80), false).level,
      3,
    );
    expect(frameIntervalMs(3, 24000, relayFastBudget), 42);
    expect(frameIntervalMs(2, 18000, 5000), 67);
    expect(frameIntervalMs(1, 18000, 600), greaterThan(400));
    expect(frameIntervalMs(3, 60000, 12000), greaterThan(67));
  });

  testWidgets(
    'simulated HD link reacts to bandwidth without reopening capture',
    (tester) async {
      a.path = b.path = _hd;
      await a.connect(b);
      expect(a.calls.video!.captureLevel, 3);
      expect(b.calls.video!.captureLevel, 3);
      a.calls.video!.toggle();
      await tester.pump();
      expect(a.camera.hdStarts, [true]);
      expect(a.camera.levels, [3]);
      await tester.pump(const Duration(milliseconds: 90));
      expect(a.camera.levels.last, 3);
      expect(b.calls.video!.captureLevel, 3);
      a.path = _fast;
      await tick(tester);
      expect(a.calls.video!.captureLevel, 2);
      a.path = _hd;
      await tick(tester, 2);
      expect(a.calls.video!.captureLevel, 2);
      await tick(tester);
      expect(a.calls.video!.captureLevel, 3);
      expect(a.camera.starts.length, 1);
      await end(tester);
    },
  );

  testWidgets('video v1 peer receives only the previous SD profile', (
    tester,
  ) async {
    a.path = b.path = _hd;
    await a.calls.start('b');
    await b.calls.onSignal('a', Map.of(a.signals.first)..remove('hd'));
    await b.calls.accept();
    expect(b.signals.singleWhere((s) => s['k'] == 'accept')['hd'], isNull);
    for (final signal in b.signals) {
      await a.calls.onSignal('b', signal);
    }
    a.calls.video!.toggle();
    await tester.pump();
    expect(a.camera.hdStarts, [false]);
    expect(a.camera.levels, [2]);
    await b.calls.onMedia(a.sent.single, 'a');
    expect(b.calls.video!.remote.value, _image);
    await end(tester);
  });

  testWidgets('queue congestion reduces video quality independently of audio', (
    tester,
  ) async {
    a.path = b.path = _hd;
    await a.connect(b);
    a.writable = false;
    a.calls.video!.toggle();
    await tester.pump();
    expect(a.calls.video!.captureLevel, 2);
    await tester.pump(const Duration(milliseconds: 90));
    expect(a.calls.video!.captureLevel, 1);
    a.writable = true;
    await tick(tester, 3);
    expect(a.calls.video!.captureLevel, 1);
    await tick(tester);
    expect(a.calls.video!.captureLevel, 3);
    expect(a.voice.rate, 32000);
    await end(tester);
  });

  testWidgets('Android receives a binary envelope and reports a busy writer', (
    tester,
  ) async {
    const channel = MethodChannel('messenger/callVideo');
    final messenger = tester.binding.defaultBinaryMessenger;
    final packet = Uint8List(60030)
      ..[0] = 4
      ..[1] = 1;
    final methods = <String>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      methods.add(call.method);
      if (call.method == 'start') {
        expect(call.arguments, {'front': true, 'hd': true});
        return null;
      }
      expect(call.arguments['bytes'], isA<Uint8List>());
      expect(call.arguments['bytes'], packet);
      expect(call.arguments['node'], 'node');
      return false;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    expect(await AndroidCallCamera.transmit('node', packet), false);
    expect(methods, ['sendVideo']);
  });

  testWidgets(
    '720p JPEG survives encryption and the local preview is downsampled',
    (tester) async {
      a.path = b.path = _hd;
      await a.connect(b);
      final image = img.encodeJpg(
        img.decodePng(fixturePng(1280, 720))!,
        quality: 55,
      );
      final frame = Uint8List.fromList([1, ...image]);
      expect(isVideoImage(frame), isTrue);
      a.camera.waiting = Completer<Uint8List?>();
      a.calls.video!.toggle();
      await tester.pump();
      a.camera.waiting!.complete(frame);
      await tester.pump();
      expect(a.sent.single.length, frame.length + 30);
      await b.calls.onMedia(a.sent.single, 'a');
      expect(b.calls.video!.remote.value, frame);
      b.calls.video!.local.value = Uint8List.fromList([3, ...image]);
      b.state.call!['cameraOn'] = true;
      await tester.runAsync(() async {
        await pumpScreen(
          tester,
          CallOverlay(
            state: b.state,
            video: b.calls.video,
            onKeepAwake: (_) {},
            onRing: (_) {},
          ),
          theme: Brightness.dark,
          settle: false,
        );
        await Future<void>.delayed(const Duration(milliseconds: 300));
      });
      await tester.pump();
      expect(
        tester
            .widgetList<RawImage>(find.byType(RawImage))
            .map((e) => e.image?.width),
        containsAll([1280, 320]),
      );
      expect(
        tester
            .widgetList<RotatedBox>(find.byType(RotatedBox))
            .map((e) => e.quarterTurns),
        containsAll([1, 3]),
      );
      final thumb = find.byKey(const ValueKey('callThumbnail'));
      final self = find.byKey(const ValueKey('self'));
      final peer = find.byKey(const ValueKey('peer'));
      expect(tester.getSize(self).width, lessThan(tester.getSize(peer).width));
      await tester.tap(thumb);
      await tester.pump();
      expect(
        tester.getSize(self).width,
        greaterThan(tester.getSize(peer).width),
      );
      expect(b.calls.video!.remote.value, frame);
      await tester.tap(thumb);
      await tester.pump();
      expect(tester.getSize(self).width, lessThan(tester.getSize(peer).width));
      expect(find.textContaining('HD 720p'), findsNothing);
      await tester.tap(find.byKey(const ValueKey('callVideoStatus')));
      await tester.pump();
      expect(find.text('HD 720p'), findsNothing);
      expect(b.calls.video!.remote.value, frame);
      await tester.pumpWidget(const SizedBox.shrink());
      await end(tester);
    },
  );

  testWidgets(
    'mobile delay reduces video and restores quality after stable samples',
    (tester) async {
      CallPath mobile(int ms) =>
          (medium: 'mobile', kbps: relayVideoBudget(ms), rttMs: ms);
      a.path = b.path = mobile(100);
      await a.connect(b);
      final video = a.calls.video!;
      video.toggle();
      await tester.pump();
      expect(video.captureLevel, 2);
      a.path = mobile(400);
      await tick(tester);
      expect(video.captureLevel, 1);
      expect(a.voice.rate, 20000);
      expect(a.state.call!['relayRttMs'], 400);
      a.path = mobile(800);
      await tick(tester);
      expect(a.voice.rate, 16000);
      expect(frameIntervalMs(1, 15000, a.path!.kbps), greaterThan(800));
      a.path = mobile(95);
      await tick(tester, 2);
      expect(video.captureLevel, 1);
      await tick(tester);
      expect(video.captureLevel, 2);
      expect(a.voice.rate, 48000);
      expect(a.camera.starts.length, 1);
      expect(a.camera.stops, 0);
      await end(tester);
    },
  );

  testWidgets('only one missing authenticated relay batch may be concealed', (
    tester,
  ) async {
    a.path = b.path = (medium: 'mobile', kbps: 2000, rttMs: 65);
    await a.connect(b);
    Future<void> deliver(int skip, int after) async {
      for (int i = 0; i <= skip; ++i) {
        b.voice.batch();
        await tester.pump();
      }
      _testElapsed += after;
      final frame = b.sent.last;
      await a.calls.onMedia(frame, null, relayPeer: 'b');
      await a.calls.onMedia(frame, null, relayPeer: 'b');
    }

    await deliver(0, 0);
    await deliver(1, 120);
    expect(a.voice.concealed, 1);
    await deliver(2, 180);
    await deliver(1, 700);
    expect(a.voice.concealed, 1);
    expect(a.voice.played, 4);
    await end(tester);
  });

  testWidgets('reopened transport alone cannot extend recovery indefinitely', (
    tester,
  ) async {
    await a.connect(b);
    b.voice.speak();
    await tester.pump();
    await a.calls.onMedia(b.sent.single, 'b');
    final id = a.state.call!.id!;
    a.path = null;
    a.calls.reconnectingRtc('b', id);
    await tick(tester, 16);
    expect(a.state.call?.status, 'active');
    a.path = (medium: 'mobile', kbps: 4000, rttMs: 50);
    a.calls.transportReady('b', id);
    await tick(tester, 13);
    expect(a.state.call?['repairRtc'], true);
    a.calls.reconnectingRtc('b', id);
    await tick(tester);
    expect(a.state.call?.reason, 'lost');
    expect(a.loggedQuality?['cause'], 2);
    expect(a.loggedQuality?['interruptions'], 1);
    await end(tester);
  });

  testWidgets('WebRTC recovery is bounded by the last authenticated audio', (
    tester,
  ) async {
    a = _Phone(repair: true);
    await a.connect(b);
    b.voice.speak();
    await tester.pump();
    await a.calls.onMedia(b.sent.single, 'b');
    await tick(tester, 20);
    expect(a.state.call?.status, 'active');
    expect(a.state.call?['repairRtc'], true);
    await a.calls.onMedia(b.sent.single, 'b');
    await tick(tester, 10);
    expect(a.state.call?.reason, 'lost');
    await end(tester);
  });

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
  testWidgets(
    'closing PiP keeps voice, stops video and resumes reception only',
    (tester) async {
      await a.connect(b);
      final va = a.calls.video!, vb = b.calls.video!;
      va.toggle();
      vb.toggle();
      await tester.pump();
      expect(a.camera.starts.length, 1);
      expect(b.camera.starts.length, 1);
      await a.calls.onMedia(b.sent.single, 'b');
      expect(va.remote.value, _image);
      va.dismissVideo();
      await tester.pump();
      expect(a.camera.stops, 1);
      expect(va.local.value, isNull);
      expect(va.remote.value, isNull);
      expect(a.state.call!.status, 'active');
      expect(a.voice.stopped, false);
      for (final packet in a.sent) {
        await b.calls.onMedia(packet, 'a');
      }
      final before = b.sent.length;
      await tester.pump(const Duration(milliseconds: 500));
      expect(b.sent.length, before);
      b.voice.speak();
      await tester.pump();
      await a.calls.onMedia(b.sent.last, 'b');
      expect(a.voice.played, 1);
      expect(va.remote.value, isNull);
      va.restoreView();
      await tester.pump();
      await b.calls.onMedia(a.sent.last, 'a');
      await tester.pump(const Duration(milliseconds: 300));
      await a.calls.onMedia(b.sent.last, 'b');
      expect(va.remote.value, _image);
      expect(va.local.value, isNull);
      expect(a.camera.starts.length, 1);
      expect(a.state.call!['cameraOn'], false);
      await end(tester);
    },
  );

  testWidgets('Home activates only prepared PiP, dismiss is not hangup', (
    tester,
  ) async {
    await a.connect(b);
    const channel = MethodChannel('messenger/callPip');
    final messenger = tester.binding.defaultBinaryMessenger;
    final actions = <String>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      actions.add(call.method);
      return true;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    await pumpScreen(
      tester,
      CallOverlay(
        state: a.state,
        video: a.calls.video,
        onSetMuted: a.calls.setMuted,
        onRing: (_) {},
        onKeepAwake: (_) {},
      ),
      theme: Brightness.dark,
      settle: false,
    );
    await tester.pump();
    await tester.pump();
    expect(actions, isNot(contains('prepare')));
    a.state.call = {...?a.state.call, 'cameraOn': true};
    await tester.pump();
    await tester.pump();
    expect(actions, contains('prepare'));
    expect(find.text('180°'), findsNothing);
    expect(find.bySemanticsLabel(t('callMirror')), findsOneWidget);
    final id = a.state.call!.id!;
    Future<void> event(String name, String token) async {
      await messenger.handlePlatformMessage(
        channel.name,
        channel.codec.encodeMethodCall(MethodCall(name, token)),
        (_) {},
      );
      await tester.pump();
    }

    await event('entered', id);
    expect(callInPip.value, true);
    await event('dismiss', 'stale');
    expect(callInPip.value, true);
    await event('lock', 'stale');
    expect(a.state.call!.muted, false);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await event('lock', id);
    expect(a.state.call!.muted, true);
    expect(a.calls.video!.audioOnly, true);
    expect(callInPip.value, true);
    await event('unmute', id);
    expect(a.state.call!.muted, true);
    // A queued unmute action is stale even when onResume wins the race
    // against the final PiP exit, and must not reopen reception early.
    for (final stage in [
      AppLifecycleState.inactive, AppLifecycleState.resumed,
    ]) {
      tester.binding.handleAppLifecycleStateChanged(stage);
    }
    await event('unmute', id);
    expect(a.state.call!.muted, true);
    expect(a.calls.video!.audioOnly, true);
    await event('dismiss', id);
    expect(callInPip.value, false);
    expect(a.calls.video!.audioOnly, true);
    expect(a.state.call!.status, 'active');
    expect(a.voice.stopped, false);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
    await end(tester);
  });

  for (final video in [false, true]) {
    testWidgets('recovery label fits a narrow active call, video=$video', (
      tester,
    ) async {
      if (!video) b = _Phone(video: false);
      await a.connect(b);
      a.state.call!['simplexCall'] = true;
      a.calls.reconnectingRtc('b', a.state.call!.id!);
      await pumpScreen(
        tester,
        CallOverlay(
          state: a.state,
          video: a.calls.video,
          onRing: (_) {},
          onKeepAwake: (_) {},
        ),
        theme: video ? Brightness.dark : Brightness.light,
        settle: false,
      );
      tester.view.physicalSize = const Size(640, 1300);
      await tester.pump();
      expect(find.text(t('callRtcRecovery')), findsOneWidget);
      expect(tester.takeException(), isNull);
      b.voice.speak();
      await tester.pump();
      await a.calls.onMedia(b.sent.single, 'b');
      expect(a.state.call?['repairRtc'], false);
      // The state batches its listener notification in a microtask.
      await tester.pump();
      await tester.pump();
      expect(find.text(t('callRtcRecovery')), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
      await end(tester);
    });
  }
  for (final video in [false, true]) {
    testWidgets(
      'PiP keeps a private compact surface until Android restores it, video=$video',
      (tester) async {
        if (!video) b = _Phone(video: false);
        await a.connect(b);
        const channel = MethodChannel('messenger/callPip');
        final messenger =
            TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
        final actions = <String>[];
        messenger.setMockMethodCallHandler(channel, (call) async {
          actions.add(call.method);
          return true;
        });
        addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
        a.state.call!['speaker'] = true;
        await pumpScreen(
          tester,
          CallOverlay(
            state: a.state,
            video: a.calls.video,
            onRing: (_) {},
            onKeepAwake: (_) {},
          ),
          theme: Brightness.dark,
          settle: false,
        );
        await tester.pump();
        await tester.pump();
        await tester.tap(find.bySemanticsLabel(t('callPip')));
        await tester.pump();
        await tester.pump();
        expect(actions, contains('enter'));
        expect(callInPip.value, true);
        tester.view.physicalSize = const Size(340, 340);
        a.calls.reconnectingRtc('b', a.state.call!.id!);
        await tester.pump();
        expect(find.bySemanticsLabel(t('callRtcRecovery')), findsOneWidget);
        expect(tester.takeException(), isNull);
        final id = a.state.call!.id;
        a.calls.hangup();
        await tester.pump();
        await tester.pump();
        expect(actions, contains('finish'));
        await tester.pump(const Duration(milliseconds: 200));
        expect(callInPip.value, true);
        tester.view.physicalSize = const Size(824, 1830);
        await messenger.handlePlatformMessage(
          channel.name,
          channel.codec.encodeMethodCall(MethodCall('exit', id)),
          (_) {},
        );
        await tester.pump();
        expect(callInPip.value, false);
        await tester.pumpWidget(const SizedBox.shrink());
        await end(tester);
      },
    );
  }
}
