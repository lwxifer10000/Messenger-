import '../core/app_state.dart' show SecurityProfile;
import '../mesh/internet_routes.dart';
import 'delivery_speed.dart';

/// The exported report deliberately accepts only counters, enums and flags.
/// Never include peer IDs, exception text, URLs, bridge lines or message data.
enum RouteFinding {
  disabled,
  policy,
  offline,
  radio,
  tor,
  failed,
  degraded,
  unavailable,
  partial,
  checking,
  checked,
}

typedef RouteSample = ({
  bool enabled,
  int eligible,
  int checked,
  bool failed,
  bool degraded,
  int? receiptMs,
});

class RouteDiagnostic {
  const RouteDiagnostic({
    required this.profile,
    required this.network,
    required this.radioOnly,
    required this.offline,
    required this.incomplete,
    required this.torReady,
    required this.simplexTor,
    required this.simplexReady,
    required this.peers,
    required this.queued,
    required this.samples,
    this.bridge,
    this.attempt,
  });
  final SecurityProfile profile;
  final InternetPath network;
  final bool radioOnly, offline, incomplete, torReady, simplexTor, simplexReady;
  final int peers, queued;
  final String? bridge;
  final ({DeliveryPath path, bool fallback})? attempt;
  final Map<DeliveryPath, RouteSample> samples;

  RouteFinding finding(DeliveryPath path) {
    final s = samples[path]!;
    if (!s.enabled) return RouteFinding.disabled;
    if (incomplete) return RouteFinding.policy;
    if (radioOnly) return RouteFinding.radio;
    if (offline || network == InternetPath.none) return RouteFinding.offline;
    if (path == DeliveryPath.simplex &&
        (simplexTor || profile == SecurityProfile.maximum) &&
        !simplexReady) {
      return RouteFinding.tor;
    }
    if (profile == SecurityProfile.maximum && !torReady) {
      return RouteFinding.tor;
    }
    if (s.failed) return RouteFinding.failed;
    if (s.degraded) return RouteFinding.degraded;
    if (s.eligible == 0) return RouteFinding.unavailable;
    if (s.eligible < peers || (s.checked > 0 && s.checked < s.eligible)) {
      return RouteFinding.partial;
    }
    return s.checked > 0 ? RouteFinding.checked : RouteFinding.checking;
  }

  String report() => [
    'Messenger routing v1',
    'profile=${profile.name} network=${network.name} queued=$queued peers=$peers',
    'torReady=$torReady simplexTorReady=$simplexReady bridge=${const {'obfs4', 'snowflake', 'webtunnel', 'direct'}.contains(bridge) ? bridge : 'unknown'}',
    if (attempt case final a?)
      'lastAttempt=${a.path.name} fallback=${a.fallback}',
    for (final e in samples.entries)
      '${e.key.name}=${finding(e.key).name} eligible=${e.value.eligible} checked=${e.value.checked} receiptMs=${e.value.receiptMs ?? '-'}',
  ].join('\n');
}
