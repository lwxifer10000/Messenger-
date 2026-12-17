import 'dart:async';

import 'package:flutter/foundation.dart' show ValueNotifier;
import 'package:flutter/services.dart';

import '../util/js_compat.dart' as js;
import 'video_stability.dart';
import 'call_avc.dart';

const videoTag = 4;
// Single-byte controls inside the existing authenticated video envelope.
// Unknown controls are ignored by older receivers.
const _noVideo = 254, _readyForVideo = 253, _needKey = 250;
typedef CallPath = ({String medium, int kbps, int rttMs});

bool isInternetCall(CallPath? path) =>
    path?.medium == 'mobile' || path?.medium == 'internet';

bool isCallWifi(String? medium) =>
    medium == 'lan' || medium == 'wifi-aware' || medium == 'wifi-direct';

bool isCallBluetooth(String? medium) => medium == 'ble' || medium == 'l2cap';

const videoRouteErrors = {
  'callVideoNetwork',
  'callVideoBluetooth',
  'callVideoWeakWifi',
};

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
  > VideoStability.maxRtt => 1100,
  > 0 => 3200,
  _ => 2000,
};

({int bitrate, int level}) callQuality(CallPath? path, bool unstable) {
  if (unstable) return (bitrate: 12000, level: 0);
  if (path == null) return (bitrate: 16000, level: 0);
  if (isInternetCall(path)) {
    if (path.kbps >= relayHdBudget &&
        path.rttMs > 0 &&
        path.rttMs <= VideoStability.maxRtt) {
      return (bitrate: 48000, level: 3);
    }
    if (path.rttMs >= 700) return (bitrate: 16000, level: 1);
    if (path.rttMs >= 350) return (bitrate: 20000, level: 1);
    if (path.rttMs > VideoStability.maxRtt) return (bitrate: 32000, level: 2);
    return (bitrate: path.rttMs == 0 ? 40000 : 48000, level: 2);
  }
  final wifi = isCallWifi(path.medium);
  final speed = path.kbps;
  if (path.medium == 'ble' || path.rttMs >= 350 || speed > 0 && speed < 100) {
    return (bitrate: 12000, level: 0);
  }
  if (!wifi || speed < 600) return (bitrate: 16000, level: 0);
  // Ignore the nominal, unmeasured Wi-Fi speed (RTT is still zero).
  if (speed >= 8000 && path.rttMs > 0 && path.rttMs <= 80) {
    return (bitrate: 32000, level: 3);
  }
  if (speed >= 2000 && path.rttMs < 150) return (bitrate: 32000, level: 2);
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
int relayIntervalMs(int interval, int rttMs, {int kbps = 0}) {
  // A promoted route has already demonstrated stable delivery under load.
  // Don't cap it a second time based on the absolute propagation delay.
  if (kbps >= relayHdBudget && rttMs > 0 && rttMs <= VideoStability.maxRtt) {
    return interval;
  }
  if (rttMs > 0 && rttMs <= 90) return interval;
  final minimum = rttMs > 90 && rttMs <= 120 ? 67 : 100;
  return interval < minimum ? minimum : interval;
}

// Use the very same byte allowance as the packet pacer. The camera can
// then trim a JPEG a little before sacrificing entire frames to the timer.
int relayJpegTarget(int level, int kbps, int rttMs) {
  if (kbps <= 0) return 0;
  final interval = relayIntervalMs(
    frameIntervalMs(level, 0, kbps),
    rttMs,
    kbps: kbps,
  );
  final allowance = (interval * kbps * 0.55 / 8).floor() - 70;
  return allowance.clamp(4000, 57000);
}

abstract interface class CallCamera {
  Future<bool> permission();
  Future<void> start(bool front, {required bool hd});
  Future<Uint8List?> next(int level);
  Future<void> stop();
}

class AndroidCallCamera implements CallCamera {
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

  static Future<void> checkVideoPath(
    String node, {
    required bool discover,
  }) async {
    try {
      await _channel.invokeMethod<void>('checkVideoPath', {
        'node': node,
        'discover': discover,
      });
    } on PlatformException {
      // The next ordinary neighbor event can still restore the route.
    } on MissingPluginException {
      // Older hosts do not implement on-demand probes.
    }
  }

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
    this.checkPath,
    this.avc = false,
    this.adaptiveFps = false,
    this.medium,
  }) {
    if (avc) {
      avcMask(rates: adaptiveFps).then((mask) {
        if (!_closed) _player.mask = mask;
      });
    }
  }

  final String Function()? medium;
  final bool avc;
  final bool adaptiveFps;
  int _limit = 30;
  bool _checkingLimit = false, _busyWriter = false;
  (int, int, bool)? _preparingFrom;
  int _prepareId = 0;

  (int, int, bool) get _mode =>
      _preparingFrom ?? (_auto.level, _auto.rate, _auto.fastCapable);

  void _cancelPreparation() {
    _prepareId++;
    _preparingFrom = null;
  }

  Future<void> _prepareUpgrade((int, int, bool) current) async {
    final id = ++_prepareId;
    _preparingFrom = current;
    try {
      // The old capture loop continues delivering frames during setup.
      // Preparation is optional. No promotion may wait on it indefinitely.
      await avcChannel
          .invokeMethod<bool>('avcPrepare', {
            'front': _front,
            'level': _auto.level,
            'fps': _auto.rate,
            'fast': _auto.rate >= 30 && _auto.fastCapable,
          })
          .timeout(const Duration(milliseconds: 240));
    } catch (_) {
      // The regular avcStart path also works with a single hardware encoder.
    } finally {
      if (id == _prepareId) _preparingFrom = null;
    }
  }

  Future<void> _checkLimit() async {
    if (_checkingLimit) return;
    _checkingLimit = true;
    try {
      final result = await avcChannel.invokeMethod<int>('avcLimit', {});
      if (!_closed) {
        _limit = result == 60
            ? 60
            : result == 24
            ? 24
            : 30;
      }
    } catch (_) {
      _limit = 30;
    } finally {
      _checkingLimit = false;
    }
  }

  bool get _useSurface {
    if (!avc || _mode.$2 == 0 || _withholdVideo) return false;
    // Let the feedback controller switch directly between HD and SD.
    // A single SD path reading must not tear down AVC between fragments.
    return captureLevel >= (adaptiveFps ? 2 : 3);
  }

  // The Android texture refreshes itself. Rebuild Flutter only for a new
  // surface, geometry or orientation, not on every high-rate picture.
  void _present(ValueNotifier<Uint8List?> target, Uint8List frame) {
    final current = target.value;
    if (isTexture(current) &&
        current![1] == frame[1] &&
        current[2] == frame[2] &&
        surfaceTurns(current) == surfaceTurns(frame) &&
        ByteData.sublistView(current).getUint64(3) ==
            ByteData.sublistView(frame).getUint64(3)) {
      return;
    }
    target.value = frame;
  }

  final _auto = AvcAdaptation();
  int _frameId = 0;
  int? _lastKeyRequest, _lastSync;

  void _askForKey() {
    if (_closed || _audioOnly || level == 0) return;
    final now = js.now();
    final last = _lastKeyRequest;
    if (last != null && now >= last && now - last < 500) return;
    _lastKeyRequest = now;
    js.fire(send(Uint8List.fromList([_needKey]), generation));
  }

  void _requestSync() {
    if (!_enabled || !_useSurface || _closed || _audioOnly) return;
    final now = js.now();
    final last = _lastSync;
    if (last != null && now >= last && now - last < 300) return;
    _lastSync = now;
    unawaited(avcChannel.invokeMethod<void>('avcSync', {}).catchError((_) {}));
  }

  late final _player = AvcPlayer((bytes, count) {
    if (_closed || _audioOnly || level == 0) return;
    _lastRx = js.now();
    _framesIn += count;
    _present(remote, bytes);
  }, needKey: _askForKey);

  void _clearRemote() {
    if (avc) _player.clear();
    remote.value = null;
  }

  final bool hd;
  final String? Function()? internet;
  final int Function()? rttMs;
  final bool Function()? waitForHandover;
  final void Function()? checkPath;

  final int Function() speed;
  bool _economy = false;
  bool get economy => _economy;
  int _congestedUntil = 0;
  int _ceiling = 3;

  void toggleEconomy() {
    if (_closed) return;
    _economy = !_economy;
    _cancelPreparation();
    _auto.reset();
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
  Timer? _waitingForPath;
  int _checkStartedAt = 0;
  int? _lastCheck;

  bool get _localLink =>
      isCallWifi(medium?.call()) || isCallBluetooth(medium?.call());

  String get _routeError {
    final link = medium?.call();
    if (isCallBluetooth(link)) return 'callVideoBluetooth';
    if (isCallWifi(link)) return 'callVideoWeakWifi';
    return 'callVideoNetwork';
  }

  // Both ends need a usable path, even if only one person turns on video.
  void _probe(int now, {bool tapped = false}) {
    if (_closed || checkPath == null || !_localLink) return;
    // Leave a full tick to use the result. A probe racing the timeout can
    // otherwise trigger needless discovery just as the request expires.
    if (_waitingForPath != null && now - _checkStartedAt >= 8000) return;
    final last = _lastCheck;
    final gap = tapped
        ? 2000
        : _waitingForPath != null
        ? 3000
        : 12000;
    final discover = tapped && isCallBluetooth(medium?.call());
    if (!discover && last != null && now >= last && now - last < gap) return;
    _lastCheck = now;
    checkPath!();
  }

  bool _audioOnly = false;
  int _lastHold = 0;
  final _peerHold = Stopwatch();
  bool get audioOnly => _audioOnly;
  bool get _withholdVideo =>
      _peerHold.isRunning && _peerHold.elapsedMilliseconds < 8000;

  void _reportVisibility() {
    _lastHold = js.now();
    js.fire(
      send(
        Uint8List.fromList([_audioOnly ? _noVideo : _readyForVideo]),
        generation,
      ),
    );
  }

  void dismissVideo() {
    if (_closed || _audioOnly) return;
    _audioOnly = true;
    stop();
    _clearRemote();
    _framesIn = _framesOut = sentFps = receivedFps = 0;
    _reportVisibility();
  }

  void restoreView() {
    if (_closed || !_audioOnly) return;
    _audioOnly = false;
    // Only resume reception. Never re-open our camera automatically.
    _reportVisibility();
  }

  // Pause only a camera already running in this call. Stopping it (including
  // lifecycle and privacy actions) invalidates the loop and the pending frame.
  Completer<void>? _handover;
  int _streamEpoch = 0;

  void suspendForHandover() {
    if (_closed) return;
    _clearRemote();
    if (!_enabled || _handover != null) return;
    _cancelPreparation();
    _auto.reset();
    _streamEpoch++;
    _handover = Completer<void>();
  }

  void _releaseHandover() {
    _handover?.complete();
    _handover = null;
  }

  void tick(int quality) {
    final now = js.now();
    if (_audioOnly &&
        !_closed &&
        (now < _lastHold || now - _lastHold >= 4000)) {
      _reportVisibility();
    }
    final elapsed = now - _sampleAt;
    if (elapsed >= 900 || elapsed < 0) {
      sentFps = elapsed > 0 ? (_framesOut * 1000 / elapsed).round() : 0;
      receivedFps = elapsed > 0 ? (_framesIn * 1000 / elapsed).round() : 0;
      _framesOut = _framesIn = 0;
      _sampleAt = now;
      if (avc && !_closed && !_audioOnly && quality > 0) {
        if (adaptiveFps && (_enabled || remote.value != null)) {
          unawaited(_checkLimit());
        }
        if (_enabled) {
          _cancelPreparation();
          final previous = _mode;
          final capture = captureLevel;
          final surface = quality >= 2 && capture >= 2 && !_withholdVideo;
          final keepHd =
              previous.$1 >= 3 &&
              previous.$2 != 0 &&
              hd &&
              pathLevel() == 3 &&
              now >= _congestedUntil;
          _auto.sample(
            now: now,
            sent: sentFps,
            kbps: speed(),
            rtt: rttMs?.call() ?? 0,
            hd: surface && (quality == 3 && capture == 3 || keepHd),
            sd: adaptiveFps && surface,
            busy: _busyWriter,
            limit: adaptiveFps ? _limit : 24,
            route: medium?.call() ?? '',
          );
          if (_auto.rate != 0 &&
              (previous.$2 == 0 || _auto.level > previous.$1)) {
            unawaited(_prepareUpgrade(previous));
          }
          _busyWriter = false;
        }
        // Only reveal video capabilities to the authenticated caller
        // while actually receiving their camera.
        if (now - _lastRx < 3000 && _lastRx != 0) {
          final mask = limitedProfiles(_player.mask, adaptiveFps ? _limit : 24);
          js.fire(
            send(
              Uint8List.fromList([
                avcReport,
                mask & 255,
                receivedFps.clamp(0, 90),
                if (adaptiveFps) ...[(mask >> 8) & 255, mask >> 16],
              ]),
              generation,
            ),
          );
        }
      }
    }
    level = quality;
    if (level > 0) _releaseHandover();
    if (level == 0 && _handover == null) _probe(now);
    if (_waitingForPath != null) {
      if (level > 0 && pathLevel() > 0 && isCallWifi(medium?.call())) {
        _waitingForPath!.cancel();
        _waitingForPath = null;
        js.fire(_open(generation));
      } else if (!_localLink) {
        stop(problem: _routeError);
      }
    } else if (level == 0 && _requested && _handover == null) {
      stop(problem: _routeError);
    }
    if (level == 0 || js.now() - _lastRx >= 3000) _clearRemote();
  }

  bool receive(int seq, Uint8List plain) {
    if (_closed) return false;
    if (avc &&
        plain.length == (adaptiveFps ? 5 : 3) &&
        plain.first == avcReport) {
      final mask =
          plain[1] | (adaptiveFps ? (plain[3] << 8) | (plain[4] << 16) : 0);
      _auto.report(seq, mask, plain[2], js.now());
      return false;
    }
    if (seq <= _lastSeq) return false;
    if (avc && plain.isNotEmpty && plain.first == avcPart) {
      if (_audioOnly || level == 0 || pathLevel() == 0) return false;
      final complete = _player.accept(seq, plain);
      if (complete == null) return false;
      _lastSeq = complete;
      return true;
    }
    if (plain.length == 1 && plain.first == 255) {
      _clearRemote();
    } else if (plain.length == 1 && plain.first == _noVideo) {
      _clearRemote();
      _peerHold
        ..reset()
        ..start();
    } else if (plain.length == 1 && plain.first == _readyForVideo) {
      _peerHold.stop();
    } else if (avc && plain.length == 1 && plain.first == _needKey) {
      _requestSync();
    } else if (isVideoImage(plain)) {
      if (!_audioOnly && level > 0 && pathLevel() > 0) {
        if (avc) _player.clear();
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

  void switchCamera() {
    if (!_enabled) return;
    stop();
    _front = !_front;
    js.fire(_start());
  }

  // Camera2 owns the frame clock in surface mode. Never send dependent
  // pictures after a refused part. Await the next IDR instead.
  Future<void> _highVideo(int token, int epoch, int tier) async {
    var rate = _mode.$2;
    final fastSession = rate >= 30 && _mode.$3;
    bool active() =>
        token == generation &&
        epoch == _streamEpoch &&
        _useSurface &&
        _mode.$1 == tier &&
        (_mode.$2 == 24) == (rate == 24);
    // Finish the last in-flight picture before a promotion. Never extend
    // a downgrade, stop, camera switch, hold or network handover.
    bool canFinish() =>
        active() ||
        token == generation &&
            epoch == _streamEpoch &&
            _useSurface &&
            _mode.$1 > tier;
    // Android transfers the active lens to the encoder. Keep the last
    // picture visible until its replacement has actually been sent.
    try {
      if (!active()) return;
      final texture = await avcChannel.invokeMethod<int>('avcStart', {
        'level': tier,
        'front': _front,
        'fps': rate,
        'fast': fastSession,
      });
      if (texture == null) throw StateError('camera');
      var needKey = true;
      while (active()) {
        if (rate != _mode.$2) {
          if (!fastSession) break;
          final next = _mode.$2;
          if (await avcChannel.invokeMethod<bool>('avcRate', {'fps': next}) !=
              true) {
            throw StateError('camera rate');
          }
          if (!active()) break;
          rate = next;
        }
        final bytes = await avcChannel
            .invokeMethod<Uint8List>('avcFrame', {})
            .timeout(const Duration(milliseconds: 2200));
        if (!canFinish()) break;
        if (bytes == null || bytes.length < 3) throw StateError('encoder');
        final id = ++_frameId;
        if (needKey && bytes[1] == 0) continue;
        var accepted = false;
        for (final part in avcParts(bytes, tier, id, fps: rate)) {
          if (!canFinish()) return;
          if (part[8] != 0) {
            // Let the previous fragment leave the bounded transport queue.
            await Future<void>.delayed(
              Duration(
                milliseconds: (448000 / speed().clamp(8000, 96000))
                    .ceil()
                    .clamp(4, 18),
              ),
            );
            if (!canFinish()) return;
          }
          accepted = await send(part, token);
          if (!accepted) break;
        }
        if (!canFinish()) return;
        needKey = !accepted;
        if (!accepted) {
          _busyWriter = true;
          // A failed fragment invalidates the dependent frames. Do not wait
          // a full GOP for a new sync picture after a transient queue stall.
          _requestSync();
        }
        if (accepted) {
          _framesOut++;
          resolution.value = avcLabels[tier];
          _present(local, textureFrame(texture, tier, bytes.first));
        }
      }
    } catch (_) {
      if (active()) _auto.failed(tier, rate, fastSession: fastSession);
    } finally {
      if (token == generation && !_useSurface) {
        await avcChannel.invokeMethod<void>('avcStop', {});
        if (token == generation && !_useSurface) {
          await camera.start(_front, hd: hd);
        }
      }
    }
  }

  Future<void> _start() async {
    if (_closed || _audioOnly) return;
    final token = ++generation;
    _requested = true;
    if (level == 0 || pathLevel() == 0) {
      if (!_localLink || checkPath == null) {
        stop(problem: _routeError);
        return;
      }
      // Only a fresh, explicit tap may wait for a route. Never leave an
      // unattended camera request behind when audio continues on its own.
      _checkStartedAt = js.now();
      _waitingForPath = Timer(const Duration(seconds: 9), () {
        if (token == generation) stop(problem: _routeError);
      });
      update({'cameraPending': true, 'videoProblem': 'callVideoChecking'});
      _probe(_checkStartedAt, tapped: true);
      return;
    }
    await _open(token);
  }

  Future<void> _open(int token) async {
    if (_closed || _audioOnly || token != generation) return;
    update({'cameraPending': true, 'videoProblem': null});
    try {
      final allowed = await camera.permission();
      if (token != generation) return;
      if (!allowed) {
        stop(problem: 'callVideoPermission');
        return;
      }
      if (pathLevel() == 0) {
        stop(problem: _routeError);
        return;
      }
      _enabled = true;
      if (avc) {
        _auto.reset();
        final mask = await avcMask(front: _front, rates: adaptiveFps);
        if (token != generation) return;
        _auto.available = mask;
      }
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
        final quality = _withholdVideo && captureLevel > 0 ? 1 : captureLevel;
        if (quality == 0) {
          // A route may disappear between two camera frames, before the
          // periodic call monitor has a chance to pause this stream.
          if (waitForHandover?.call() == true) {
            suspendForHandover();
            continue;
          }
          stop(problem: _routeError);
          return;
        }
        if (_useSurface) {
          await _highVideo(token, epoch, _mode.$1);
          nextFrame = clock.elapsedMilliseconds;
          continue;
        }
        final source = camera;
        var target = 0;
        if (source is AndroidCallCamera) {
          final kbps = speed();
          if (internet?.call() != null) {
            target = relayJpegTarget(
              quality,
              _economy ? kbps.clamp(1, 600) : kbps,
              rttMs?.call() ?? 0,
            );
          } else if (quality == 1 && kbps > 0 && kbps < 600) {
            target = (200 * kbps * 0.55 / 8).floor().clamp(3000, 8000);
          } else if (quality == 3 && kbps >= 8000 && kbps < 12000) {
            // Aim for 15 fps at the lower end of local HD. Faster Wi-Fi
            // keeps the full camera quality range and frame-size pacing.
            target = (67 * kbps * 0.55 / 8).floor() - 70;
          }
        }
        final request = source is AndroidCallCamera && target > 0
            ? source.nextPaced(quality, target)
            : source.next(quality);
        final frame = await request.timeout(const Duration(seconds: 5));
        if (token != generation) return;
        if (epoch != _streamEpoch) continue;
        if (frame == null) throw StateError('camera');
        if (isVideoImage(frame) && captureLevel >= quality) {
          local.value = frame;
          if (_withholdVideo) {
            // Keep the peer's own preview responsive without uploading it.
            await Future<void>.delayed(const Duration(milliseconds: 200));
            nextFrame = clock.elapsedMilliseconds;
            continue;
          }
          final accepted = await send(frame, token);
          if (token != generation) return;
          if (epoch != _streamEpoch) continue;
          if (accepted) {
            _framesOut++;
          } else if (internet?.call() == null ||
              quality < 3 ||
              pathLevel() < 3) {
            // An internet transport retains HD after one isolated miss.
            // Repeated misses revoke that promotion immediately.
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
            ? relayIntervalMs(interval, rttMs?.call() ?? 0, kbps: budget)
            : interval;
        // Pace against a monotonic deadline. Never send a burst to make up
        // for a late camera frame or time spent waiting for the network.
        if (_useSurface) continue;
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
    _waitingForPath?.cancel();
    _waitingForPath = null;
    _requested = false;
    _cancelPreparation();
    _auto.reset();
    _busyWriter = false;
    _framesOut = sentFps = 0;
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
    _clearRemote();
  }
}
