/// Internet transport policy. Preference is not evidence that a route works.
/// No native Lokinet provider is bundled by this candidate. Until its Android
/// implementation has been verified, the production readiness is unavailable.
enum PrivateTransport { tor, lokinet, direct }
enum TransportProfile { performance, balanced, maximum }
enum TransportPurpose { messaging, files, signaling, media }

class LokinetReadiness {
  const LokinetReadiness.unavailable()
      : nativeVerified = false, exitVerified = false, peerVerified = false;
  const LokinetReadiness({
    required this.nativeVerified,
    required this.exitVerified,
    required this.peerVerified,
  });

  final bool nativeVerified, exitVerified, peerVerified;

  bool readyFor(TransportPurpose purpose) => nativeVerified &&
      (purpose == TransportPurpose.media ? peerVerified : exitVerified);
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
    // Keep authenticated SMP signaling on Tor until cross-profile routing
    // has been independently validated.
    if (purpose == TransportPurpose.signaling) return const [PrivateTransport.tor];
    return [
      if (profile == TransportProfile.performance &&
          purpose == TransportPurpose.media && directConsent)
        PrivateTransport.direct,
      PrivateTransport.lokinet,
      PrivateTransport.tor,
    ];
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
  const SmpProxyConfig._(this.port, this.transport);
  final int? port;
  final PrivateTransport transport;

  factory SmpProxyConfig.tor(int? port) {
    if (port != null && (port < 1 || port > 65535)) {
      throw ArgumentError.value(port, 'port');
    }
    return SmpProxyConfig._(port, PrivateTransport.tor);
  }

  factory SmpProxyConfig.lokinet(int port, LokinetReadiness readiness) {
    if (port < 1 || port > 65535 ||
        !readiness.readyFor(TransportPurpose.messaging)) {
      throw StateError('unverified Lokinet exit');
    }
    return SmpProxyConfig._(port, PrivateTransport.lokinet);
  }

  Map<String, Object?> get fields => {
    'socksProxy': port == null ? null : '127.0.0.1:$port',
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
