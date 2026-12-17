import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/services.dart';

const avcChannel = MethodChannel('messenger/callVideo');
const avcPart = 248, avcReport = 249;
const _texture = 247;
const _chunk = 56000, _header = 10, _maxParts = 8;
const avcLabels = {4: 'Full HD 1080p', 5: '2K QHD', 6: '4K UHD'};

/// A local reference, never accepted as a wire format.
Uint8List textureFrame(int id, int level, int turns) {
  final b = Uint8List(11)
    ..[0] = _texture
    ..[1] = level
    ..[2] = turns;
  ByteData.sublistView(b).setUint64(3, id);
  return b;
}

bool isTexture(Uint8List? bytes) =>
    bytes?.length == 11 && bytes!.first == _texture;

Future<int> avcMask({bool? front}) async {
  try {
    final mask = await avcChannel.invokeMethod<int>(
      front == null ? 'avcReceivers' : 'avcProfiles',
      {'front': front},
    );
    return (mask ?? 0) & 112;
  } catch (_) {
    return 0;
  }
}

// Promotions require a fast route, actual frames leaving the phone and
// fresh encrypted feedback from the remote decoder. No inferred 4K support.
class AvcAdaptation {
  int available = 0, remote = 0, level = 3;
  int _reported = 0, _remoteFps = 0, _good = 0, _poor = 0, _hold = 0;
  int _lastReport = -1;
  String? _route;

  void report(int seq, int mask, int fps, int now) {
    if (seq <= _lastReport || mask & ~112 != 0 || fps > 90) return;
    _lastReport = seq;
    remote = mask;
    _remoteFps = fps;
    _reported = now;
  }

  void reset() {
    level = 3;
    _good = _poor = _hold = 0;
    remote = 0;
  }

  void backOff({bool disable = false}) {
    if (disable && level > 3) available &= ~(1 << level);
    do {
      level--;
    } while (level > 3 && (available & remote & (1 << level)) == 0);
    if (level < 3) level = 3;
    _good = _poor = 0;
    _hold = 8;
  }

  void sample({
    required int now,
    required int sent,
    required int kbps,
    required int rtt,
    required bool hd,
    required String route,
  }) {
    if (_route != null && route != _route) reset();
    _route = route;
    if (!hd ||
        now < _reported ||
        now - _reported > 3500 ||
        rtt <= 0 ||
        rtt > 200 ||
        kbps < 8000) {
      if (level > 3) _hold = 6;
      level = 3;
      _good = _poor = 0;
      return;
    }
    bool supports(int target) =>
        (available & remote & (1 << target)) != 0 &&
        kbps >= const [0, 0, 0, 0, 8000, 11000, 12000][target] &&
        rtt <= const [0, 0, 0, 0, 200, 140, 100][target];
    while (level > 3 && !supports(level)) {
      backOff();
    }
    if (_hold > 0) _hold--;
    final fps = sent < _remoteFps ? sent : _remoteFps;
    if (fps < 13) {
      _good = 0;
      if (level > 3 && ++_poor >= 3) backOff();
      return;
    }
    _poor = 0;
    if (_hold > 0 || fps < (level == 3 ? 13 : 17)) {
      _good = 0;
      return;
    }
    if (++_good < (level == 3 ? 4 : 6)) return;
    _good = 0;
    for (var candidate = level + 1; candidate <= 6; candidate++) {
      if (supports(candidate)) {
        level = candidate;
        break;
      }
    }
  }
}

/// One bounded H.264 access unit. Every part is separately sealed by Calls.
/// The frame counter is independent of audio, video packet and report numbers.
Iterable<Uint8List> avcParts(Uint8List encoded, int level, int id) sync* {
  final bytes = encoded.length - 2;
  final count = (bytes + _chunk - 1) ~/ _chunk;
  if (bytes < 1 ||
      count > _maxParts ||
      encoded[0] > 3 ||
      encoded[1] > 1 ||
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
      ..[3] = encoded[1]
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
  Uint8List bytes,
  int seq,
});

class AvcAssembler {
  int _id = -1, _seq = -1, _level = 0, _turns = 0, _key = 0;
  List<Uint8List?> _parts = [];
  void clear() => _parts = [];

  AvcUnit? accept(int seq, Uint8List part) {
    if (part.length <= _header ||
        part.length > _chunk + _header ||
        part.first != avcPart ||
        !avcLabels.containsKey(part[1]) ||
        part[2] > 3 ||
        part[3] > 1 ||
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
      key: _key == 1,
      bytes: bytes.takeBytes(),
    );
  }
}

/// Serialize input to MediaCodec. Avoid feeding predicted pictures across
/// gaps, a switch of profile, or the end of a camera session.
class AvcPlayer {
  AvcPlayer(this.render);
  final void Function(Uint8List, int) render;
  int mask = 0;
  final _assembler = AvcAssembler();
  int _epoch = 0, _level = 0, _id = -1, _textureId = -1, _empty = 0;
  bool _busy = false;
  final _pending = <AvcUnit>[];

  int? accept(int seq, Uint8List part) {
    final frame = _assembler.accept(seq, part);
    if (frame == null || mask & (1 << frame.level) == 0) return null;
    if (_pending.length >= 3) _pending.clear();
    _pending.add(frame);
    if (!_busy) unawaited(_drain());
    return frame.seq;
  }

  Future<void> _drain() async {
    _busy = true;
    try {
      while (_pending.isNotEmpty) {
        final frame = _pending.removeAt(0);
        final epoch = _epoch;
        if (!frame.key && (_level != frame.level || frame.id != _id + 1)) {
          continue;
        }
        try {
          if (_level != frame.level) {
            _level = frame.level;
            final id = await avcChannel.invokeMethod<int>('avcOpen', {
              'level': _level,
            });
            if (epoch != _epoch) continue;
            _textureId = id!;
            _empty = 0;
          }
          final count = await avcChannel.invokeMethod<int>('avcDecode', {
            'bytes': frame.bytes,
          });
          if (epoch != _epoch) continue;
          if (count == null || count < 0 || count == 0 && ++_empty > 18) {
            throw StateError('decoder');
          }
          _id = frame.id;
          if (count > 0) {
            _empty = 0;
            render(textureFrame(_textureId, frame.level, frame.turns), count);
          }
        } catch (_) {
          if (epoch == _epoch) {
            mask &= ~(1 << frame.level);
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
    _assembler.clear();
    if (_level == 0) return;
    _epoch++;
    _level = 0;
    _id = -1;
    unawaited(avcChannel.invokeMethod<void>('avcClose').catchError((_) {}));
  }
}
