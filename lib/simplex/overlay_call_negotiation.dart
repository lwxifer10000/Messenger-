import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';

import 'overlay_call_media.dart';

import 'overlay_media_link.dart';
import 'transport_policy.dart';

/// A private endpoint descriptor transferred only inside authenticated call
/// control. Never accept an IP, DNS exit, direct node identifier or URL.
class OverlayCallEndpoint {
  const OverlayCallEndpoint._(this.transport, this.value, this.port);
  final PrivateTransport transport;
  final String value;
  final int? port;

  /// Canonical base64url of at most 3072 bytes. Actual two-way private route
  /// blobs can exceed 1536 bytes; keep a hard cap within the SMP control budget.
  static const maxVeilidEndpointChars = 4096;

  static OverlayCallEndpoint? parse(Object? raw) {
    if (raw is! Map || raw.length < 2 || raw.length > 3) return null;
    final route = raw['route'], value = raw['endpoint'], port = raw['port'];
    if (value is! String) return null;
    if (route == 'lokinet' && raw.length == 3 && port is int &&
        port > 0 && port <= 65535 &&
        RegExp(r'^[ybndrfg8ejkmcpqxot1uwisza345h769]{51}[oy]\.loki$').hasMatch(value) &&
        !value.startsWith(List.filled(52, 'y').join())) {
      return OverlayCallEndpoint._(PrivateTransport.lokinet, value, port);
    }
    if (route == 'veilid' && raw.length == 2 && value.length >= 32 &&
        value.length <= maxVeilidEndpointChars && RegExp(r'^[A-Za-z0-9_-]+$').hasMatch(value)) {
      try {
        final bytes = base64Url.decode(base64Url.normalize(value));
        // Native import must independently prove this is a private RouteId.
        if (base64Url.encode(bytes).replaceAll('=', '') != value ||
            bytes.every((b) => b == 0)) { return null; }
        return OverlayCallEndpoint._(PrivateTransport.veilid, value, null);
      } catch (_) { return null; }
    }
    return null;
  }

  Map<String, Object> get frame => {
    'route': transport.name, 'endpoint': value, 'port': ?port,
  };
}

/// Native implementation owns one private route, confined to one accepted
/// call and its network generation. A local endpoint is not proof of a peer.
abstract interface class OverlayCallReservation {
  OverlayCallEndpoint get endpoint;
  bool get live;
  Future<OverlayMediaDatagrams?> connect(OverlayCallEndpoint remote);
  void revoke();
}

/// Optional native capability. The receiving socket is still restricted
/// to the advertised peer and cannot activate media without mutual proof.
abstract interface class ReturnPathReservation implements OverlayCallReservation {
  Future<OverlayMediaDatagrams?> listenFirst(OverlayCallEndpoint remote);
}

abstract interface class OverlayCallProvider {
  /// Return only locally verified native media capabilities. No exit needed.
  bool ready(PrivateTransport transport);
  Future<OverlayCallReservation?> reserve(PrivateTransport transport, {
    required String callId, required String peer, required String generation,
  });
}

/// Native startup can outlive a call when a network has no ready paths.
abstract interface class PendingCallProvider implements OverlayCallProvider {
  void cancelPending(String callId, String peer, String generation);
}

/// Caller proposes at most two private endpoints; callee selects the common
/// profile-compatible transport in canonical preference order. The random
/// generation is echoed in the answer, and reservations are revoked on any
/// failure, network/profile/identity change, or call termination.
/// Binding is NOT activation: a later encrypted bidirectional peer challenge
/// is required before this wire can carry existing call frames.
class OverlayCallNegotiation {
  OverlayCallNegotiation({required this.provider, required this.profile,
    required this.callId, required this.peer, required this.caller,
    required this.current, this.profileOnly = false, this.timeout = const Duration(seconds: 8)});
  static const nativeReservation = Duration(seconds: 154);
  static Duration startupBudget(PrivateTransport route) =>
      route == PrivateTransport.lokinet ? const Duration(seconds: 150)
          : const Duration(seconds: 90);

  // The caller starts first. Each side reserves its permitted transports
  // concurrently. Allow sequential binds on the answerer and one caller bind.
  static Duration negotiationBudget({required bool caller}) =>
      nativeReservation * (caller ? 2 : 1) +
      bindBudget(PrivateTransport.lokinet) * (caller ? 2 : 1) +
      bindBudget(PrivateTransport.veilid) + const Duration(seconds: 15);

  // A Lokinet lookup can consume 12s before the 250ms retry delay.
  // Keep the accepted call on Tor while the private path is being built.
  static Duration bindBudget(PrivateTransport route) =>
      route == PrivateTransport.lokinet ? const Duration(seconds: 38)
          : const Duration(milliseconds: 12500);

  static Duration proofBudget(PrivateTransport route, {required bool caller}) =>
      !caller && route == PrivateTransport.lokinet
          ? bindBudget(route) + const Duration(seconds: 14)
          : const Duration(seconds: 14);

  final OverlayCallProvider provider;
  final TransportProfile profile;
  final String callId, peer;
  final bool caller;
  final bool profileOnly;
  final bool Function() current;
  final Duration timeout;
  final _local = <PrivateTransport, OverlayCallReservation>{};
  bool _closed = false, _started = false, _answered = false;
  String? _generation;
  OverlayMediaDatagrams? _wire;
  OverlayCallMedia? _media;
  bool _mediaStarting = false;
  bool _lostLokinet = false;

  /// Only a media failure on an accepted call may restart negotiation.
  /// Explicit close and failed reservations never authorize another offer.
  bool canRecoverLokinet({required String? active, required int epoch,
      required int? recoveredEpoch, required bool lowPower}) =>
      _closed && _lostLokinet && caller && profile == TransportProfile.balanced &&
      provider is PendingCallProvider && !lowPower && epoch != recoveredEpoch &&
      validGeneration(active) && active == _generation;
  bool get retired => _closed;
  // A retired media link clears _media. Its loss must still reach recovery
  // even when the call has lasted longer than the initial setup budget.
  bool setupExpired(int ticks, int maxTicks) =>
      !_closed && !mediaStarted && ticks >= maxTicks;
  bool get mediaStarted => _media != null || _mediaStarting;
  OverlayCallMedia? get media => _media;

  bool get _valid {
    if (_closed) return false;
    try { return current(); } catch (_) { return false; }
  }
  List<PrivateTransport> get _allowed => OnlineTransportPolicy(profile)
      .preference(TransportPurpose.media)
      .where((r) => r == PrivateTransport.veilid ||
          (r == PrivateTransport.lokinet && (!profileOnly || profile == TransportProfile.balanced)))
      .toList();
  /// Only the opposite role can replace an already negotiated generation.
  /// A delayed SMP control from the previous network must be a no-op.
  static bool mayRefresh({required bool caller, required bool request,
      required String? active, required Object? previous, required Object? next,
      required int? elapsedMs}) =>
      caller == request && validGeneration(active) && previous == active &&
      (elapsedMs == null || elapsedMs >= 8000) &&
      (request ? next == null : validGeneration(next) && next != active);

  static bool validGeneration(Object? value) => value is String &&
      value.length == 32 && RegExp(r'^[0-9a-f]{32}$').hasMatch(value) &&
      value != List.filled(32, '0').join();
  Future<OverlayCallReservation?> _reserve(PrivateTransport route) async {
    if (!_valid || !_allowed.contains(route)) return null;
    final Future<OverlayCallReservation?> future;
    try {
      if (!provider.ready(route)) return null;
      future = provider.reserve(route, callId: callId, peer: peer,
          generation: _generation!);
    } catch (_) { return null; }
    try {
      final local = await future.timeout(timeout);
      if (local == null) return null;
      if (!_valid || _wire != null || !local.live || local.endpoint.transport != route ||
          OverlayCallEndpoint.parse(local.endpoint.frame) == null) {
        local.revoke();
        return null;
      }
      _local[route] = local;
      return local;
    } catch (_) {
      // A late native result cannot outlive this negotiation.
      unawaited(future.then((local) => local?.revoke()).catchError((Object _) {}));
      return null;
    }
  }

  Future<Map<String, Object>?> offer(String generation) async {
    if (!caller || _started || !_valid || !validGeneration(generation)) return null;
    _started = true;
    _generation = generation;
    try {
      final routes = _allowed;
      if (provider is PendingCallProvider) {
        await Future.wait(routes.map(_reserve));
      } else {
        for (final route in routes) {
          if (!_valid) { break; }
          await _reserve(route);
        }
      }
      if (!_valid || _local.isEmpty) { close(); return null; }
      _offered = true;
      return {'generation': generation, 'routes':
        [for (final route in routes) if (_local[route] case final local?) local.endpoint.frame]};
    } catch (_) { close(); return null; }
  }

  Future<OverlayMediaDatagrams?> _connect(
      OverlayCallReservation local, OverlayCallEndpoint remote) {
    if (caller && remote.transport == PrivateTransport.lokinet &&
        local is ReturnPathReservation) {
      return local.listenFirst(remote);
    }
    return local.connect(remote);
  }

  Future<bool> _bind(OverlayCallReservation local, OverlayCallEndpoint remote) async {
    final future = _dial ?? _connect(local, remote);
    try {
      final wire = await future.timeout(timeout);
      if (wire == null) return false;
      if (!_valid || !local.live || !wire.live || wire.transport != remote.transport) {
        wire.revoke(); return false;
      }
      _wire = wire;
      final pending = provider;
      if (pending is PendingCallProvider) {
        try { pending.cancelPending(callId, peer, _generation!); } catch (_) {}
      }
      for (final entry in _local.entries.toList()) {
        if (entry.key != remote.transport) {
          entry.value.revoke(); _local.remove(entry.key);
        }
      }
      return true;
    } catch (_) {
      unawaited(future.then((wire) => wire?.revoke()).catchError((Object _) {}));
      return false;
    }
  }

  // An authenticated hint can only start local publication. Remote binding
  // still requires a full validated offer for this same call generation.
  Future<OverlayCallReservation?>? _warming;
  void prepareLokinet(Object? generation) {
    if (caller || _started || !_valid || _generation != null ||
        provider is! PendingCallProvider || !validGeneration(generation) ||
        !_allowed.contains(PrivateTransport.lokinet)) {
      return;
    }
    _generation = generation as String;
    _warming = _reserve(PrivateTransport.lokinet);
  }

  // This hint is meaningful only after we offered our own local endpoint.
  // Cache the native connection privately until the final authenticated
  // answer confirms exactly the same peer address and port.
  Future<OverlayMediaDatagrams?>? _dial;
  OverlayCallEndpoint? _dialTarget;
  Timer? _dialGuard;
  bool _offered = false;
  void prepareBind(Map<String, dynamic> body) {
    if (!caller || !_offered || _answered || !_valid || _dial != null ||
        provider is! PendingCallProvider || body['generation'] != _generation) {
      return;
    }
    final endpoint = OverlayCallEndpoint.parse(body['selected']);
    if (endpoint == null || endpoint.transport != PrivateTransport.lokinet) return;
    final local = _local[endpoint.transport];
    if (local == null || !local.live || endpoint.value == local.endpoint.value) return;
    _dialTarget = endpoint;
    _dialGuard = Timer(bindBudget(endpoint.transport) + const Duration(seconds: 14), close);
    _dial = _connectEarly(local, endpoint);
  }

  Future<OverlayMediaDatagrams?> _connectEarly(
      OverlayCallReservation local, OverlayCallEndpoint endpoint) async {
    try {
      final wire = await _connect(local, endpoint);
      if (!_valid || !local.live || wire?.transport != endpoint.transport) {
        wire?.revoke();
        return null;
      }
      return wire;
    } catch (_) { return null; }
  }

  Future<Map<String, Object>?> answer(Map<String, dynamic> body, {
    void Function(Map<String, Object>)? binding,
  }) async {
    final generation = body['generation'], routes = body['routes'];
    if (caller || _started || !_valid || !validGeneration(generation) ||
        (_generation != null && _generation != generation) ||
        routes is! List || routes.isEmpty || routes.length > 2) {
      return null;
    }
    final remote = <PrivateTransport, OverlayCallEndpoint>{};
    for (final item in routes) {
      final endpoint = OverlayCallEndpoint.parse(item);
      if (endpoint == null || remote.containsKey(endpoint.transport)) return null;
      remote[endpoint.transport] = endpoint;
    }
    _started = true;
    _generation = generation as String;
    try {
      // Start only authenticated common routes. A slow backup must not
      // delay the preferred answer. Retire a late backup after selection.
      final pending = <PrivateTransport, Future<OverlayCallReservation?>>{};
      if (provider is PendingCallProvider) {
        for (final route in _allowed) {
          if (remote.containsKey(route)) {
            pending[route] = route == PrivateTransport.lokinet
                ? (_warming ?? _reserve(route)) : _reserve(route);
          }
        }
      }
      for (final route in _allowed) {
        final endpoint = remote[route];
        if (endpoint == null || !_valid) continue;
        final local = await (pending[route] ?? _reserve(route));
        if (local == null) continue;
        if (route == PrivateTransport.lokinet && provider is PendingCallProvider &&
            _valid && local.live && body['parallelBind'] == true) {
          binding?.call({'generation': _generation!, 'selected': local.endpoint.frame});
        }
        if (await _bind(local, endpoint)) {
          return {'generation': generation, 'selected': local.endpoint.frame};
        }
        local.revoke(); _local.remove(route);
      }
    } catch (_) { /* Fail closed; the Tor call remains active. */ }
    close(); return null;
  }

  Future<bool> accept(Map<String, dynamic> body) async {
    if (!caller || !_started || _answered || !_valid ||
        _generation == null || body['generation'] != _generation) {
      return false;
    }
    final endpoint = OverlayCallEndpoint.parse(body['selected']);
    final local = endpoint == null ? null : _local[endpoint.transport];
    if (endpoint == null || local == null) return false;
    final target = _dialTarget;
    if (target != null && (target.transport != endpoint.transport ||
        target.value != endpoint.value || target.port != endpoint.port)) {
      return false;
    }
    _answered = true;
    _dialGuard?.cancel();
    try { if (await _bind(local, endpoint)) return true; } catch (_) {}
    close(); return false;
  }

  /// Call manager alone supplies the accepted call key. A private endpoint
  /// binding is not sufficient; the resulting media link authenticates a
  /// reciprocal fresh challenge before exposing readiness to the call owner.
  Future<bool> startMedia({required SecretKey callKey, required Uint8List callId,
    required int role, required bool Function() liveCall,
    required void Function(OverlayMediaPacketKind, Uint8List) packet,
    required void Function(bool) changed,
  }) async {
    final wire = _wire, generation = _generation;
    if (!_valid || !liveCall() || _mediaStarting || _media != null ||
        wire == null || generation == null) { return false; }
    _mediaStarting = true;
    try {
      final bytes = Uint8List.fromList(List.generate(16,
          (i) => int.parse(generation.substring(i * 2, i * 2 + 2), radix: 16)));
      final link = await OverlayCallMedia.start(wire: wire, profile: profile,
        callKey: callKey, callId: callId, generation: bytes, role: role,
        current: () => _valid && liveCall() && identical(wire, _wire),
        // The answering peer starts its proof before the caller can bind.
        startup: proofBudget(wire.transport, caller: caller),
        packet: packet, changed: changed, lost: () {
          try {
            _lostLokinet = wire.transport == PrivateTransport.lokinet &&
                identical(_wire, wire) && _valid && liveCall();
          } finally {
            close();
          }
        });
      if (link == null || !_valid || !liveCall()) {
        link?.close(); close(); return false;
      }
      _media = link;
      return true;
    } catch (_) { close(); return false; }
    finally { _mediaStarting = false; }
  }

  /// Native binding evidence is intentionally not exposed as an active route.
  PrivateTransport? get boundTransport {
    if (!_valid) { close(); return null; }
    final wire = _wire;
    if (wire == null) return null;
    try { if (wire.live) return wire.transport; } catch (_) {}
    close(); return null;
  }
  void close() {
    if (_closed) return;
    _closed = true;
    _dialGuard?.cancel();
    final dial = _dial;
    if (dial != null && _wire == null) {
      unawaited(dial.then<void>((wire) { wire?.revoke(); }));
    }
    final pending = provider, generation = _generation;
    if (pending is PendingCallProvider && generation != null) {
      try { pending.cancelPending(callId, peer, generation); } catch (_) {}
    }
    _media?.close();
    _media = null;
    try { _wire?.revoke(); } catch (_) {}
    _wire = null;
    for (final local in _local.values) { try { local.revoke(); } catch (_) {} }
    _local.clear();
  }
}
