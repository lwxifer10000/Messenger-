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
      }) return route;
    }
    return null;
  }

  bool permitsDirectInternetMedia({required bool directConsent}) =>
      !requiresPrivateMedia && directConsent;
}
