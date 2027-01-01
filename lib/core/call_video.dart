import 'dart:async';

import 'package:flutter/foundation.dart' show ValueNotifier;
import 'package:flutter/services.dart';

import '../util/js_compat.dart' as js;
import 'video_stability.dart';
import 'direct_call.dart';
import 'onion_video_codec.dart';

const _texture = 247;

/// A local reference, never accepted as a wire format.
Uint8List textureFrame(int id, int level, int turns, {int applied = 0,
    bool mirrored = false, int width = 0, int height = 0}) {
  final geometry = width > 0 && height > 0;
  final b = Uint8List(geometry ? 16 : applied == 0 && !mirrored ? 11 : 12)
    ..[0] = _texture
    ..[1] = level
    ..[2] = turns;
  ByteData.sublistView(b).setUint64(3, id);
  if (b.length >= 12) b[11] = (applied & 3) | (mirrored ? 4 : 0);
  if (geometry) {
    ByteData.sublistView(b)..setUint16(12, width)..setUint16(14, height);
  }
  return b;
}

bool isTexture(Uint8List? bytes) =>
    bytes != null &&
    (bytes.length == 11 || bytes.length == 12 || bytes.length == 16) &&
    bytes.first == _texture;

// These flags are local texture metadata, never serialized onto the wire.
int surfaceTurns(Uint8List bytes) => bytes.length >= 12 ? bytes[11] & 3 : 0;
bool surfaceMirrored(Uint8List bytes) => bytes.length >= 12 && (bytes[11] & 4) != 0;
int textureQuarterTurns(Uint8List bytes) => (bytes[2] - surfaceTurns(bytes)) % 4;
double textureUprightAspect(Uint8List bytes) =>
    bytes[2].isOdd ? 1 / textureAspect(bytes) : textureAspect(bytes);

/// Android has already applied the SurfaceTexture matrix. Render only the
/// unapplied rotation and undo a baked mirror before the user's mirror option.
Uint8List codecTextureFrame(int id, int level, int turns, int w, int h, Map? pose) {
  final wanted = pose?['turns'], applied = pose?['applied'];
  return textureFrame(id, level,
      wanted is int && wanted >= 0 && wanted <= 3 ? wanted : turns,
      applied: applied is int && applied >= 0 && applied <= 3 ? applied : 0,
      mirrored: pose?['mirrored'] == true, width: w, height: h);
}
double textureAspect(Uint8List bytes) {
  if (bytes.length == 16) {
    final d = ByteData.sublistView(bytes);
    if (d.getUint16(14) > 0) return d.getUint16(12) / d.getUint16(14);
  }
  return 16 / 9;
}

const videoTag = 4;
// Single-byte controls inside the existing authenticated video envelope.
// Unknown controls are ignored by older receivers.
const _noVideo = 254, _readyForVideo = 253;
typedef CallPath = ({String medium, int kbps, int rttMs});

bool isInternetCall(CallPath? path) =>
    path?.medium == 'mobile' || path?.medium == 'internet';

bool isCallWifi(String? medium) =>
    medium == 'lan' || medium == 'wifi-aware' || medium == 'wifi-direct';

bool isCallBluetooth(String? medium) => medium == 'ble' || medium == 'l2cap';

const videoRouteErrors = {
  'callVideoNetwork',
  'callTorVideoLost',
  'callVideoBluetooth',
  'callVideoWeakWifi',
};

// Pacing ceilings, not speed measurements. Promote in two stages and
// leave 45% of each ceiling for voice, protocol overhead and other traffic.
const relayHdBudget = 8000;
const mediumFrameBudget = 12000;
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
          : kbps >= mediumFrameBudget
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

// Onion JPEG pacing uses the negotiated quality tier, never nominal Wi-Fi
// bandwidth. Target bytes and the timer share the same 45% audio reserve.
int reserveBudgetKbps(int height) => switch (height) {
  <= 144 => 180, <= 240 => 360, <= 360 => 750,
  <= 480 => 1400, _ => 2700,
};

int _reserveFps(int height) => switch (height) {
  <= 144 => 6, <= 240 => 7, <= 360 => 9, <= 480 => 10, _ => 12,
};

int reserveJpegTarget(int height) {
  // Budget enough data for a legible image before chasing FPS. A simple
  // scene may still run at the faster pacing ceiling; a complex scene
  // retains detail at a lower cadence within the same audio reserve.
  final clarityFps = switch (height) {
    <= 144 => 4, <= 240 => 5, <= 360 => 6, <= 480 => 8, _ => 10,
  };
  final bytes = (reserveBudgetKbps(height) * 550 / (8 * clarityFps)).floor() - 70;
  return bytes.clamp(1800, 57000);
}

int reserveIntervalMs(int height, int bytes) {
  final minimum = (1000 / _reserveFps(height)).ceil();
  final budget = ((bytes + 70) * 8 / (reserveBudgetKbps(height) * 0.55)).ceil();
  return budget > minimum ? budget : minimum;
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
}

// Frame sources are used only on negotiated packet transports.
abstract interface class FrameCamera implements CallCamera {
  Future<void> start(bool front, {required bool hd});
  Future<Uint8List?> next(int level);
  Future<void> stop();
}

class ReserveCamera implements FrameCamera {
  ReserveCamera(this.permissions, this.height, {this.constrained = false});
  final bool constrained;
  int targetHeight = 240;
  final CallCamera permissions;
  final int Function() height;
  static const _channel = MethodChannel('messenger/callVideo');
  int _epoch = 0;
  int width = 0, actualHeight = 0, jpegQuality = 0;
  bool deviceLimited = false;
  bool _first = true, _front = true, _retried = false;
  String stage = 'idle';

  @override
  Future<bool> permission() => permissions.permission();

  Future<void> _launch(int token, {required bool smaller}) async {
    stage = smaller ? 'retry' : 'opening';
    final ok = await _channel.invokeMethod<bool>('reserveStart', {
      'front': _front, 'smaller': smaller,
    }).timeout(const Duration(seconds: 3));
    if (token != _epoch) return;
    if (ok != true) {
      stage = 'foreground';
      throw StateError('camera');
    }
    stage = 'firstFrame';
  }

  @override
  Future<void> start(bool front, {required bool hd}) async {
    final token = ++_epoch;
    _front = front;
    _first = true;
    _retried = false;
    await _launch(token, smaller: false);
  }

  Future<Uint8List?> _read(int token, int target) async {
    final clock = Stopwatch()..start();
    while (token == _epoch && clock.elapsedMilliseconds < 4200) {
      final frame = await _channel.invokeMapMethod<String, dynamic>(
        'reserveNext', constrained
            ? {'height': target, 'maxBytes': reserveJpegTarget(target)}
            : target,
      ).timeout(const Duration(seconds: 2));
      if (frame != null && token == _epoch) {
        final bytes = frame['bytes'] as Uint8List;
        if (isVideoImage(bytes)) {
          width = frame['width'] as int;
          actualHeight = frame['height'] as int;
          deviceLimited = frame['deviceLimited'] == true;
          final q = frame['jpegQuality'];
          jpegQuality = q is int && q >= 1 && q <= 100 ? q : 0;
          return bytes;
        }
      }
      await Future<void>.delayed(const Duration(milliseconds: 35));
    }
    return null;
  }

  @override
  Future<Uint8List?> next(int level) async {
    final token = _epoch;
    final limit = height().clamp(144, level == 3 ? 720 : level == 2 ? 480 : 240);
    final target = const [144, 240, 360, 480, 720].lastWhere((h) => h <= limit);
    targetHeight = target;
    while (token == _epoch) {
      try {
        final bytes = await _read(token, target);
        if (token != _epoch) return null;
        if (bytes != null) {
          stage = 'ready';
          _first = false;
          return bytes;
        }
        stage = _first ? 'firstFrameTimeout' : 'frameTimeout';
      } on PlatformException catch (error) {
        if (token != _epoch) return null;
        if (error.code == 'cameraCancelled') {
          stage = 'cancelled';
          rethrow;
        }
        final message = error.message;
        stage = const {'open', 'open1', 'open2', 'open3', 'open4', 'open5',
          'configure', 'capture', 'image', 'request', 'disconnected', 'start',
        }.contains(message) ? message! : 'nativeError';
      } on TimeoutException {
        if (token != _epoch) return null;
        stage = _first ? 'firstFrameTimeout' : 'frameTimeout';
      }
      if (token != _epoch || !_first || _retried) return null;
      _retried = true;
      // The native host independently refuses restart after pause/stop.
      // Keep the same lens and one explicit request, without touching audio.
      await _launch(token, smaller: true);
    }
    return null;
  }

  @override
  Future<void> stop() async {
    _epoch++;
    await _channel.invokeMethod<void>('reserveStop');
  }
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
  static final _probe = OnionCodecProbe(() => _channel.invokeMethod<int>('codecCapabilities'));
  static Future<int> codecCapabilities() => _probe.get();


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
      await _channel.invokeMethod<bool>('permission')
          .timeout(const Duration(seconds: 45), onTimeout: () => false) == true;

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
    this.reserveHeight,
    this.reserveCodecMask,
    this.reserveCodecWaiting,
    this.reserveCodecFeedback,
    this.reserveVideoExhausted,
    this.videoRtt,
    this.previewOnly,
    this.reserveSlotChanged,
    this.reserveDiagnostics,
    this.waitForHandover,
    this.checkPath,
    this.media,
    this.medium,
  });

  DirectCall? media;

  // Keep the user's existing request and selected lens across a transport
  // change, never across hangup, camera-off, PiP dismissal or a new call.
  void detachTransport() {
    if (_closed || media == null) return;
    generation++;
    _cancelPacing();
    _enabled = false;
    local.value = null;
    _clearRemote();
    _framesIn = _framesOut = sentFps = receivedFps = 0;
    update({'cameraOn': false, 'cameraPending': _requested});
  }

  void attachTransport(DirectCall next) {
    if (_closed || media?.closed != true) return;
    media = next;
    if (_requested && !_audioOnly) unawaited(next.start());
  }

  final String Function()? medium;
  // The Android texture refreshes itself. Rebuild Flutter only for a new
  // surface, geometry or orientation, not on every high-rate picture.
  void _present(ValueNotifier<Uint8List?> target, Uint8List frame) {
    final current = target.value;
    if (isTexture(current) &&
        current![1] == frame[1] &&
        current[2] == frame[2] &&
        surfaceTurns(current) == surfaceTurns(frame) &&
        surfaceMirrored(current) == surfaceMirrored(frame) &&
        textureAspect(current) == textureAspect(frame) &&
        ByteData.sublistView(current).getUint64(3) ==
            ByteData.sublistView(frame).getUint64(3)) {
      return;
    }
    target.value = frame;
  }

  void directConnected() {
    if (_closed || _audioOnly) return;
    if (_requested && !_enabled) js.fire(_open(generation));
  }

  void directFrame(Map data) {
    if (_closed || _audioOnly || media?.connected != true || media!.closed) {
      return;
    }
    final self = data['self'] == true;
    if (self && (!_enabled || !_requested)) return;
    final w = data['width'], h = data['height'];
    final fps = data['fps'], id = data['texture'];
    final portrait = (w == 720 && h == 1280) || (w == 1080 && h == 1920);
    final landscape = (w == 1280 && h == 720) || (w == 1920 && h == 1080);
    if (!portrait && !landscape ||
        fps is! int ||
        fps < 0 ||
        id is! int ||
        id < 0) {
      return;
    }
    // The pinned HD surface is upright already. EGL counts completed swaps.
    final turns = portrait ? 1 : 0;
    final frame = textureFrame(id, 3, turns, applied: turns);
    if (self) {
      _lastTx = js.now();
      if (fps > 0) usedVideo = true;
      sentFps = fps;
      _present(local, frame);
    } else {
      _lastRx = js.now();
      receivedFps = fps;
      usedVideo = true;
      _present(remote, frame);
    }
  }

  void directRemoteOff() {
    _framesIn = receivedFps = 0;
    _clearRemote();
  }

  void _clearRemote() {
    remote.value = null;
    _resetDecoder();
  }

  final bool hd;
  final String? Function()? internet;
  final int Function()? rttMs;
  final int Function()? reserveHeight, videoRtt, reserveCodecMask;
  final bool Function()? reserveCodecWaiting, reserveCodecFeedback;
  final bool Function()? reserveVideoExhausted;
  final bool Function()? previewOnly;
  final Future<void> Function(int)? reserveSlotChanged;
  final Map<String, int> Function()? reserveDiagnostics;
  int _sentBytes = 0, _receivedBytes = 0;
  int _txWidth = 0, _txHeight = 0, _txTarget = 0, _txJpegQuality = 0;
  final bool Function()? waitForHandover;
  final void Function()? checkPath;

  final int Function() speed;
  int _congestedUntil = 0;
  int _ceiling = 3;

  // Native WebRTC controls its own pacing.
  int get captureLevel {
    if (media != null) return media!.connected && !media!.closed ? 3 : 0;
    final cap = hd ? 3 : 2;
    final limit = js.now() < _congestedUntil ? _ceiling : 3;
    return pathLevel().clamp(0, level).clamp(0, cap).clamp(0, limit);
  }

  final CallCamera camera;
  final void Function(Map<String, Object?>) update;
  final Future<bool> Function(Uint8List, int) send;
  final int Function() pathLevel;
  final local = ValueNotifier<Uint8List?>(null);
  final remote = ValueNotifier<Uint8List?>(null);
  int generation = 0;
  int level = 0;
  // Count complete media frames only. Never count previews or camera-off
  // markers, and do not add a timer or rebuild the view for each frame.
  bool usedVideo = false;
  int _framesOut = 0, _framesIn = 0;
  int _sampleAt = js.now();
  int sentFps = 0, receivedFps = 0;
  int _lastRx = 0, _lastTx = 0;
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
  // A camera generation can span several routes and peer visibility changes.
  // Only an image from the same uninterrupted interval may leave the device.
  int get streamEpoch => _streamEpoch;
  bool get _previewOnly => _withholdVideo || previewOnly?.call() == true;
  bool canSendFrame(int epoch) => !_closed && _enabled && !_audioOnly &&
      _handover == null && epoch == _streamEpoch && !_previewOnly;

  void suspendForHandover() {
    if (_closed) return;
    _clearRemote();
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
    if (_audioOnly &&
        !_closed &&
        (now < _lastHold || now - _lastHold >= 4000)) {
      _reportVisibility();
    }
    if (media != null) {
      level = captureLevel;
      if (now - _lastTx >= 2000) sentFps = 0;
      if (now - _lastRx >= 2000) receivedFps = 0;
      if (level == 0 || now - _lastRx >= 3000) _clearRemote();
      return;
    }
    final elapsed = now - _sampleAt;
    if (elapsed >= 900 || elapsed < 0) {
      sentFps = elapsed > 0 ? (_framesOut * 1000 / elapsed).round() : 0;
      receivedFps = elapsed > 0 ? (_framesIn * 1000 / elapsed).round() : 0;
      if (reserveHeight != null && elapsed > 0) {
        final source = camera;
        update({'videoStats': {
          'codec': onionCodecName(_sendingCodec != 0 ? _sendingCodec : _rxCodec),
          if (_encoderRecoveries > 0) 'codecRecoveries': _encoderRecoveries,
          if (_codecRate.limited) 'decoderLimited': true,
          if (_rxWidth > 0 && receivedFps > 0) 'rxWidth': _rxWidth,
          if (_rxHeight > 0 && receivedFps > 0) 'rxHeight': _rxHeight,
          if (_sendingCodec != 0 && _codecKbps > 0) 'targetKbps': _codecKbps,
          if (_rxCodec != 0) 'rxCodec': onionCodecName(_rxCodec),
          if (_txTarget > 0 && sentFps > 0) ...{
            'targetHeight': _txTarget,
            if (_sendingCodec == 0) 'targetBytes': reserveJpegTarget(_txTarget),
          },
          if (_txJpegQuality > 0 && sentFps > 0) 'jpegQuality': _txJpegQuality,
          ...?reserveDiagnostics?.call(),
          if (sentFps > 0) 'fps': sentFps,
          if (source is ReserveCamera && source.deviceLimited && sentFps > 0)
            'deviceLimited': true,
          'kbps': (_sentBytes * 8 / elapsed).round(),
          'rxKbps': (_receivedBytes * 8 / elapsed).round(),
          if (_txWidth > 0 && sentFps > 0) 'width': _txWidth,
          if (_txHeight > 0 && sentFps > 0) 'height': _txHeight,
          if ((videoRtt?.call() ?? 0) > 0) 'videoRtt': videoRtt!(),
        }});
      }
      _receivedBytes = _sentBytes = 0;
      _framesOut = _framesIn = 0;
      _sampleAt = now;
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
    if (seq <= _lastSeq) return false;
    if (plain.length == 1 && plain.first == 255) {
      _clearRemote();
    } else if (plain.length == 1 && plain.first == _noVideo) {
      if (media != null && _enabled) stop();
      if (!_withholdVideo) _streamEpoch++;
      _clearRemote();
      _peerHold
        ..reset()
        ..start();
    } else if (plain.length == 1 && plain.first == _readyForVideo) {
      _peerHold.stop();
    } else if (plain.length == 1 && plain.first == onionCodecSync &&
        (reserveCodecMask?.call() ?? 0) != 0) {
      _needCodecSync = true;
    } else if (plain.length == 1 && plain.first == onionCodecPressure &&
        reserveCodecFeedback?.call() == true && _sendingCodec != 0) {
      _codecRate.pressure();
    } else if (plain.length == 1 && plain.first == onionCodecFallback &&
        (reserveCodecMask?.call() ?? 0) != 0) {
      _forceJpeg = true;
    } else if (camera is ReserveCamera && plain.isNotEmpty && plain.first == onionCodecTag) {
      final frame = OnionCodecFrame.parse(plain);
      if (frame == null || ((reserveCodecMask?.call() ?? 0) & frame.codec) == 0) return false;
      if (!_audioOnly && level > 0 && pathLevel() > 0) {
        _receivedBytes += plain.length;
        _lastRx = js.now();
        _queueCodec(frame);
      }
    } else if (camera is FrameCamera && isVideoImage(plain)) {
      if (!_audioOnly && level > 0 && pathLevel() > 0) {
        _resetDecoder();
        usedVideo = true;
        _receivedBytes += plain.length;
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
    if (!_enabled || _closed || _audioOnly) return;
    final session = media;
    if (session != null) {
      final token = generation;
      _front = !_front;
      final front = _front;
      js.fire(
        session.camera(true, front).then<void>((ok) {
          if (_closed || token != generation || front != _front) return;
          if (!ok) {
            stop(problem: 'callVideoError');
          } else {
            update({'cameraOn': true});
          }
        }),
      );
      return;
    }
    stop();
    _front = !_front;
    js.fire(_start());
  }

  // Frame pacing belongs to this camera generation. Release the suspended
  // loop immediately on teardown, including when a lens is switched.
  final _delays = <Timer, Completer<void>>{};

  Future<void> _delay(int milliseconds) {
    final done = Completer<void>();
    late final Timer timer;
    timer = Timer(Duration(milliseconds: milliseconds), () {
      _delays.remove(timer);
      done.complete();
    });
    _delays[timer] = done;
    return done.future;
  }

  void _cancelPacing() {
    for (final entry in _delays.entries) {
      entry.key.cancel();
      entry.value.complete();
    }
    _delays.clear();
  }

  Future<void> _start() async {
    if (_closed || _audioOnly) return;
    final token = ++generation;
    _cancelPacing();
    _requested = true;
    if (media != null && !media!.connected) {
      update({'cameraPending': true, 'videoProblem': 'callDirectConnecting'});
      if (media!.localOnDemand) unawaited(media!.start());
      return;
    }
    if (media == null && (level == 0 || pathLevel() == 0)) {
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

  static const _codecChannel = MethodChannel('messenger/callVideo');
  int _sendingCodec = 0, _rxCodec = 0, _codecKbps = 0;
  int _encoderRecoveries = 0, _rxWidth = 0, _rxHeight = 0;
  final _codecRate = OnionCodecRate();
  int get sendingCodec => _sendingCodec;
  bool _needCodecSync = true, _forceJpeg = false;
  final _decodeSequence = OnionDecodeSequence();
  final _decodeQueue = <OnionCodecFrame>[];
  int _decodeEpoch = 0, _decodeFailures = 0, _decodeSilent = 0;
  bool _decodeBusy = false, _decoderActive = false;
  final _codecFeedback = Stopwatch()..start();
  int _lastCodecFeedback = -2000, _lastFallback = -2000, _lastPressure = -2000;
  int _fallbackEpoch = 0;

  Future<void> _stopCodec() async {
    try {
      await _codecChannel.invokeMethod<void>('codecStop')
          .timeout(const Duration(seconds: 2));
    } catch (_) {
      // The native camera lifecycle remains the final teardown guard.
    }
  }

  void _resetDecoder() {
    if (!_decoderActive && _decodeQueue.isEmpty) return;
    _decoderActive = false;
    _decodeEpoch++;
    _decodeQueue.clear();
    _decodeSequence.reset();
    _rxCodec = _rxWidth = _rxHeight = 0;
    _fallbackEpoch++;
    _decodeFailures = _decodeSilent = 0;
    unawaited(_stopDecoder());
  }

  Future<void> _stopDecoder() async {
    try {
      await _codecChannel.invokeMethod<void>('codecDecodeStop')
          .timeout(const Duration(seconds: 2));
    } catch (_) {}
  }

  void _codecFeedbackToPeer({bool fallback = false}) {
    final now = _codecFeedback.elapsedMilliseconds;
    if (fallback) {
      // Key requests must never suppress a more important fallback. Retry
      // once, only while the same decoder epoch still needs recovery.
      if (now - _lastFallback < 1500) return;
      _lastFallback = now;
      final epoch = ++_fallbackEpoch, decodeEpoch = _decodeEpoch;
      unawaited(() async {
        for (var attempt = 0; attempt < 2; attempt++) {
          if (_closed || _audioOnly || epoch != _fallbackEpoch ||
              decodeEpoch != _decodeEpoch || _decodeFailures < 2) {
            return;
          }
          try {
            if (await send(Uint8List.fromList([onionCodecFallback]), generation)) return;
          } catch (_) {}
          if (attempt == 0) await Future<void>.delayed(const Duration(milliseconds: 800));
        }
      }());
      return;
    }
    if (now - _lastCodecFeedback < 750) return;
    _lastCodecFeedback = now;
    js.fire(send(Uint8List.fromList([onionCodecSync]), generation));
  }

  void _decoderPressure() {
    if (reserveCodecFeedback?.call() != true) return;
    final now = _codecFeedback.elapsedMilliseconds;
    if (now - _lastPressure < 1500) return;
    _lastPressure = now;
    js.fire(send(Uint8List.fromList([onionCodecPressure]), generation));
  }

  void _queueCodec(OnionCodecFrame frame) {
    if (_decodeQueue.length >= 2) {
      _decoderPressure();
      _decodeQueue.clear();
      _decodeSequence.dropped();
    }
    if (!_decodeSequence.accept(frame)) {
      _codecFeedbackToPeer();
      return;
    }
    _decoderActive = true;
    _decodeQueue.add(frame);
    if (!_decodeBusy) unawaited(_drainCodec());
  }

  Future<void> _drainCodec() async {
    if (_decodeBusy) return;
    _decodeBusy = true;
    try {
      while (_decodeQueue.isNotEmpty && !_closed && !_audioOnly) {
        final frame = _decodeQueue.removeAt(0), epoch = _decodeEpoch;
        try {
          final result = await _codecChannel.invokeMapMethod<String, dynamic>('codecDecode', {
            'codec': frame.codec, 'width': frame.width, 'height': frame.height,
            'stream': frame.stream, 'key': frame.key, 'config': frame.config,
            'turns': frame.turns,
            'bytes': frame.payload,
          }).timeout(const Duration(seconds: 2));
          if (_closed || epoch != _decodeEpoch) continue;
          final id = result?['texture'];
          if (id is! int || id < 0) throw StateError('decoder');
          _rxCodec = frame.codec;
          if (result?['rendered'] == true) {
            _decodeFailures = _decodeSilent = 0;
            _fallbackEpoch++;
            _rxWidth = frame.width; _rxHeight = frame.height;
            usedVideo = true;
            _framesIn++;
            _present(remote, codecTextureFrame(id, level, frame.turns,
                frame.width, frame.height, result));
          } else if (++_decodeSilent >= 6) {
            // Some drivers accept inputs but never produce a displayed frame.
            // Recover at a keyframe instead of acknowledging a black stream.
            throw StateError('no decoded output');
          } else if (_decodeSilent >= 3) {
            _decoderPressure();
          }
        } catch (_) {
          if (epoch != _decodeEpoch || _closed) continue;
          _decoderPressure();
          _decodeFailures++;
          _decodeSilent = 0;
          remote.value = null;
          _decodeQueue.clear();
          _decodeSequence.dropped();
          await _stopDecoder();
          if (epoch == _decodeEpoch && !_closed) {
            _codecFeedbackToPeer(fallback: _decodeFailures >= 2);
          }
        }
      }
    } finally {
      _decodeBusy = false;
    }
  }

  ({int kbps, int fps}) _hardwareTarget(int height) {
    final stats = reserveDiagnostics?.call() ?? const <String, int>{};
    return _codecRate.target(height, stats['torVideoAckKbps'] ?? 0,
        videoRtt?.call() ?? 0, stable: stats['torVideoStable'] == 1,
        congested: stats['torVideoRateLimited'] == 1);
  }

  // This loop only runs on the negotiated Onion route. All encoded units
  // still pass the original consent, generation, encryption and ACK gates.
  // Never queue a new encoder capture while audio or receipts block video.
  Future<bool> _runHardware(int token, Stopwatch firstFrame) async {
    bool current() => !_closed && token == generation && _requested && !_audioOnly;
    final mask = reserveCodecMask!.call();
    for (final codec in onionCodecOrder(mask, mask)) {
      if (!current()) return true;
      if (_forceJpeg) break;
      final recovery = OnionEncoderRecovery();
      var restart = true;
      while (restart && current() && !_forceJpeg) {
        restart = false;
        var failed = false, smaller = false;
        int? thermalCap;
        final height = recovery.height(reserveHeight?.call() ?? 0);
        if (height < 144) break;
        final target = _hardwareTarget(height);
        _sendingCodec = codec;
        try {
          final data = await _codecChannel.invokeMapMethod<String, dynamic>('codecStart', {
            'codec': codec, 'front': _front, 'height': height,
            'kbps': target.kbps, 'fps': target.fps,
          }).timeout(const Duration(seconds: 5));
          if (!current()) return true;
          final id = data?['texture'], w = data?['width'], h = data?['height'], turns = data?['turns'];
          if (id is! int || id < 0 || w is! int || h is! int || turns is! int ||
              w < 144 || w > 1280 || h < 144 || h > 720 || w.isOdd || h.isOdd || turns < 0 || turns > 3) {
            throw StateError('encoder');
          }
          var localTurns = turns;
          void presentPose(Map? pose) {
            if (pose == null) return;
            final texture = codecTextureFrame(id, level, localTurns, w, h, pose);
            localTurns = texture[2];
            _present(local, texture);
          }
          presentPose(data);
          _needCodecSync = true;
          final running = Stopwatch()..start();
          var ready = false, dropped = 0, lastPosePoll = -500;
          while (current() && !_forceJpeg) {
            if (_handover != null) {
              await _handover!.future;
              _needCodecSync = true;
              continue;
            }
            if ((reserveCodecMask!.call() & codec) == 0) break;
            final nextHeight = recovery.height(reserveHeight?.call() ?? 0);
            if (nextHeight == 0 || _previewOnly) {
              if (nextHeight == 0 || _withholdVideo) _needCodecSync = true;
              // Orientation changes must still reach the local preview during
              // congestion/audio priority. This does not capture or send video.
              if (running.elapsedMilliseconds - lastPosePoll >= 500) {
                lastPosePoll = running.elapsedMilliseconds;
                try {
                  final pose = await _codecChannel.invokeMapMethod<String, dynamic>('codecPose')
                      .timeout(const Duration(milliseconds: 350));
                  if (!current()) return true;
                  presentPose(pose);
                } catch (_) {
                  // An older native bridge or a busy camera may omit the pose.
                }
              }
              if (nextHeight > 0 && !_withholdVideo && reserveSlotChanged != null) {
                await Future.any<void>([_delay(200), reserveSlotChanged!(200)]);
              } else {
                await _delay(200);
              }
              continue;
            }
            if (nextHeight != height && (nextHeight < height || running.elapsedMilliseconds > 3000)) {
              restart = true;
              break;
            }
            final epoch = _streamEpoch;
            final rate = _hardwareTarget(nextHeight);
            final clock = Stopwatch()..start();
            final result = await _codecChannel.invokeMapMethod<String, dynamic>('codecNext', {
              'kbps': rate.kbps, 'key': _needCodecSync,
            }).timeout(const Duration(seconds: 2));
            if (!current()) return true;
            if (result?['turns'] is int) presentPose(result);
            final bytes = result?['bytes'];
            if (bytes is! Uint8List) {
              _needCodecSync = true;
              final limit = result?['limitedHeight'];
              if (limit is int && limit >= 144 && limit < height) {
                failed = true; thermalCap = limit; break;
              }
              if (result?['dropped'] != true || ++dropped >= 3) {
                failed = true;
                smaller = result?['oversize'] == true;
                break;
              }
              await _delay(100);
              continue;
            }
            final frame = OnionCodecFrame.parse(bytes);
            if (frame == null || frame.codec != codec || frame.width != w || frame.height != h) {
              failed = true; smaller = true; break;
            }
            dropped = 0;
            if (epoch != _streamEpoch || _previewOnly || _forceJpeg) {
              _needCodecSync = true;
              continue;
            }
            if (!ready) {
              ready = true;
              update({'cameraOn': true, 'cameraPending': false, 'cameraStage': 'ready',
                'cameraFirstFrameMs': firstFrame.elapsedMilliseconds});
            }
            _needCodecSync = false;
            final sent = await send(bytes, token);
            if (!current()) return true;
            if (!sent || epoch != _streamEpoch) {
              _needCodecSync = true;
            } else {
              usedVideo = true;
              _framesOut++;
              _sentBytes += bytes.length;
              _txWidth = frame.width; _txHeight = frame.height;
              _txTarget = nextHeight; _txJpegQuality = 0; _codecKbps = rate.kbps;
            }
            final bySize = ((bytes.length + 70) * 8 / rate.kbps).ceil();
            final byFps = (1000 / rate.fps).ceil();
            final interval = bySize > byFps ? bySize : byFps;
            await _delay((interval - clock.elapsedMilliseconds).clamp(0, interval));
          }
        } catch (_) {
          // Try a bounded smaller hardware size before switching codecs.
          failed = true; smaller = true;
        }
        if (failed && current() && !_forceJpeg &&
            recovery.recover(height, smaller: smaller, thermalCap: thermalCap)) {
          _encoderRecoveries++;
          restart = true;
        }
        if (!current()) return true;
        await _stopCodec();
        if (!current()) return true;
        _sendingCodec = 0;
        local.value = null;
        if (restart && failed) await _delay(100);
      }
    }
    return !current();
  }

  Future<void> _open(int token) async {
    if (_closed || _audioOnly || token != generation) return;
    update({'cameraPending': true, 'videoProblem': null,
      'cameraStage': 'waitingRoute', 'cameraFirstFrameMs': null});
    try {
      final connecting = Stopwatch()..start();
      while (reserveHeight?.call() == 0) {
        if (token != generation || _closed || _audioOnly) return;
        if (reserveVideoExhausted?.call() == true ||
            connecting.elapsedMilliseconds > 45000) {
          stop(problem: 'callTorVideoLost');
          return;
        }
        await _delay(120);
      }
      if (token != generation || _closed || _audioOnly) return;
      final allowed = await camera.permission();
      if (token != generation) return;
      if (!allowed) {
        stop(problem: 'callVideoPermission');
        return;
      }
      if (media == null && pathLevel() == 0) {
        stop(problem: _routeError);
        return;
      }
      _enabled = true;
      final source = camera;
      if (source is! FrameCamera) {
        final ok = await media?.camera(true, _front);
        if (token != generation) return;
        if (ok != true) {
          stop(problem: 'callVideoError');
          return;
        }
        update({'cameraOn': true, 'cameraPending': false});
        return;
      }
      final firstFrame = Stopwatch()..start();
      var triedHardware = false;
      if (source is ReserveCamera && reserveCodecMask != null) {
        final wait = Stopwatch()..start();
        while (reserveCodecWaiting?.call() == true && wait.elapsedMilliseconds < 1800 &&
            token == generation) {
          await _delay(100);
        }
        if (token != generation) return;
        _forceJpeg = false;
        _encoderRecoveries = 0;
        _codecRate.reset();
        if (reserveCodecMask!.call() != 0) {
          triedHardware = true;
          if (await _runHardware(token, firstFrame)) return;
          if (token != generation) return;
        }
      }
      await source.start(_front, hd: hd);
      if (token != generation) return;
      var waitingFirst = source is ReserveCamera;
      if (!waitingFirst) update({'cameraOn': true, 'cameraPending': false});
      final clock = Stopwatch()..start();
      var nextFrame = 0;
      while (token == generation) {
        final paused = _handover;
        if (paused != null) {
          await paused.future;
          nextFrame = clock.elapsedMilliseconds;
          continue;
        }
        // Slow SimpleX signaling must not leave a mutually supported
        // hardware codec unused for the rest of the call. Promote at most
        // once, only while the same explicitly requested camera is active.
        if (!triedHardware && source is ReserveCamera &&
            !_previewOnly && (reserveCodecMask?.call() ?? 0) != 0) {
          triedHardware = true;
          await source.stop();
          if (token != generation) return;
          if (await _runHardware(token, firstFrame)) return;
          if (token != generation) return;
          await source.start(_front, hd: hd);
          if (token != generation) return;
          waitingFirst = true;
          nextFrame = clock.elapsedMilliseconds;
        }
        final epoch = _streamEpoch;
        // Preserve the local preview during audio priority or a full Tor
        // window. No high-resolution JPEG or media send for a blocked slot.
        final limited = _previewOnly;
        final available = captureLevel;
        final quality = limited && available > 0 ? 1 : available;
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
        final request = source.next(quality);
        final frame = await request.timeout(Duration(seconds: waitingFirst ? 16 : source is ReserveCamera ? 7 : 5));
        if (token != generation) return;
        if (epoch != _streamEpoch) continue;
        if (frame == null) throw StateError('camera');
        if (isVideoImage(frame) && captureLevel >= quality) {
          if (waitingFirst) {
            waitingFirst = false;
            update({'cameraOn': true, 'cameraPending': false,
              'cameraStage': 'ready', 'cameraFirstFrameMs': firstFrame.elapsedMilliseconds});
          }
          local.value = frame;
          if (token != generation) return;
          if (epoch != _streamEpoch) continue;
          final blocked = _previewOnly;
          if (limited || blocked) {
            // A preview remains local even if the queue clears mid-capture.
            // Resume with a fresh frame, never with the buffered preview.
            if (!blocked) {
              nextFrame = clock.elapsedMilliseconds;
              continue;
            }
            // While the ACK window is full, wait for a fresh slot or the
            // existing preview deadline. This never transmits a preview.
            if (!_withholdVideo && reserveSlotChanged != null &&
                previewOnly?.call() == true) {
              await Future.any<void>([
                _delay(200), reserveSlotChanged!(200),
              ]);
            } else {
              await _delay(200);
            }
            nextFrame = clock.elapsedMilliseconds;
            continue;
          }
          final accepted = await send(frame, token);
          if (token != generation) return;
          if (epoch != _streamEpoch) continue;
          if (accepted) {
            usedVideo = true;
            _sentBytes += frame.length;
            if (source is ReserveCamera) {
              _txWidth = source.width;
              _txHeight = source.actualHeight;
              _txTarget = source.constrained ? source.targetHeight : 0;
              _txJpegQuality = source.jpegQuality;
            }
            _framesOut++;
          } else if (reserveHeight == null && (internet?.call() == null ||
              quality < 3 ||
              pathLevel() < 3)) {
            // An internet transport retains HD after one isolated miss.
            // Repeated misses revoke that promotion immediately.
            // The writer is still busy. Don't let a burst of JPEGs delay voice.
            _ceiling = quality > 1 ? quality - 1 : 1;
            _congestedUntil = js.now() + 4000;
          }
        }
        final h = reserveHeight?.call();
        final budget = h == null ? speed() : reserveBudgetKbps(h);
        final onRelay = internet?.call() != null;
        final interval = h != null && h > 0
            ? reserveIntervalMs(source is ReserveCamera ? source.targetHeight : h, frame.length)
            : frameIntervalMs(
          quality,
          frame.length,
          budget,
          local: !onRelay && hd,
        );
        final paced = h == null && onRelay && interval < 100
            ? relayIntervalMs(interval, rttMs?.call() ?? 0, kbps: budget)
            : interval;
        // Pace against a monotonic deadline. Never send a burst to make up
        // for a late camera frame or time spent waiting for the network.
        final now = clock.elapsedMilliseconds;
        nextFrame = (nextFrame + paced).clamp(now, now + paced);
        await _delay(nextFrame - now);
      }
    } catch (_) {
      if (token == generation) {
        final source = camera;
        if (source is ReserveCamera) update({'cameraStage': source.stage});
        stop(problem: 'callVideoError');
      }
    }
  }

  void stop({String? problem}) {
    if (!_requested) return;
    _waitingForPath?.cancel();
    _waitingForPath = null;
    _requested = false;
    _framesOut = sentFps = 0;
    _txWidth = _txHeight = _txTarget = _txJpegQuality = _codecKbps = 0;
    _codecRate.reset();
    if (_sendingCodec != 0) {
      _sendingCodec = 0;
      unawaited(_stopCodec());
    }
    generation++;
    _cancelPacing();
    _releaseHandover();
    local.value = null;
    if (_enabled) {
      _enabled = false;
      final source = camera;
      if (source is FrameCamera) {
        js.fire(source.stop());
        if (!_closed) js.fire(send(Uint8List.fromList([255]), generation));
      } else {
        unawaited(media?.camera(false, _front));
      }
    }
    if (!_closed) {
      update({
        'cameraOn': false,
        'videoStats': null,
        'uploadLimited': false,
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
