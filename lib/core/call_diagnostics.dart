/// One bounded accumulator for the lifetime of a single call, including
/// transport changes. Never retain a report, address, identifier or error text.
class CallDiagnostics {
  final _rtt = _Reading();
  final _jitter = _Reading();
  final _loss = _Reading();
  bool _reconnecting = false;
  int _interruptions = 0;
  bool _tor = false, _direct = false;
  bool _limited = false, _power = false, _torVideoLost = false;
  bool _stalled = false, _ice = false, _camera = false;
  int _videoHeight = 0;
  int _videoFps = 0;
  int _cause = 0;

  void voice({Object? rtt, Object? jitter, Object? loss}) {
    _rtt.add(rtt, 30000);
    _jitter.add(jitter, 30000);
    _loss.add(loss, 100);
  }

  void route(Object? route) {
    if (route == 'Tor · Onion Audio' || route == 'Tor · Onion Video') {
      _tor = true;
    }
  }

  void update(Map<String, Object?> patch) {
    if (patch['directRtc'] == true) _direct = true;
    if (patch['reconnecting'] case final bool lost) {
      if (lost && !_reconnecting && _interruptions < 9999) _interruptions++;
      _reconnecting = lost;
    }
    if (patch['uploadLimited'] == true) _limited = true;
    if (patch['videoProblem'] == 'callTorVideoLost') _torVideoLost = true;
    if (patch['videoProblem'] == 'callHdUnavailable') _camera = true;
    if (patch['videoStats'] case final Map stats) {
      if (stats['deviceLimited'] == true) _power = true;
      if (stats['reason'] == 'bandwidth') _limited = true;
      final w = stats['width'], h = stats['height'], fps = stats['fps'];
      if (w is int && h is int && fps is int &&
          w > 0 && h > 0 && w <= 1920 && h <= 1920 && fps > 0 && fps <= 60) {
        final short = w < h ? w : h;
        if (short <= 1080 && (short > _videoHeight ||
            short == _videoHeight && fps > _videoFps)) {
          _videoHeight = short;
          _videoFps = fps;
        }
      }
    }
  }

  void stalled() => _stalled = true;
  void failedIce() => _ice = true;

  // Record observable events only. A poor sample is not proof of why a
  // connection ended. The call record already carries the coarse end reason.
  void finish(String reason, String stage, {bool peer = false, bool timeout = false}) {
    _cause = switch (reason) {
      'lost' when peer => 1,
      'lost' when timeout => 2,
      'lost' => 3,
      'unreachable' when const {'ice', 'gather', 'sdp', 'turn', 'engine',
        'negotiating'}.contains(stage) => 4,
      'unreachable' when const {'noRoute', 'signal', 'sendFailed',
        'sending', 'submitted'}.contains(stage) => 5,
      _ => 0,
    };
  }

  Map<String, int>? snapshot() {
    final values = <String, int>{
      'rtt': ?_rtt.mean,
      'jitter': ?_jitter.mean,
      'loss': ?_loss.mean,
      if (_loss.peak > 0) 'peakLoss': _loss.peak,
      if (_interruptions > 0) 'interruptions': _interruptions,
      if (_tor) 'tor': 1,
      if (_direct) 'webrtc': 1,
      if (_torVideoLost) 'torVideoLost': 1,
      if (_stalled) 'stall': 1,
      if (_ice) 'ice': 1,
      if (_camera) 'camera': 1,
      if (_limited) 'upload': 1,
      if (_power) 'power': 1,
      if (_videoHeight > 0) 'height': _videoHeight,
      if (_videoFps > 0) 'fps': _videoFps,
      if (_cause != 0) 'cause': _cause,
    };
    return values.isEmpty ? null : values;
  }
}

class _Reading {
  int count = 0, sum = 0, peak = 0;
  void add(Object? value, int limit) {
    if (value is! int || value < 0 || value > limit || count >= 1000000) return;
    if (value > peak) peak = value;
    sum += value;
    count++;
  }

  int? get mean => count == 0 ? null : (sum / count).round();
}

/// Local, room-wide aggregates. Slots are roster positions, never contact
/// identifiers. Only authenticated audio and video count, never keepalives,
/// backup copies, local previews or a pending invitation.
class GroupCallDiagnostics {
  final _summary = CallDiagnostics();
  final _slots = List.generate(4, (_) => _GroupTiming());
  var _interruptions = 0;
  bool _camera = false;
  bool _limited = false;

  void link(int slot, bool ready) {
    if (slot < 0 || slot >= _slots.length) return;
    final timing = _slots[slot];
    if (timing.connected && !ready) {
      if (_interruptions < 9999) _interruptions++;
      timing.reset();
    }
    timing.connected = ready;
  }

  void drop(int slot) {
    if (slot >= 0 && slot < _slots.length) _slots[slot].reset();
  }

  void roundTrip(int ms) {
    if (ms > 0) _summary.voice(rtt: ms);
  }

  void received(int slot, {required bool video, required String? route,
      required int at, required int? sent}) {
    if (slot < 0 || slot >= _slots.length) return;
    final timing = _slots[slot];
    if (video) {
      timing.video = true;
      return;
    }
    timing.audio = true;
    final previous = timing.last;
    if (sent == null || route == null || at < 0 || sent < 0) {
      timing.last = null;
      return;
    }
    // Per-peer delay variation, independent of the two devices' clock
    // offsets. Do not mix paths, late packets or pauses into the average.
    if (previous != null && previous.route == route) {
      final transmit = sent - previous.sent;
      final arrival = at - previous.at;
      if (transmit <= 0 || arrival < 0) return;
      if (transmit <= 2000 && arrival <= 2000) {
        _summary.voice(jitter: (arrival - transmit).abs());
      }
    }
    timing.last = (sent: sent, at: at, route: route);
  }

  void cameraFailed() => _camera = true;
  void reducedForPower() => _limited = true;

  Map<String, int>? finish(String reason) {
    _summary.finish(reason, '');
    final audio = _slots.where((s) => s.audio).length;
    final video = _slots.where((s) => s.video).length;
    final report = <String, int>{
      ...?_summary.snapshot(),
      if (audio > 0) 'audioPeers': audio,
      if (video > 0) 'videoPeers': video,
      if (_interruptions > 0) 'groupDrops': _interruptions,
      if (_camera) 'camera': 1,
      if (_limited) 'power': 1,
    };
    for (final slot in _slots) {
      slot.reset();
    }
    return report.isEmpty ? null : report;
  }
}

class _GroupTiming {
  bool connected = false, audio = false, video = false;
  ({int sent, int at, String route})? last;

  void reset() {
    connected = false;
    last = null;
  }
}
