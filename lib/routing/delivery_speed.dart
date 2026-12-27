import 'dart:math';
import '../core/app_state.dart' show SecurityProfile;

enum DeliveryPath { simplex, nostr, briar }

/// Inputs are checked by the adapter against a particular authenticated peer.
/// No transport ever gets a score if its policy or current route rejects it.
class RoutePolicy {
  const RoutePolicy(this.profile, this.enabled);
  final SecurityProfile profile;
  final Set<DeliveryPath> enabled;
  bool get strict => profile == SecurityProfile.maximum;
  bool allows(
    DeliveryPath path, {
    required bool authorized,
    required bool viaTor,
    required bool torReady,
  }) =>
      authorized &&
      enabled.contains(path) &&
      (!strict || viaTor) &&
      (!viaTor || torReady);
}

class _Health {
  int? ms;
  int observed = 0, deviation = 0, cooldown = 0, streak = 0;
  double loss = 0;
}

/// Only elapsed times until authenticated acknowledgement. Never interpret
/// upload speed or acceptance by a broker as delivery to the other device.
class DeliverySpeed {
  final _samples = <(String, DeliveryPath), _Health>{};
  final _sent = <(String, String, DeliveryPath), int>{};
  final _last = <String, DeliveryPath>{};
  final _jitter = Random.secure();
  void reset() {
    _samples.clear();
    _sent.clear();
    _last.clear();
  }

  _Health _sample(String peer, DeliveryPath path, int now) {
    final k = (peer, path);
    final old = _samples[k];
    if (old != null && now - old.observed < 300000) return old;
    if (_samples.length >= 512) _samples.remove(_samples.keys.first);
    return _samples[k] = _Health()..observed = now;
  }

  int? estimate(String peer, DeliveryPath path, int now) {
    final s = _samples[(peer, path)];
    return s == null || now - s.observed >= 300000 ? null : s.ms;
  }

  bool degraded(String peer, DeliveryPath path, int now) =>
      (_samples[(peer, path)]?.cooldown ?? 0) > now;

  int deadline(
    String peer,
    DeliveryPath path,
    int now,
    SecurityProfile profile,
  ) {
    final s = _sample(peer, path, now);
    final (floor, factor) = switch (profile) {
      SecurityProfile.performance => (4500, 2),
      SecurityProfile.balanced => (15000, 3),
      SecurityProfile.maximum => (45000, 5),
    };
    return max(floor, min(180000, ((s.ms ?? 0) + s.deviation) * factor));
  }

  List<DeliveryPath> rank(
    String peer,
    Iterable<DeliveryPath> candidates,
    int now, {
    DeliveryPath? rejected,
    SecurityProfile profile = SecurityProfile.balanced,
    bool metered = false,
    Set<DeliveryPath> impaired = const {},
  }) {
    final paths = candidates.toSet().toList();
    final balanced = profile == SecurityProfile.balanced;
    double score(DeliveryPath path) {
      final s = _sample(peer, path, now);
      final delay = s.ms ?? 0;
      // Explore unmeasured paths on successive real submissions, never
      // by probing the contact or assigning fabricated RTT measurements.
      final penalty = s.loss * (balanced ? 2 : 1);
      final cost = delay * (1 + penalty) + s.deviation * (balanced ? 1 : .35);
      final margin = balanced ? (metered ? .18 : .12) : .03;
      return cost * (_last[peer] == path ? 1 - margin : 1) +
          (impaired.contains(path) ? 500000 : 0) +
          (s.cooldown > now ? 1000000 : 0) +
          (path == rejected ? 2000000 : 0);
    }

    final scores = {for (final p in paths) p: score(p)};
    paths.sort((a, b) => scores[a]!.compareTo(scores[b]!));
    return paths;
  }

  void start(String peer, String mid, DeliveryPath path, int now) {
    if (_sent.length >= 512) _sent.remove(_sent.keys.first);
    _sent[(peer, mid, path)] = now;
  }

  void failed(String peer, String mid, DeliveryPath path, int now) {
    if (_sent.remove((peer, mid, path)) == null) return;
    final s = _sample(peer, path, now);
    s.observed = now;
    s.loss = .75 * s.loss + .25;
    s.cooldown = now + (25000 << min(3, s.streak++)) + _jitter.nextInt(4000);
  }

  void confirmed(String peer, String mid, DeliveryPath path, int now) {
    final sent = _sent.remove((peer, mid, path));
    _sent.removeWhere((k, _) => k.$1 == peer && k.$2 == mid);
    if (sent == null) return;
    final ms = now - sent;
    if (ms < 0 || ms > 90000) return;
    final s = _sample(peer, path, now);
    s.cooldown = s.streak = 0;
    s.observed = now;
    s.loss *= .75;
    final old = s.ms;
    if (old != null) s.deviation = (3 * s.deviation + (ms - old).abs()) ~/ 4;
    s.ms = old == null ? max(1, ms) : (3 * old + ms + 2) ~/ 4;
    if (_last.length >= 512) _last.remove(_last.keys.first);
    _last[peer] = path;
  }
}
