/// Internet transport policy. Preference is not evidence that a route works.
/// Native media adapters in the Dev APK grant no public operator access.
/// Never represent a successful private peer RPC as an SMP/XFTP gateway.
enum PrivateTransport { tor, lokinet, direct, veilid }
enum TransportProfile { performance, balanced, maximum }
enum TransportPurpose { messaging, files, signaling, media }

class LokinetReadiness {
  const LokinetReadiness.unavailable()
      : nativeVerified = false, exitVerified = false, peerVerified = false,
        smpVerified = false, xftpVerified = false, signalingVerified = false;
  const LokinetReadiness({
    required this.nativeVerified,
    required this.exitVerified,
    required this.peerVerified,
    this.smpVerified = false,
    this.xftpVerified = false,
    this.signalingVerified = false,
  });

  final bool nativeVerified, exitVerified, peerVerified;
  final bool smpVerified, xftpVerified, signalingVerified;

  // The SimpleX SDK has a shared network config. A successful stream or
  // one successful protocol probe cannot authorize changing that config.
  // Validate both data protocols and authenticated mixed-profile signaling
  // before migrating the engine as one unit; otherwise retain Tor.
  bool get simplexReady => nativeVerified && exitVerified &&
      smpVerified && xftpVerified && signalingVerified;

  bool readyFor(TransportPurpose purpose) =>
      purpose == TransportPurpose.media
          ? nativeVerified && peerVerified
          : simplexReady;
}

/// Evidence for the Veilid provider is independent of Lokinet and Tor.
/// A private peer route is deliberately not equivalent to a TCP exit.
/// A verified, authenticated gateway must also support actual SMP, XFTP
/// and mixed-profile signaling before the shared SimpleX engine can migrate.
class VeilidReadiness {
  const VeilidReadiness({
    this.nativeVerified = false,
    this.privateRouteVerified = false,
    this.peerVerified = false,
    this.gatewayAuthenticated = false,
    this.exitVerified = false,
    this.smpVerified = false,
    this.xftpVerified = false,
    this.signalingVerified = false,
  });

  final bool nativeVerified, privateRouteVerified, peerVerified;
  final bool gatewayAuthenticated, exitVerified;
  final bool smpVerified, xftpVerified, signalingVerified;

  bool get simplexReady => nativeVerified && privateRouteVerified &&
      gatewayAuthenticated && exitVerified && smpVerified && xftpVerified &&
      signalingVerified;

  bool readyFor(TransportPurpose purpose) => purpose == TransportPurpose.media
      ? nativeVerified && privateRouteVerified && peerVerified
      : simplexReady;
}

/// Protected profiles never permit direct internet sockets, even
/// when an older peer requests them. A lost route returns null (queue/hold).
class OnlineTransportPolicy {
  const OnlineTransportPolicy(this.profile);
  final TransportProfile profile;

  bool get requiresPrivateMedia => true;

  // Sent inside the accepted contact's authenticated control. Only the
  // intersection may narrow the local allowlist. No direct-route bit exists.
  int get mediaCapabilities => switch (profile) {
    TransportProfile.performance => 3,
    TransportProfile.balanced => 2,
    TransportProfile.maximum => 0,
  };

  TransportProfile commonMedia(Object? remote) {
    if (remote == null) return profile; // Older peers negotiate descriptors.
    if (remote is! int || remote < 0 || remote > 3) { return TransportProfile.maximum; }
    final common = mediaCapabilities & remote;
    if ((common & 1) != 0) return TransportProfile.performance;
    if ((common & 2) != 0) return TransportProfile.balanced;
    return TransportProfile.maximum;
  }

  List<PrivateTransport> preference(TransportPurpose purpose,
      {bool directConsent = false}) {
    if (profile == TransportProfile.maximum) return const [PrivateTransport.tor];
    if (profile == TransportProfile.performance) {
      return const [PrivateTransport.veilid, PrivateTransport.lokinet, PrivateTransport.tor];
    }
    return const [PrivateTransport.lokinet, PrivateTransport.tor];
  }

  PrivateTransport? select(TransportPurpose purpose, {
    required bool torVerified,
    LokinetReadiness lokinet = const LokinetReadiness.unavailable(),
    VeilidReadiness veilid = const VeilidReadiness(),
    bool directConsent = false,
    bool directReady = false,
  }) {
    for (final route in preference(purpose, directConsent: directConsent)) {
      if (switch (route) {
        PrivateTransport.tor => torVerified,
        PrivateTransport.lokinet => lokinet.readyFor(purpose),
        PrivateTransport.veilid => veilid.readyFor(purpose),
        PrivateTransport.direct => false,
      }) {
        return route;
      }
    }
    return null;
  }

  bool permitsDirectInternetMedia({required bool directConsent}) =>
      false;
}

/// Exact configuration sent to SimpleX 7.1.7. This is separate from route
/// selection: producing a config never proves that a proxy is operational.
/// No user-supplied host is accepted. The overlay configurations are
/// experimental contracts for verified native providers, not enabled routes.
class SmpProxyConfig {
  const SmpProxyConfig._(this.port, this.transport, [this._credential]);
  final int? port;
  final PrivateTransport transport;
  final String? _credential;

  factory SmpProxyConfig.tor(int? port) {
    if (port != null && (port < 1 || port > 65535)) {
      throw ArgumentError.value(port, 'port');
    }
    return SmpProxyConfig._(port, PrivateTransport.tor);
  }

  factory SmpProxyConfig.lokinet(int port, LokinetReadiness readiness, {
    String? username,
    String? password,
  }) {
    return _overlay(port, PrivateTransport.lokinet,
        readiness.simplexReady, username, password);
  }

  factory SmpProxyConfig.veilid(int port, VeilidReadiness readiness, {
    String? username,
    String? password,
  }) {
    return _overlay(port, PrivateTransport.veilid,
        readiness.simplexReady, username, password);
  }

  static SmpProxyConfig _overlay(int port, PrivateTransport transport,
      bool ready, String? username, String? password) {
    if (port < 1 || port > 65535 || !ready) {
      throw StateError('unverified protected SimpleX route');
    }
    // A generation-scoped private SOCKS listener refuses clients without
    // RFC 1929 credentials. Hex enables the SDK's exact user:password@ form.
    final credential = RegExp(r'^[0-9a-f]{32}$');
    if (username == null || password == null ||
        username.length != 32 || password.length != 32 ||
        !credential.hasMatch(username) || !credential.hasMatch(password)) {
      throw StateError('missing protected proxy credentials');
    }
    return SmpProxyConfig._(port, transport, '$username:$password@');
  }

  Map<String, Object?> get fields => {
    'socksProxy': port == null ? null : '${_credential ?? ''}127.0.0.1:$port',
    'socksMode': 'always',
    'hostMode': transport != PrivateTransport.tor ? 'public' : 'onionViaSocks',
    // Reset the overlay's strict public-host requirement on Tor fallback.
    // SOCKS remains mandatory, including for servers without an onion host.
    'requiredHostMode': transport != PrivateTransport.tor,
    'smpProxyMode': transport != PrivateTransport.tor ? 'always' : 'never',
    'smpProxyFallback': port == null ? 'allow' : 'prohibit',
  };

  Map<String, dynamic> apply(Map current) {
    final config = Map<String, dynamic>.from(current)..remove('socksProxy');
    for (final entry in fields.entries) {
      if (entry.value != null) config[entry.key] = entry.value;
    }
    return config;
  }

  bool matches(Map actual) =>
      fields.entries.every((e) => actual[e.key] == e.value);
}

/// Volatile scheduling hint. No peer, address, key or proof is reused.
/// An outgoing call may prewarm before the remote answer only after a
/// recent bidirectional success on this network. Never grants media access.
class LokinetWarmupHistory {
  int? _epoch;
  final _age = Stopwatch();

  void verified(int epoch) {
    _epoch = epoch;
    _age..reset()..start();
  }

  bool mayPrepare({required int epoch, required TransportProfile profile,
      required bool acceptedHere, required bool lowPower, required bool outgoingRinging}) =>
      acceptedHere && !lowPower && profile == TransportProfile.balanced &&
      (!outgoingRinging || (_epoch == epoch && _age.isRunning &&
          _age.elapsed < const Duration(minutes: 15)));
}
