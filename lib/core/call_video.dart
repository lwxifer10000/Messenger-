import 'dart:async';

import 'package:flutter/foundation.dart' show ValueNotifier;
import 'package:flutter/services.dart';

import '../util/js_compat.dart' as js;

const videoTag = 4;
typedef CallPath = ({String medium, int kbps, int rttMs});

bool isInternetCall(CallPath? path) =>
    path?.medium == 'mobile' || path?.medium == 'internet';

// Pacing ceilings, not speed measurements. Promote in two stages and
// leave 45% of each ceiling for voice, protocol overhead and other traffic.
const relayHdBudget = 8000;
// The ordered MQTT stream shares a TCP queue with audio. Limit it to
// 20 fps to reduce stalls on full-size frames. WebRTC can reach 24 fps.
const mqttFastBudget = 12000;
const relayFastBudget = 14400;

int relayVideoBudget(int rttMs) => switch (rttMs) {
  >= 700 => 240,
  >= 350 => 500,
  >= 180 => 1100,
  > 0 => 3200,
  _ => 2000,
};

({int bitrate, int level}) callQuality(CallPath? path, bool unstable) {
  if (unstable) return (bitrate: 12000, level: 0);
  if (path == null) return (bitrate: 16000, level: 0);
  if (isInternetCall(path)) {
    if (path.kbps >= relayHdBudget && path.rttMs > 0 && path.rttMs <= 120) {
      return (bitrate: 48000, level: 3);
    }
    if (path.rttMs >= 700) return (bitrate: 16000, level: 1);
    if (path.rttMs >= 350) return (bitrate: 20000, level: 1);
    if (path.rttMs >= 180) return (bitrate: 32000, level: 2);
    return (bitrate: path.rttMs == 0 ? 40000 : 48000, level: 2);
  }
  final wifi = const {'lan', 'wifi-aware', 'wifi-direct'}.contains(path.medium);
  final speed = path.kbps;
  if (path.medium == 'ble' || path.rttMs >= 350 || speed > 0 && speed < 100) {
    return (bitrate: 12000, level: 0);
  }
  if (!wifi || speed < 600) return (bitrate: 16000, level: 0);
  // Ignore the nominal, unmeasured Wi-Fi speed (RTT is still zero).
  if (speed >= 12000 && path.rttMs > 0 && path.rttMs <= 80) {
    return (bitrate: 32000, level: 3);
  }
  if (speed >= 4000 && path.rttMs < 150) return (bitrate: 32000, level: 2);
  return (bitrate: 24000, level: 1);
}

// Include capture/encoding time in the interval. Keep at least 45% of the
// estimated link capacity available for audio, other traffic and overhead.
int frameIntervalMs(int level, int bytes, int kbps, {bool local = false}) {
  final minimum = switch (level) {
    3 =>
      local || kbps >= relayFastBudget
          ? 42
          : kbps >= mqttFastBudget
          ? 50
          : 67,
    2 =>
      local
          ? 50
          : kbps >= 3200
          ? 67
          : 100,
    _ => 200,
  };
  if (kbps <= 0) return minimum;
  final budget = (bytes + 70) * 8 / (kbps * 0.55);
  return budget > minimum ? budget.ceil() : minimum;
}

// Even small frames must slow down when the last measured round trip grows.
int relayIntervalMs(int interval, int rttMs) {
  if (rttMs > 0 && rttMs <= 90) return interval;
  final minimum = rttMs > 90 && rttMs <= 120 ? 67 : 100;
  return interval < minimum ? minimum : interval;
}

// Use the very same byte allowance as the packet pacer. The camera can
// then trim a JPEG a little before sacrificing entire frames to the timer.
int relayJpegTarget(int level, int kbps, int rttMs) {
  if (kbps <= 0) return 0;
  final interval = relayIntervalMs(frameIntervalMs(level, 0, kbps), rttMs);
  final allowance = (interval * kbps * 0.55 / 8).floor() - 70;
  return allowance.clamp(4000, 57000);
}

abstract interface class CallCamera {
  Future<bool> permission();
  Future<void> start(bool front, {required bool hd});
  Future<Uint8List?> next(int level);
  Future<void> stop();
}

abstract interface class CameraRotation {
  Future<bool> rotate180();
}

class AndroidCallCamera implements CallCamera, CameraRotation {
  @override
  Future<bool> rotate180() async =>
      await _channel.invokeMethod<bool>('rotate180') == true;

  static void Function() listen(Future<void> Function(Uint8List) receive) {
    _channel.setMethodCallHandler((call) async {
      if (call.method != 'incomingVideo') return;
      final data = call.arguments;
      if (data is Uint8List &&
          data.length >= 31 &&
          data.length <= 60030 &&
          data.first == videoTag) {
        await receive(data);
      }
    });
    return () => _channel.setMethodCallHandler(null);
  }

  static const _channel = MethodChannel('messenger/callVideo');

  @override
  Future<bool> permission() async =>
      await _channel.invokeMethod<bool>('permission') == true;

  @override
  Future<void> start(bool front, {required bool hd}) =>
      _channel.invokeMethod<void>('start', {'front': front, 'hd': hd});

  // Keep the encrypted bytes binary across Flutter's platform boundary.
  static Future<bool> transmit(String node, Uint8List bytes) async {
    try {
      return await _channel.invokeMethod<bool>('sendVideo', {
            'node': node,
            'bytes': bytes,
          }) ==
          true;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<Uint8List?> next(int level) =>
      _channel.invokeMethod<Uint8List>('frame', level);

  Future<Uint8List?> nextPaced(int level, int targetBytes) =>
      _channel.invokeMethod<Uint8List>('frame', {
        'level': level,
        'targetBytes': targetBytes,
      });

  @override
  Future<void> stop() => _channel.invokeMethod<void>('stop');
}

// A rotation byte and a single JPEG. A separate encrypted marker ends the stream.
bool isVideoImage(Uint8List data) =>
    data.length >= 5 &&
    data.length <= 60000 &&
    data.first < 4 &&
    data[1] == 255 &&
    data[2] == 216 &&
    data[data.length - 2] == 255 &&
    data.last == 217;

class CallVideo {
  CallVideo(
    this.camera,
    this.update,
    this.send,
    this.pathLevel, {
    required this.hd,
    required this.speed,
    this.internet,
    this.rttMs,
    this.waitForHandover,
  });

  final bool hd;
  final String? Function()? internet;
  final int Function()? rttMs;
  final bool Function()? waitForHandover;

  final int Function() speed;
  bool _economy = false;
  bool get economy => _economy;
  int _congestedUntil = 0;
  int _ceiling = 3;

  void toggleEconomy() {
    if (_closed) return;
    _economy = !_economy;
    update({'videoEconomy': _economy});
  }

  int get captureLevel {
    final cap = _economy ? 1 : (hd ? 3 : 2);
    final limit = js.now() < _congestedUntil ? _ceiling : 3;
    return pathLevel().clamp(0, level).clamp(0, cap).clamp(0, limit);
  }

  final CallCamera camera;
  final void Function(Map<String, Object?>) update;
  final Future<bool> Function(Uint8List, int) send;
  final int Function() pathLevel;
  final local = ValueNotifier<Uint8List?>(null);
  final resolution = ValueNotifier<String?>(null);
  final remote = ValueNotifier<Uint8List?>(null);
  int generation = 0;
  int level = 0;
  // Count complete media frames only. Never count previews or camera-off
  // markers, and do not add a timer or rebuild the view for each frame.
  int _framesOut = 0, _framesIn = 0;
  int _sampleAt = js.now();
  int sentFps = 0, receivedFps = 0;
  int _lastRx = 0;
  int _lastSeq = -1;
  bool _enabled = false;
  bool _front = true;
  bool get front => _front;
  bool _closed = false;
  bool _requested = false;

  // Pause only a camera already running in this call. Stopping it (including
  // lifecycle and privacy actions) invalidates the loop and the pending frame.
  Completer<void>? _handover;
  int _streamEpoch = 0;

  void suspendForHandover() {
    if (_closed) return;
    remote.value = null;
    if (!_enabled || _handover != null) return;
    _streamEpoch++;
    _handover = Completer<void>();
  }

  void _releaseHandover() {
    _handover?.complete();
    _handover = null;
  }

  void tick(int quality) {
    final now = js.now();
    final elapsed = now - _sampleAt;
    if (elapsed >= 900 || elapsed < 0) {
      sentFps = elapsed > 0 ? (_framesOut * 1000 / elapsed).round() : 0;
      receivedFps = elapsed > 0 ? (_framesIn * 1000 / elapsed).round() : 0;
      _framesOut = _framesIn = 0;
      _sampleAt = now;
    }
    level = quality;
    if (level > 0) _releaseHandover();
    if (level == 0 && _requested && _handover == null) {
      stop(problem: 'callVideoNetwork');
    }
    if (level == 0 || js.now() - _lastRx >= 3000) remote.value = null;
  }

  bool receive(int seq, Uint8List plain) {
    if (_closed || seq <= _lastSeq) return false;
    if (plain.length == 1 && plain.first == 255) {
      remote.value = null;
    } else if (isVideoImage(plain)) {
      if (level > 0 && pathLevel() > 0) {
        _framesIn++;
        remote.value = plain;
        _lastRx = js.now();
      }
    } else {
      return false;
    }
    _lastSeq = seq;
    return true;
  }

  void toggle() {
    if (_requested) {
      stop();
    } else {
      js.fire(_start());
    }
  }

  Future<void> rotate180() async {
    final source = camera;
    if (!_enabled || source is! CameraRotation) return;
    final token = generation;
    final rotated = await (source as CameraRotation).rotate180();
    if (token == generation) update({'cameraRotated': rotated});
  }

  void switchCamera() {
    if (!_enabled) return;
    stop();
    _front = !_front;
    js.fire(_start());
  }

  Future<void> _start() async {
    if (_closed) return;
    if (level == 0 || pathLevel() == 0) {
      update({'videoProblem': 'callVideoNetwork'});
      return;
    }
    final token = ++generation;
    _requested = true;
    update({'cameraPending': true, 'videoProblem': null});
    try {
      final allowed = await camera.permission();
      if (token != generation) return;
      if (!allowed) {
        stop(problem: 'callVideoPermission');
        return;
      }
      if (pathLevel() == 0) {
        stop(problem: 'callVideoNetwork');
        return;
      }
      _enabled = true;
      await camera.start(_front, hd: hd);
      if (token != generation) return;
      update({'cameraOn': true, 'cameraPending': false});
      final clock = Stopwatch()..start();
      var nextFrame = 0;
      while (token == generation) {
        final paused = _handover;
        if (paused != null) {
          await paused.future;
          nextFrame = clock.elapsedMilliseconds;
          continue;
        }
        final epoch = _streamEpoch;
        final quality = captureLevel;
        if (quality == 0) {
          // A route may disappear between two camera frames, before the
          // periodic call monitor has a chance to pause this stream.
          if (waitForHandover?.call() == true) {
            suspendForHandover();
            continue;
          }
          stop(problem: 'callVideoNetwork');
          return;
        }
        final source = camera;
        final target = source is AndroidCallCamera && internet?.call() != null
            ? relayJpegTarget(
                quality,
                _economy ? speed().clamp(1, 600) : speed(),
                rttMs?.call() ?? 0,
              )
            : 0;
        final request = source is AndroidCallCamera && target > 0
            ? source.nextPaced(quality, target)
            : source.next(quality);
        final frame = await request.timeout(const Duration(seconds: 5));
        if (token != generation) return;
        if (epoch != _streamEpoch) continue;
        if (frame == null) throw StateError('camera');
        if (isVideoImage(frame) && captureLevel >= quality) {
          local.value = frame;
          final accepted = await send(frame, token);
          if (token != generation) return;
          if (epoch != _streamEpoch) continue;
          if (accepted) {
            _framesOut++;
          } else {
            // The writer is still busy. Don't let a burst of JPEGs delay voice.
            _ceiling = quality > 1 ? quality - 1 : 1;
            _congestedUntil = js.now() + 4000;
          }
        }
        final budget = speed();
        final onRelay = internet?.call() != null;
        final interval = frameIntervalMs(
          quality,
          frame.length,
          onRelay && _economy ? budget.clamp(1, 600) : budget,
          local: !onRelay && hd && !_economy,
        );
        final paced = onRelay && interval < 100
            ? relayIntervalMs(interval, rttMs?.call() ?? 0)
            : interval;
        // Pace against a monotonic deadline. Never send a burst to make up
        // for a late camera frame or time spent waiting for the network.
        nextFrame += paced;
        final now = clock.elapsedMilliseconds;
        if (nextFrame < now) nextFrame = now;
        await Future<void>.delayed(Duration(milliseconds: nextFrame - now));
      }
    } catch (_) {
      if (token == generation) stop(problem: 'callVideoError');
    }
  }

  void stop({String? problem}) {
    if (!_requested) return;
    _requested = false;
    generation++;
    _releaseHandover();
    local.value = null;
    resolution.value = null;
    if (_enabled) {
      _enabled = false;
      js.fire(camera.stop());
      if (!_closed) js.fire(send(Uint8List.fromList([255]), generation));
    }
    if (!_closed) {
      update({
        'cameraOn': false,
        'cameraPending': false,
        'videoProblem': problem,
      });
    }
  }

  void close() {
    _closed = true;
    stop();
    remote.value = null;
  }
}
