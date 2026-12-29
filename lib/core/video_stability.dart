// A mobile round trip includes radio scheduling and network latency.
// Track queue growth relative to this session's own recent floor.
class VideoStability {
  static const maxRtt = 320;
  final _recent = <int>[];
  int? _lastBusy;
  int _good = 0, _fast = 0, _pressure = 0;

  bool get hd => _good >= 3;
  bool get fast => hd && _fast >= 5;

  void reset() {
    _lastBusy = null;
    _recent.clear();
    _good = _fast = _pressure = 0;
  }

  // A TLS flush may still be finishing when the next frame is ready.
  // Drop that frame, never enqueue a retry. Keep the resolution on a
  // proven route unless this happens twice within one probe interval.
  bool isolatedBusy(int now) {
    final previous = _lastBusy;
    _lastBusy = now;
    return hd && (previous == null || now - previous >= 1500);
  }

  // Only authenticated measurements taken behind video can promote a
  // route. Missing or stale samples are cleared by the caller.
  void sample(int ms) {
    if (ms <= 0 || ms > maxRtt) {
      reset();
      return;
    }
    if (_recent.length >= 8) _recent.removeAt(0);
    _recent.add(ms);
    var floor = ms;
    for (final value in _recent) {
      if (value < floor) floor = value;
    }
    final extra = ms - floor;
    final rising =
        _recent.length >= 3 &&
        ms - _recent[_recent.length - 2] >= 30 &&
        _recent[_recent.length - 2] - _recent[_recent.length - 3] >= 30;
    if (ms > 120 && (extra > 125 || rising && extra >= 90)) {
      reset();
      return;
    }
    // Gradual queue growth can stay below the two-jump threshold.
    // Back off frame rate before dropping resolution on a congested path.
    final drift = _recent.length >= 5 && extra >= 65 &&
        _recent[_recent.length - 5] < _recent[_recent.length - 4] &&
        _recent[_recent.length - 4] < _recent[_recent.length - 3] &&
        _recent[_recent.length - 3] < _recent[_recent.length - 2] &&
        _recent[_recent.length - 2] < ms;
    if (ms > 120 && (extra > 90 || drift)) {
      // A single jitter spike slows the camera without a resolution jump.
      _fast = 0;
      if (++_pressure >= 2) reset();
      return;
    }
    _pressure = 0;
    _good = (_good + 1).clamp(0, 3);
    if (ms <= 90 || ms <= 290 && extra <= (ms > 120 ? 90 : 75)) {
      _fast = (_fast + 1).clamp(0, 5);
    } else {
      _fast = 0;
    }
  }
}
