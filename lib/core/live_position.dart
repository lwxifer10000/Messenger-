import 'dart:async';

/// Preserve the last local time reference through a wall-clock jump.
/// No peer time is trusted, and a fresh OS estimate always wins.
class LiveClock {
  final _elapsed = Stopwatch()..start();
  int? _origin;
  int offset(int wall, int? reference) {
    final ticks = _elapsed.elapsedMilliseconds;
    if (reference != null) _origin = wall + reference - ticks;
    _origin ??= wall - ticks;
    final delta = _origin! + ticks - wall;
    return reference ?? (delta.abs() > 2000 ? delta : 0);
  }
}

typedef LivePosition = ({
  double lat,
  double lon,
  double accuracy,
  int timestamp,
  String identity,
});

/// Short-lived direct-chat fixes. No persistence in the conversation database.
class LivePositions {
  LivePositions(this.changed, {this.elapsedMs});
  final int Function()? elapsedMs;
  final _elapsed = Stopwatch()..start();
  int get _ticks => elapsedMs?.call() ?? _elapsed.elapsedMilliseconds;
  final _sampleTicks = <String, int>{};
  final void Function() changed;
  final _pins = <String, LivePosition>{};
  final _last = <String, int>{};
  final _expiry = <String, Timer>{};
  static const ttl = 30000;
  LivePosition? get(String id, String? identity, int now) {
    final p = _pins[id];
    final sampled = _sampleTicks[id];
    if (p == null || identity != p.identity || sampled == null) return null;
    // Keep the original age across clock corrections. Only project back
    // to wall time for the map and radar. A duplicate cannot move the anchor.
    final age = _ticks - sampled;
    if (age >= ttl || age < -3000) return null;
    final projected = now - age;
    if ((projected - p.timestamp).abs() <= 1000) return p;
    return (
      lat: p.lat,
      lon: p.lon,
      accuracy: p.accuracy,
      timestamp: projected,
      identity: p.identity,
    );
  }

  // Re-ack only the identical, still-visible sample. Never extend its TTL.
  bool matches(String id, String identity, Map body, int now) {
    final pin = get(id, identity, now);
    return pin != null &&
        body['g'] == null &&
        body['stop'] != true &&
        body['ts'] is int &&
        body['ts'] == _last[id] &&
        body['lat'] == pin.lat &&
        body['lon'] == pin.lon &&
        body['accuracy'] == pin.accuracy;
  }

  bool receive(
    String id,
    String identity,
    Map body,
    int now, {
    int clockOffset = 0,
  }) {
    final wire = body['ts'];
    if (wire is! int) return false;
    // Keep ordering on the authenticated timeline. Map the sample into
    // local wall time for UI and TTL without ever resetting its age.
    final ts = wire - clockOffset;
    if (body['g'] != null ||
        wire < (_last[id] ?? 0) ||
        (wire == _last[id] &&
            (body['stop'] != true || !_pins.containsKey(id))) ||
        ts > now + 3000 ||
        now - ts >= ttl) {
      return false;
    }
    if (body['stop'] == true) {
      _sampleTicks.remove(id);
      _pins.remove(id);
    } else {
      final x = body['lat'], y = body['lon'], a = body['accuracy'];
      if (x is! num ||
          y is! num ||
          a is! num ||
          !x.isFinite ||
          !y.isFinite ||
          !a.isFinite ||
          x.abs() > 90 ||
          y.abs() > 180 ||
          a <= 0 ||
          a > 100000) {
        return false;
      }
      _sampleTicks[id] = _ticks - (now - ts);
      _pins[id] = (
        lat: x.toDouble(),
        lon: y.toDouble(),
        accuracy: a.toDouble(),
        timestamp: ts,
        identity: identity,
      );
    }
    _last[id] = wire;
    _expiry.remove(id)?.cancel();
    _expiry[id] = Timer(Duration(milliseconds: ttl + ts - now), () {
      _sampleTicks.remove(id);
      _expiry.remove(id);
      _last.remove(id);
      if (_pins.remove(id) != null) changed();
    });
    changed();
    return true;
  }

  void forget(String id) {
    _expiry.remove(id)?.cancel();
    _sampleTicks.remove(id);
    _last.remove(id);
    _pins.remove(id);
  }

  void clear() {
    for (final timer in _expiry.values) {
      timer.cancel();
    }
    _sampleTicks.clear();
    _expiry.clear();
    _last.clear();
    _pins.clear();
  }
}
