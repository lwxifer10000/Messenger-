import 'dart:async';

import 'package:flutter/foundation.dart' show ValueNotifier;
import 'package:flutter/services.dart';

import '../util/js_compat.dart' as js;

const videoTag = 4;
typedef CallPath = ({String medium, int kbps, int rttMs});

({int bitrate, int level}) callQuality(CallPath? path, bool unstable) {
  if (unstable) return (bitrate: 12000, level: 0);
  if (path == null) return (bitrate: 16000, level: 0);
  final wifi = const {'lan', 'wifi-aware', 'wifi-direct'}.contains(path.medium);
  final speed = path.kbps;
  if (path.medium == 'ble' || path.rttMs >= 350 || speed > 0 && speed < 100) {
    return (bitrate: 12000, level: 0);
  }
  if (!wifi || speed < 600) return (bitrate: 16000, level: 0);
  if (speed >= 4000 && path.rttMs < 150) return (bitrate: 32000, level: 2);
  return (bitrate: 24000, level: 1);
}

abstract interface class CallCamera {
  Future<bool> permission();
  Future<void> start(bool front);
  Future<Uint8List?> next(int level);
  Future<void> stop();
}

class AndroidCallCamera implements CallCamera {
  static const _channel = MethodChannel('messenger/callVideo');

  @override
  Future<bool> permission() async =>
      await _channel.invokeMethod<bool>('permission') == true;

  @override
  Future<void> start(bool front) => _channel.invokeMethod<void>('start', front);

  @override
  Future<Uint8List?> next(int level) =>
      _channel.invokeMethod<Uint8List>('frame', level);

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
  CallVideo(this.camera, this.update, this.send, this.pathLevel);

  final CallCamera camera;
  final void Function(Map<String, Object?>) update;
  final Future<void> Function(Uint8List, int) send;
  final int Function() pathLevel;
  final local = ValueNotifier<Uint8List?>(null);
  final remote = ValueNotifier<Uint8List?>(null);
  int generation = 0;
  int level = 0;
  int _lastRx = 0;
  int _lastSeq = -1;
  bool _enabled = false;
  bool _front = true;
  bool _closed = false;
  bool _requested = false;

  void tick(int quality) {
    level = quality;
    if (level == 0 && _requested) stop(problem: 'callVideoNetwork');
    if (level == 0 || js.now() - _lastRx >= 3000) remote.value = null;
  }

  void receive(int seq, Uint8List plain) {
    if (_closed || seq <= _lastSeq) return;
    if (plain.length == 1 && plain.first == 255) {
      remote.value = null;
    } else if (isVideoImage(plain)) {
      if (level > 0 && pathLevel() > 0) {
        remote.value = plain;
        _lastRx = js.now();
      }
    } else {
      return;
    }
    _lastSeq = seq;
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
      await camera.start(_front);
      if (token != generation) return;
      update({'cameraOn': true, 'cameraPending': false});
      while (token == generation) {
        final quality = pathLevel().clamp(0, level);
        if (quality == 0) {
          stop(problem: 'callVideoNetwork');
          return;
        }
        final frame = await camera
            .next(quality)
            .timeout(const Duration(seconds: 5));
        if (token != generation) return;
        if (frame == null) throw StateError('camera');
        if (isVideoImage(frame) && pathLevel() > 0) {
          local.value = frame;
          await send(frame, token);
        }
        await Future<void>.delayed(
          Duration(milliseconds: quality == 2 ? 100 : 200),
        );
      }
    } catch (_) {
      if (token == generation) stop(problem: 'callVideoError');
    }
  }

  void stop({String? problem}) {
    if (!_requested) return;
    _requested = false;
    generation++;
    local.value = null;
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
