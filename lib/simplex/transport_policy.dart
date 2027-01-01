/// Internet transport policy. Preference is not evidence that a route works.
/// No native Lokinet provider is bundled by this candidate. Until its Android
/// implementation has been verified, the production readiness is unavailable.
enum PrivateTransport { tor, lokinet, direct }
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

/// Tor-only protected profiles never permit direct internet sockets, even
/// when an older peer requests them. A lost route returns null (queue/hold).
class OnlineTransportPolicy {
  const OnlineTransportPolicy(this.profile);
  final TransportProfile profile;

  bool get requiresPrivateMedia => profile != TransportProfile.performance;

  List<PrivateTransport> preference(TransportPurpose purpose,
      {bool directConsent = false}) {
    if (profile == TransportProfile.maximum) return const [PrivateTransport.tor];
    // Balanced selects the same private route for SMP, XFTP and signaling
    // only after independent verification. Performance preserves Tor for
    // SimpleX data, with explicitly consented direct media as an option.
    if (profile == TransportProfile.performance) {
      return [
        if (purpose == TransportPurpose.media && directConsent)
          PrivateTransport.direct,
        PrivateTransport.tor,
      ];
    }
    return const [PrivateTransport.lokinet, PrivateTransport.tor];
  }

  PrivateTransport? select(TransportPurpose purpose, {
    required bool torVerified,
    LokinetReadiness lokinet = const LokinetReadiness.unavailable(),
    bool directConsent = false,
    bool directReady = false,
  }) {
    for (final route in preference(purpose, directConsent: directConsent)) {
      if (switch (route) {
        PrivateTransport.tor => torVerified,
        PrivateTransport.lokinet => lokinet.readyFor(purpose),
        PrivateTransport.direct => directConsent && directReady,
      }) {
        return route;
      }
    }
    return null;
  }

  bool permitsDirectInternetMedia({required bool directConsent}) =>
      !requiresPrivateMedia && directConsent;
}

/// Exact configuration sent to SimpleX 7.1.7. This is separate from route
/// selection: producing a config never proves that a proxy is operational.
/// No user-supplied host is accepted. The Lokinet case is an experimental
/// contract for the not-yet-bundled native provider, not an enabled route.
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
    if (port < 1 || port > 65535 ||
        !readiness.readyFor(TransportPurpose.messaging)) {
      throw StateError('unverified Lokinet SimpleX route');
    }
    // A generation-scoped private SOCKS listener refuses clients without
    // RFC 1929 credentials. Hex enables the SDK's exact user:password@ form.
    final credential = RegExp(r'^[0-9a-f]{32}$');
    if (username == null || password == null ||
        username.length != 32 || password.length != 32 ||
        !credential.hasMatch(username) || !credential.hasMatch(password)) {
      throw StateError('missing protected proxy credentials');
    }
    return SmpProxyConfig._(port, PrivateTransport.lokinet, '$username:$password@');
  }

  Map<String, Object?> get fields => {
    'socksProxy': port == null ? null : '${_credential ?? ''}127.0.0.1:$port',
    'socksMode': 'always',
    'hostMode': transport == PrivateTransport.lokinet ? 'public' : 'onionViaSocks',
    if (transport == PrivateTransport.lokinet) 'requiredHostMode': true,
    'smpProxyMode': transport == PrivateTransport.lokinet ? 'always' : 'never',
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
