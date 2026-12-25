import 'dart:async';

typedef LivePosition = ({
  double lat,
  double lon,
  double accuracy,
  int timestamp,
  String identity,
});

/// Short-lived direct-chat fixes. No persistence in the conversation database.
class LivePositions {
  LivePositions(this.changed);
  final void Function() changed;
  final _pins = <String, LivePosition>{};
  final _last = <String, int>{};
  final _expiry = <String, Timer>{};
  static const ttl = 30000;
  LivePosition? get(String id, String? identity, int now) {
    final p = _pins[id];
    if (p == null ||
        identity != p.identity ||
        now - p.timestamp >= ttl ||
        p.timestamp > now + 3000) {
      return null;
    }
    return p;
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
      _expiry.remove(id);
      _last.remove(id);
      if (_pins.remove(id) != null) changed();
    });
    changed();
    return true;
  }

  void forget(String id) {
    _expiry.remove(id)?.cancel();
    _last.remove(id);
    _pins.remove(id);
  }

  void clear() {
    for (final timer in _expiry.values) {
      timer.cancel();
    }
    _expiry.clear();
    _last.clear();
    _pins.clear();
  }
}
