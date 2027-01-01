import 'dart:async';

import 'chat.dart';
import 'public_operator_routes.dart';
import 'transport_policy.dart';

/// A trusted, in-process native provider. This is not a user-configurable
/// server list, a generic proxy, nor a declaration that the overlay is ready.
/// Implementations must verify the *existing* SimpleX operators and refuse
/// public direct/DNS egress. A revoked request must close its own listener.
abstract interface class OverlaySmpProvider {
  Future<OverlaySmpLease?> acquire(OverlaySmpRequest request);
}

class OverlaySmpRequest {
  const OverlaySmpRequest({
    required this.transport,
    required this.profile,
    required this.generation,
    required this.current,
    this.publicOperators = false,
  });
  final PrivateTransport transport;
  final TransportProfile profile;
  final int generation;
  final bool Function() current;
  final bool publicOperators;

  List<OperatorRoute> get destinations =>
      publicOperators ? publicOperatorRoutes : const [];

  OperatorRoute? resolve(String host, int port) =>
      publicOperators && current() ? operatorDestination(host, port) : null;
}

/// One authenticated, generation-owned, loopback-only SDK socket. The
/// provider must close the listener and every accepted stream synchronously
/// on revoke. Native health must be false as soon as the route is unsafe.
/// No evidence or credentials are persisted or taken from incoming messages.
class OverlaySmpLease {
  OverlaySmpLease({
    required this.request,
    required this.port,
    required this.username,
    required this.password,
    required bool Function() live,
    required void Function() revoke,
    this.verifiedDestinations = const {},
    this.lokinet = const LokinetReadiness.unavailable(),
    this.veilid = const VeilidReadiness(),
  }) : _live = live, _revoke = revoke;

  final OverlaySmpRequest request;
  final int port;
  final String username, password;
  // Coverage of this particular authenticated gateway session. Test
  // endpoints or peer media alone cannot authorize production SDK traffic.
  final Set<OperatorRoute> verifiedDestinations;
  final LokinetReadiness lokinet;
  final VeilidReadiness veilid;
  final bool Function() _live;
  final void Function() _revoke;
  bool _revoked = false;

  bool get live {
    if (_revoked) return false;
    try {
      if (request.current() && _live() &&
          (!request.publicOperators ||
              (verifiedDestinations.length == publicOperatorRoutes.length &&
               verifiedDestinations.containsAll(publicOperatorRoutes)))) {
        return true;
      }
    } catch (_) {
      // A provider exception is not evidence that the route still works.
    }
    revoke();
    return false;
  }

  bool get eligible =>
      OnlineTransportPolicy(request.profile)
          .preference(TransportPurpose.messaging)
          .contains(request.transport) &&
      (switch (request.transport) {
        PrivateTransport.lokinet => lokinet.simplexReady,
        PrivateTransport.veilid => veilid.simplexReady,
        _ => false,
      });

  void revoke() {
    if (_revoked) return;
    _revoked = true;
    try {
      _revoke();
    } catch (_) {
      // The SDK guard is independently revoked by its owner. No fallback
      // socket is ever opened by this lease.
    }
  }
}

/// One SDK database and one started engine, with an explicit retirement
/// barrier. Tor remains the mandatory warm reserve/control path. An overlay
/// can be chosen only after an in-process native provider supplies all live
/// evidence. Until then the behavior is exactly the existing Tor startup.
class OverlaySdkRouting {
  OverlaySdkRouting({this.provider, this.acquireTimeout = const Duration(seconds: 2)});
  final OverlaySmpProvider? provider;
  final Duration acquireTimeout;
  OverlaySmpLease? _lease;
  SimplexChat? _engine;
  int _serial = 0;
  bool _retired = false, _starting = false;
  (TransportProfile, int)? _scope;
  final _blocked = <PrivateTransport>{};

  PrivateTransport? get activeOverlay {
    final lease = _lease;
    if (lease == null || !usable || _starting) return null;
    return lease.request.transport;
  }

  /// Legacy Tor callers do not get a new requirement. A selected overlay
  /// losing health, generation or SDK readback is immediately retired.
  bool get usable {
    final lease = _lease;
    final engine = _engine;
    // A public SDK can remain running after a proxy was revoked. Require
    // the same stop/readback/restart barrier as a lost overlay lease.
    if (!_starting && !_retired && lease == null && engine != null &&
        engine.operatorTerms != null && engine.running &&
        engine.configuredProxyTransport != PrivateTransport.tor) {
      engine.revokeProxy();
      _retired = true;
    }
    if (lease != null && (!lease.live ||
        (!_starting && _engine?.configuredProxyTransport != lease.request.transport))) {
      invalidate();
    }
    return !_retired;
  }

  bool get needsStop => !usable;

  void invalidate() {
    _serial++;
    final lease = _lease;
    if (lease == null) return;
    _lease = null;
    _retired = true;
    _blocked.add(lease.request.transport);
    // Revoke SDK command authorization before touching native ownership.
    _engine?.revokeProxy();
    lease.revoke();
  }

  /// Only the mobile owner's confirmed stopped-engine path may call this.
  /// A failed/uncertain native stop must leave the barrier in place.
  void stopped() {
    if (_starting || _engine?.running == true) {
      throw StateError('overlay SDK not stopped');
    }
    invalidate();
    _retired = false;
    _engine = null;
  }

  Future<void> start(SimplexChat engine, {
    required int torPort,
    required TransportProfile profile,
    required int generation,
    required bool Function() current,
    required void Function() starting,
  }) async {
    if (_starting || _retired || engine.running) {
      throw StateError('protected SDK transition pending');
    }
    if (!current()) return;
    if (torPort < 1 || torPort > 65535) throw StateError('missing Tor reserve');
    final scope = (profile, generation);
    if (_scope != scope) {
      _scope = scope;
      _blocked.clear();
    }
    final serial = ++_serial;
    bool valid() => serial == _serial && current();
    _starting = true;
    _engine = engine;
    try {
      final source = provider;
      if (source != null) {
        for (final transport in OnlineTransportPolicy(profile)
            .preference(TransportPurpose.messaging)) {
          if (!valid()) return;
          if (transport == PrivateTransport.tor) break;
          if (_blocked.contains(transport)) continue;
          var acquiring = true;
          final request = OverlaySmpRequest(
            transport: transport, profile: profile, generation: generation,
            publicOperators: engine.operatorTerms != null,
            // A lease remains current after acquisition, until retired.
            current: () => valid() && (acquiring || _lease?.request.transport == transport),
          );
          OverlaySmpLease? candidate;
          try {
            // Discard and revoke late completions rather than allowing a
            // timed-out native attempt to acquire a second active listener.
            candidate = await source.acquire(request).then((value) {
              if (!acquiring || !valid()) {
                value?.revoke();
                return null;
              }
              return value;
            }).timeout(acquireTimeout);
          } catch (_) {
            _blocked.add(transport);
          }
          if (!valid()) {
            acquiring = false;
            candidate?.revoke();
            return;
          }
          if (candidate == null || !identical(candidate.request, request) ||
              !candidate.eligible || !candidate.live) {
            acquiring = false;
            candidate?.revoke();
            _blocked.add(transport);
            continue;
          }
          final lease = _lease = candidate;
          acquiring = false;
          bool leaseCurrent() => valid() && identical(_lease, lease) && lease.live;
          try {
            switch (transport) {
              case PrivateTransport.veilid:
                await engine.configureVeilidProxy(lease.port, profile: profile,
                    readiness: lease.veilid, username: lease.username,
                    password: lease.password, current: leaseCurrent);
              case PrivateTransport.lokinet:
                await engine.configureLokinetProxy(lease.port, profile: profile,
                    readiness: lease.lokinet, username: lease.username,
                    password: lease.password, current: leaseCurrent);
              default:
                throw StateError('invalid overlay');
            }
            if (!leaseCurrent() || engine.configuredProxyTransport != transport) {
              throw StateError('unconfirmed overlay proxy');
            }
          } catch (_) {
            engine.revokeProxy();
            if (identical(_lease, lease)) _lease = null;
            lease.revoke();
            _blocked.add(transport);
            // A network/profile/shutdown retirement cannot be reused.
            if (!valid() || _retired) return;
            continue;
          }
          // Once a start is issued, its outcome belongs to this engine.
          // Never race another proxy configuration against a native start.
          try {
            starting();
            await engine.start();
            if (!leaseCurrent() || engine.configuredProxyTransport != transport) {
              throw StateError('overlay retired during SDK start');
            }
          } catch (_) {
            invalidate();
            rethrow;
          }
          return;
        }
      }
      if (!valid()) return;
      // The embedded Tor client is the local bridge for existing operators.
      // A stale readback must never grant authorization to a later generation.
      await engine.configureProxy(torPort);
      // Private pools have their own transport contract. Only the public
      // operator engine is required to read back the Tor fallback here.
      final public = engine.operatorTerms != null;
      bool authorized() => valid() &&
          (!public || engine.configuredProxyTransport == PrivateTransport.tor);
      if (!authorized()) {
        if (public) engine.revokeProxy();
        return;
      }
      starting();
      try {
        await engine.start();
        if (public && !authorized()) {
          engine.revokeProxy();
          _retired = true;
        }
      } catch (_) {
        if (public) {
          engine.revokeProxy();
          _retired = true;
        }
        rethrow;
      }
    } finally {
      _starting = false;
    }
  }
}
