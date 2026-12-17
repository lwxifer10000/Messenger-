import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/services.dart';

const avcChannel = MethodChannel('messenger/callVideo');
const avcPart = 248, avcReport = 249;
const _texture = 247;
const _chunk = 56000, _header = 10, _maxParts = 8;
const avcLabels = {
  2: 'SD 360p',
  3: 'HD 720p',
  4: 'Full HD 1080p',
  5: '2K QHD',
  6: '4K UHD',
};

/// A local reference, never accepted as a wire format.
Uint8List textureFrame(int id, int level, int turns, {int applied = 0}) {
  final b = Uint8List(applied == 0 ? 11 : 12)
    ..[0] = _texture
    ..[1] = level
    ..[2] = turns;
  ByteData.sublistView(b).setUint64(3, id);
  if (applied != 0) b[11] = applied;
  return b;
}

bool isTexture(Uint8List? bytes) =>
    bytes != null &&
    (bytes.length == 11 || bytes.length == 12) &&
    bytes.first == _texture;

int surfaceTurns(Uint8List bytes) => bytes.length == 12 ? bytes[11] : 0;

// The low byte holds the original 24 fps Full HD through UHD bits. Two
// optional bytes carry the independently probed 30 and 60 fps profiles.
const legacyAvc = 0x70;
const _normal = 0x7c00, _fast = 0x7c0000;
const _rates = [24, 30, 60];

int rateBit(int level, int fps) => 1 << (level + 8 * _rates.indexOf(fps));

int limitedProfiles(int profiles, int limit) =>
    profiles &
    (legacyAvc | (limit >= 30 ? _normal : 0) | (limit >= 60 ? _fast : 0));

Future<int> avcMask({bool? front, bool rates = false}) async {
  try {
    final mask = await avcChannel.invokeMethod<int>(
      front == null ? 'avcReceivers' : 'avcProfiles',
      {'front': front, 'rates': rates},
    );
    return limitedProfiles(mask ?? 0, rates ? 60 : 24);
  } catch (_) {
    return 0;
  }
}

// Promotions require a fast route, actual frames leaving the phone and
// fresh encrypted feedback from the remote decoder. No inferred 4K support.
class AvcAdaptation {
  int available = 0, remote = 0, level = 3;
  // Zero selects the original paced JPEG path, including economy mode.
  int rate = 0;
  int _reported = 0, _remoteFps = 0, _good = 0, _poor = 0, _hold = 0;
  int _lastReport = -1, _lastSample = -1, _smooth = 0, _slow = 0, _cooldown = 0;
  int _marginal = 0;
  (int, int)? _target;
  String? _route;

  void report(int seq, int mask, int fps, int now) {
    if (seq <= _lastReport ||
        mask != limitedProfiles(mask, 60) ||
        fps < 0 ||
        fps > 90 ||
        (mask >> 16) & ~(mask >> 8) != 0) {
      return;
    }
    _lastReport = seq;
    remote = mask;
    _remoteFps = fps;
    _reported = now;
  }

  bool _common(int tier, int fps) =>
      available & remote & rateBit(tier, fps) != 0;
  bool get fastCapable => _common(level, 60) && _common(level, 30);
  int _initialRate(int tier, int limit) {
    if (limit >= 30 && _common(tier, 30)) return 30;
    return tier >= 4 && _common(tier, 24) ? 24 : 0;
  }

  void _select(int tier, int fps) {
    level = tier;
    rate = fps;
    _good = _poor = _smooth = _slow = _marginal = 0;
    _target = null;
  }

  void reset() {
    _select(3, 0);
    _hold = _cooldown = 0;
    remote = 0;
    _lastSample = _lastReport;
  }

  void backOff({bool disable = false}) {
    if (disable && rate != 0) available &= ~rateBit(level, rate);
    var lower = level - 1;
    while (lower > 3 && _initialRate(lower, 60) == 0) {
      lower--;
    }
    // Keep a compatible HD surface for link downgrades. Preserve the
    // JPEG safety net after repeated hardware configuration failures.
    final target = lower > 3 ? lower : 3;
    final continueAvc = lower > 3 || lower == 3 && !disable;
    _select(target, continueAvc ? _initialRate(target, 60) : 0);
    _hold = 8;
  }

  // Reject only the failed mode. A camera may advertise 60 Hz and then
  // refuse two simultaneous surfaces. Retry at 30 before losing resolution.
  void failed(int tier, int fps, {required bool fastSession}) {
    if (level != tier || rate == 0) return;
    if (fastSession) {
      available &= ~rateBit(tier, 60);
      _select(tier, 30);
    } else if (fps == 30 && _common(tier, 24)) {
      available &= ~rateBit(tier, 30);
      _select(tier, 24);
    } else {
      backOff(disable: true);
    }
    _cooldown = 15;
  }

  void sample({
    required int now,
    required int sent,
    required int kbps,
    required int rtt,
    required bool hd,
    required String route,
    bool sd = false,
    bool busy = false,
    int limit = 60,
  }) {
    if (_route != null && route != _route) reset();
    _route = route;
    final fresh = _lastSample != _lastReport;
    _lastSample = _lastReport;
    if ((!hd && !sd) ||
        now < _reported ||
        now - _reported > 3500 ||
        rtt <= 0 ||
        rtt > (hd ? 200 : 150) ||
        kbps < (hd ? 8000 : 2000)) {
      if (rate != 0) _hold = 6;
      _select(sd && !hd ? 2 : 3, 0);
      return;
    }
    const bandwidth = [0, 0, 2000, 8000, 8000, 11000, 12000];
    const latency = [0, 0, 150, 200, 200, 140, 100];
    bool supports(int target) =>
        _initialRate(target, limit) != 0 &&
        kbps >= bandwidth[target] &&
        rtt <= latency[target];
    final fps = sent < _remoteFps ? sent : _remoteFps;
    // Keep an already flowing picture across a narrow threshold crossing.
    // Never use this grace period to start a profile, or to override
    // receiver limits, stale feedback, congestion or a large drop.
    final marginal = level >= 3 && (!hd || !supports(level));
    if (marginal &&
        rate != 0 &&
        rate <= limit &&
        _common(level, rate) &&
        fresh &&
        !busy &&
        fps >= (rate == 60 ? 46 : 20) &&
        kbps * 10 >= bandwidth[level] * 9 &&
        rtt <= (hd ? latency[level] + (rate == 60 ? 0 : 10) : 90) &&
        _marginal < 2) {
      if (rate == 60) {
        _select(level, 30);
        _cooldown = 15;
      }
      _marginal++;
      _good = _smooth = 0;
      return;
    }
    _marginal = 0;
    final base = sd && !hd ? 2 : 3;
    if (level < base && rate == 0 || !hd && level != 2) {
      _select(
        base,
        rate != 0 && supports(base) ? _initialRate(base, limit) : 0,
      );
    }
    while (level > 3 && !supports(level)) {
      backOff();
    }
    if (rate != 0 && (rate > limit || !_common(level, rate))) {
      _select(level, _initialRate(level, limit));
      _cooldown = 12;
    }
    if (_hold > 0) _hold--;
    if (_cooldown > 0) _cooldown--;
    // Keep room for voice and retransmission pressure. A 60 fps trial
    // starts only after six separate healthy receiver reports at 30 fps.
    final headroom =
        fastCapable &&
        limit >= 60 &&
        rtt <= 100 &&
        kbps >= const [0, 0, 3200, 8000, 10000, 12000, 14400][level];
    if (rate == 60) {
      _slow = fps < 46 || !fresh ? _slow + 1 : 0;
      if (!headroom || busy || _slow >= 2) {
        _select(level, 30);
        _cooldown = 15;
        return;
      }
    }
    if (rate == 30) {
      _slow = fps < 20 || busy ? _slow + 1 : 0;
      if (_slow >= 3) {
        final next = _common(level, 24) ? 24 : 0;
        _select(next == 0 ? base : level, next);
        _hold = 10;
        _cooldown = 20;
        return;
      }
    }
    if (fps < 13) {
      _good = _smooth = 0;
      if (level > 3 && ++_poor >= 3) backOff();
      return;
    }
    _poor = 0;
    if (!fresh || busy || _hold > 0 || fps < (rate == 0 ? 13 : 17)) {
      _good = _smooth = 0;
      return;
    }
    _smooth = rate == 30 && headroom && _cooldown == 0 && fps >= 26
        ? _smooth + 1
        : 0;
    // Count samples for one specific resolution AND rate. A brief peak
    // after a long period at lower bandwidth must not trigger a restart.
    (int, int)? target;
    if (hd) {
      for (var candidate = level + 1; candidate <= 6; candidate++) {
        if (supports(candidate)) {
          target = (candidate, _initialRate(candidate, limit));
          break;
        }
      }
    }
    if (rate < 30 && supports(level) && _initialRate(level, limit) == 30) {
      target ??= (level, 30);
    }
    if (_target != target) {
      _target = target;
      _good = 0;
    }
    if (target != null &&
        ++_good >=
            (rate == 0
                ? 4
                : level == 2
                ? 3
                : 6)) {
      _select(target.$1, target.$2);
    } else if (_smooth >= 6) {
      _select(level, 60);
    }
  }
}

/// One bounded H.264 access unit. Every part is separately sealed by Calls.
/// The frame counter is independent of audio, video packet and report numbers.
Iterable<Uint8List> avcParts(
  Uint8List encoded,
  int level,
  int id, {
  int fps = 24,
}) sync* {
  final bytes = encoded.length - 2;
  final count = (bytes + _chunk - 1) ~/ _chunk;
  if (bytes < 1 ||
      count > _maxParts ||
      encoded[0] > 3 ||
      encoded[1] > 1 ||
      !_rates.contains(fps) ||
      fps == 24 && level < 4 ||
      !avcLabels.containsKey(level)) {
    return;
  }
  for (var i = 0; i < count; i++) {
    final offset = i * _chunk;
    final n = (bytes - offset).clamp(1, _chunk);
    final part = Uint8List(n + _header)
      ..[0] = avcPart
      ..[1] = level
      ..[2] = encoded[0]
      ..[3] = encoded[1] | (_rates.indexOf(fps) << 1)
      ..[8] = i
      ..[9] = count;
    ByteData.sublistView(part).setUint32(4, id);
    part.setRange(_header, part.length, encoded, 2 + offset);
    yield part;
  }
}

typedef AvcUnit = ({
  int level,
  int id,
  int turns,
  bool key,
  int fps,
  Uint8List bytes,
  int seq,
});

class AvcAssembler {
  int _id = -1, _seq = -1, _level = 0, _turns = 0, _key = 0;
  List<Uint8List?> _parts = [];
  int? get pendingKey => _parts.isNotEmpty && _key.isOdd ? _id : null;
  void clear() => _parts = [];

  AvcUnit? accept(int seq, Uint8List part) {
    if (part.length <= _header ||
        part.length > _chunk + _header ||
        part.first != avcPart ||
        !avcLabels.containsKey(part[1]) ||
        part[2] > 3 ||
        part[3] > 5 ||
        part[3] < 2 && part[1] < 4 ||
        part[8] >= part[9] ||
        part[9] > _maxParts ||
        part[8] + 1 < part[9] && part.length != _chunk + _header) {
      return null;
    }
    final id = ByteData.sublistView(part).getUint32(4);
    if (id < _id) return null;
    if (id > _id) {
      _id = id;
      _seq = seq;
      _level = part[1];
      _turns = part[2];
      _key = part[3];
      _parts = List.filled(part[9], null);
    }
    if (_parts.length != part[9] ||
        _level != part[1] ||
        _turns != part[2] ||
        _key != part[3] ||
        _parts[part[8]] != null) {
      return null;
    }
    if (seq > _seq) _seq = seq;
    _parts[part[8]] = Uint8List.sublistView(part, _header);
    if (_parts.contains(null)) return null;
    final bytes = BytesBuilder(copy: false);
    for (final item in _parts) {
      bytes.add(item!);
    }
    clear();
    return (
      id: id,
      seq: _seq,
      level: _level,
      turns: _turns,
      key: _key.isOdd,
      fps: _rates[_key >> 1],
      bytes: bytes.takeBytes(),
    );
  }
}

/// Serialize input to MediaCodec. Avoid feeding predicted pictures across
/// gaps, a switch of profile, or the end of a camera session.
class AvcPlayer {
  AvcPlayer(this.render, {this.needKey});
  final void Function(Uint8List, int) render;
  final void Function()? needKey;
  int mask = 0;
  var _assembler = AvcAssembler();
  AvcAssembler? _ahead;
  AvcUnit? _prediction;
  int _cadence = 0;
  int _epoch = 0, _level = 0, _id = -1, _textureId = -1, _empty = 0;
  bool _busy = false;
  final _pending = <AvcUnit>[];

  void _forgetPrediction() {
    _ahead = null;
    _prediction = null;
  }

  int? accept(int seq, Uint8List part) {
    final key = _assembler.pendingKey;
    // On unordered WebRTC a small predicted frame can overtake the last
    // fragment of an IDR. Save only its immediate successor. Do not advance
    // the replay watermark until the key is complete. A second gap or a
    // newer IDR resumes normal loss recovery without a playout delay.
    if (key != null &&
        part.length > _header &&
        part.first == avcPart &&
        part[3].isEven &&
        ByteData.sublistView(part).getUint32(4) == key + 1) {
      _prediction ??= (_ahead ??= AvcAssembler()).accept(seq, part);
      return null;
    }
    final frame = _assembler.accept(seq, part);
    if (frame == null) {
      if (key != _assembler.pendingKey) _forgetPrediction();
      return null;
    }
    final following = _prediction;
    final afterKey = frame.id == key && _ahead?._id == frame.id + 1;
    if (afterKey) _assembler = _ahead!;
    _forgetPrediction();
    if (mask & rateBit(frame.level, frame.fps) == 0) return null;
    // Drop obsolete predictions on a new key frame. Keep a complete GOP
    // prefix queued during decoder setup instead of dropping the first IDR.
    if (frame.key) _pending.clear();
    if (_pending.length >= 6) {
      needKey?.call();
      return null;
    }
    _pending.add(frame);
    var complete = frame.seq;
    if (afterKey &&
        following != null &&
        following.seq > frame.seq &&
        following.level == frame.level &&
        mask & rateBit(following.level, following.fps) != 0) {
      _pending.add(following);
      complete = following.seq;
    }
    if (!_busy) unawaited(_drain());
    return complete;
  }

  Future<void> _drain() async {
    _busy = true;
    try {
      while (_pending.isNotEmpty) {
        final frame = _pending.removeAt(0);
        final epoch = _epoch;
        if (!frame.key && (_level != frame.level || frame.id != _id + 1)) {
          needKey?.call();
          continue;
        }
        try {
          if (_level != frame.level || (_cadence == 24) != (frame.fps == 24)) {
            if (!frame.key) continue;
            _cadence = frame.fps;
            _level = frame.level;
            final id = await avcChannel.invokeMethod<int>('avcOpen', {
              'level': _level,
              'fps': frame.fps,
              'fast': frame.fps >= 30 && mask & rateBit(_level, 60) != 0,
            });
            if (epoch != _epoch) continue;
            _textureId = id!;
            _empty = 0;
          }
          final result = await avcChannel.invokeMethod<Object>('avcDecode', {
            'bytes': frame.bytes,
            'fps': frame.fps,
            'turns': frame.turns,
          });
          if (epoch != _epoch) continue;
          // Current Android returns the orientation of the picture actually
          // released. Older hosts only report the number of pictures.
          final (count, turns, applied) = switch (result) {
            [int n, int t, int a] when t >= 0 && t <= 3 && a >= 0 && a <= 3 => (
              n,
              t,
              a,
            ),
            int n => (n, frame.turns, 0),
            _ => (-1, 0, 0),
          };
          if (count < 0 || count == 0 && ++_empty > 18) {
            throw StateError('decoder');
          }
          _id = frame.id;
          if (count > 0) {
            _empty = 0;
            render(
              textureFrame(_textureId, frame.level, turns, applied: applied),
              count,
            );
          }
        } catch (_) {
          if (epoch == _epoch) {
            mask &= ~rateBit(frame.level, frame.fps);
            if (frame.fps == 30) mask &= ~rateBit(frame.level, 60);
            clear();
          }
        }
      }
    } finally {
      _busy = false;
    }
  }

  void clear() {
    _pending.clear();
    _forgetPrediction();
    _assembler.clear();
    if (_level == 0) return;
    _epoch++;
    _level = 0;
    _id = -1;
    unawaited(avcChannel.invokeMethod<void>('avcClose').catchError((_) {}));
  }
}
