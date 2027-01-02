import 'package:flutter_test/flutter_test.dart';
import 'package:ripplo/simplex/transport_policy.dart';
import 'package:ripplo/core/call_manager.dart' show onionVoiceBitrate;

void main() {
  test('242 capability intersection is symmetric and never expands local policy', () {
    for (final local in TransportProfile.values) {
      final policy = OnlineTransportPolicy(local);
      for (final remote in TransportProfile.values) {
        final peer = OnlineTransportPolicy(remote);
        final both = [local, remote];
        final expected = both.contains(TransportProfile.maximum)
            ? TransportProfile.maximum
            : both.contains(TransportProfile.balanced)
                ? TransportProfile.balanced : TransportProfile.performance;
        expect(policy.commonMedia(peer.mediaCapabilities), expected);
        expect(peer.commonMedia(policy.mediaCapabilities), expected);
      }
      expect(policy.commonMedia(null), local);
      for (final bad in [-1, 4, '3', 2.0, true, <int>[]]) {
        expect(policy.commonMedia(bad), TransportProfile.maximum);
      }
    }
  });

  test('241 Maximum Privacy never selects Lokinet or a direct route', () {
    const policy = OnlineTransportPolicy(TransportProfile.maximum);
    const ready = LokinetReadiness(
      nativeVerified: true, exitVerified: true, peerVerified: true,
      smpVerified: true, xftpVerified: true, signalingVerified: true,
    );
    for (final purpose in TransportPurpose.values) {
      expect(policy.select(purpose, torVerified: false, lokinet: ready,
          directConsent: true, directReady: true), isNull);
      expect(policy.select(purpose, torVerified: true, lokinet: ready,
          directConsent: true, directReady: true), PrivateTransport.tor);
    }
    expect(policy.permitsDirectInternetMedia(directConsent: true), isFalse);
  });

  test('241 Balanced distinguishes verified exit, media and Tor fallback', () {
    const policy = OnlineTransportPolicy(TransportProfile.balanced);
    const exit = LokinetReadiness(
      nativeVerified: true, exitVerified: true, peerVerified: false,
      smpVerified: true, xftpVerified: true, signalingVerified: true,
    );
    const call = LokinetReadiness(
      nativeVerified: true, exitVerified: false, peerVerified: true,
    );
    const unverified = LokinetReadiness(
      nativeVerified: false, exitVerified: true, peerVerified: true,
    );
    for (final purpose in TransportPurpose.values) {
      expect(policy.select(purpose, torVerified: true, lokinet: unverified,
          directConsent: true, directReady: true), PrivateTransport.tor);
      expect(policy.select(purpose, torVerified: false, lokinet: unverified,
          directConsent: true, directReady: true), isNull);
    }
    for (final purpose in [TransportPurpose.messaging, TransportPurpose.files]) {
      expect(policy.select(purpose, torVerified: true, lokinet: exit),
          PrivateTransport.lokinet);
      expect(policy.select(purpose, torVerified: false, lokinet: call), isNull);
    }
    expect(policy.select(TransportPurpose.media, torVerified: true, lokinet: call),
        PrivateTransport.lokinet);
    expect(policy.select(TransportPurpose.media, torVerified: true, lokinet: exit),
        PrivateTransport.tor);
    expect(policy.select(TransportPurpose.signaling, torVerified: false, lokinet: exit),
        PrivateTransport.lokinet);
  });

  test('241 a verified media or public exit alone never migrates SimpleX', () {
    const policy = OnlineTransportPolicy(TransportProfile.balanced);
    const incomplete = [
      LokinetReadiness(nativeVerified: true, exitVerified: true, peerVerified: true),
      LokinetReadiness(nativeVerified: true, exitVerified: true, peerVerified: true,
          smpVerified: true, signalingVerified: true),
      LokinetReadiness(nativeVerified: true, exitVerified: true, peerVerified: true,
          xftpVerified: true, signalingVerified: true),
      LokinetReadiness(nativeVerified: true, exitVerified: true, peerVerified: true,
          smpVerified: true, xftpVerified: true),
      LokinetReadiness(nativeVerified: true, exitVerified: false, peerVerified: true,
          smpVerified: true, xftpVerified: true, signalingVerified: true),
    ];
    for (final readiness in incomplete) {
      for (final purpose in [
        TransportPurpose.messaging, TransportPurpose.files, TransportPurpose.signaling,
      ]) {
        expect(policy.select(purpose, torVerified: true, lokinet: readiness),
            PrivateTransport.tor);
        expect(policy.select(purpose, torVerified: false, lokinet: readiness,
            directConsent: true, directReady: true), isNull);
      }
      expect(() => SmpProxyConfig.lokinet(9151, readiness), throwsStateError);
    }
  });

  const veilidReady = VeilidReadiness(
    nativeVerified: true, privateRouteVerified: true, peerVerified: true,
    gatewayAuthenticated: true, exitVerified: true, smpVerified: true,
    xftpVerified: true, signalingVerified: true,
  );
  const lokinetReady = LokinetReadiness(
    nativeVerified: true, exitVerified: true, peerVerified: true,
    smpVerified: true, xftpVerified: true, signalingVerified: true,
  );

  test('241 profile precedence and protected failure are exhaustive', () {
    for (final profile in TransportProfile.values) {
      final policy = OnlineTransportPolicy(profile);
      expect(policy.requiresPrivateMedia, isTrue);
      expect(policy.permitsDirectInternetMedia(directConsent: true), isFalse);
      for (final purpose in TransportPurpose.values) {
        expect(policy.select(purpose, torVerified: true, veilid: veilidReady,
            lokinet: lokinetReady, directConsent: true, directReady: true),
            switch (profile) {
              TransportProfile.performance => PrivateTransport.veilid,
              TransportProfile.balanced => PrivateTransport.lokinet,
              TransportProfile.maximum => PrivateTransport.tor,
            });
        expect(policy.select(purpose, torVerified: true, lokinet: lokinetReady),
            profile == TransportProfile.maximum
                ? PrivateTransport.tor : PrivateTransport.lokinet);
        expect(policy.select(purpose, torVerified: true), PrivateTransport.tor);
        expect(policy.select(purpose, torVerified: false,
            directConsent: true, directReady: true), isNull);
      }
    }
  });

  test('241 independent Veilid readiness gates all eight proof flags', () {
    const policy = OnlineTransportPolicy(TransportProfile.performance);
    for (var mask = 0; mask < 256; mask++) {
      bool has(int bit) => (mask & (1 << bit)) != 0;
      final ready = VeilidReadiness(
        nativeVerified: has(0), privateRouteVerified: has(1),
        peerVerified: has(2), gatewayAuthenticated: has(3),
        exitVerified: has(4), smpVerified: has(5),
        xftpVerified: has(6), signalingVerified: has(7),
      );
      for (final purpose in TransportPurpose.values) {
        final requiredBits = purpose == TransportPurpose.media ? 7 : 251;
        final eligible = (mask & requiredBits) == requiredBits;
        expect(policy.select(purpose, torVerified: true, veilid: ready),
            eligible ? PrivateTransport.veilid : PrivateTransport.tor,
            reason: '$purpose mask=$mask');
        expect(policy.select(purpose, torVerified: false, veilid: ready),
            eligible ? PrivateTransport.veilid : null,
            reason: '$purpose mask=$mask');
      }
    }
  });

  test('241 Veilid SMP requires an authenticated exit, not a peer RPC', () {
    const peerOnly = VeilidReadiness(nativeVerified: true,
        privateRouteVerified: true, peerVerified: true);
    const user = '0123456789abcdef0123456789abcdef';
    const pass = 'abcdef0123456789abcdef0123456789';
    expect(() => SmpProxyConfig.veilid(9152, peerOnly,
        username: user, password: pass), throwsStateError);
    expect(() => SmpProxyConfig.veilid(9152, veilidReady), throwsStateError);
    expect(() => SmpProxyConfig.veilid(65536, veilidReady,
        username: user, password: pass), throwsStateError);
    final config = SmpProxyConfig.veilid(9152, veilidReady,
        username: user, password: pass);
    final actual = config.apply({'unrelated': 7});
    expect(config.transport, PrivateTransport.veilid);
    expect(actual['socksProxy'], '$user:$pass@127.0.0.1:9152');
    expect(actual['hostMode'], 'public');
    expect(actual['requiredHostMode'], true);
    expect(actual['smpProxyMode'], 'always');
    expect(actual['smpProxyFallback'], 'prohibit');
    expect(config.matches(actual), true);
    actual['smpProxyFallback'] = 'allow';
    expect(config.matches(actual), false);
  });

  test('241 SMP proxy configuration preserves Tor policy and rejects readback drift', () {
    final tor = SmpProxyConfig.tor(9150);
    final config = tor.apply({'unrelated': 7, 'socksProxy': 'old',
        'requiredHostMode': true});
    expect(config['socksProxy'], '127.0.0.1:9150');
    expect(config['unrelated'], 7);
    expect(config['hostMode'], 'onionViaSocks');
    expect(config['requiredHostMode'], false);
    expect(config['smpProxyFallback'], 'prohibit');
    expect(tor.matches(config), isTrue);
    config['socksMode'] = 'onion';
    expect(tor.matches(config), isFalse);
    expect(SmpProxyConfig.tor(null).apply(config).containsKey('socksProxy'), isFalse);
    expect(() => SmpProxyConfig.tor(65536), throwsArgumentError);
  });

  test('241 Lokinet SMP must use a verified exit, public hosts and private routing', () {
    expect(() => SmpProxyConfig.lokinet(9151, const LokinetReadiness.unavailable()),
        throwsStateError);
    const ready = LokinetReadiness(
      nativeVerified: true, exitVerified: true, peerVerified: false,
      smpVerified: true, xftpVerified: true, signalingVerified: true,
    );
    const username = '0123456789abcdef0123456789abcdef';
    const password = 'fedcba9876543210fedcba9876543210';
    expect(() => SmpProxyConfig.lokinet(9151, ready), throwsStateError);
    expect(() => SmpProxyConfig.lokinet(9151, ready,
        username: 'bad@host', password: password), throwsStateError);
    final lokinet = SmpProxyConfig.lokinet(9151, ready,
        username: username, password: password);
    final config = lokinet.apply({'hostMode': 'onionViaSocks'});
    expect(config, containsPair('socksProxy',
        '$username:$password@127.0.0.1:9151'));
    expect(config, containsPair('hostMode', 'public'));
    expect(config, containsPair('requiredHostMode', true));
    expect(config, containsPair('smpProxyMode', 'always'));
    expect(config, containsPair('smpProxyFallback', 'prohibit'));
    expect(lokinet.matches(config), isTrue);
    final drift = Map<String, dynamic>.from(config)
      ..['socksProxy'] = '127.0.0.1:9151';
    expect(lokinet.matches(drift), isFalse);
    config['requiredHostMode'] = false;
    expect(lokinet.matches(config), isFalse);
  });

  test('241 audio bitrate uses evidence and reduces immediately under pressure', () {
    int rate({bool weak = false, bool heard = true, int rtt = 100, int? jitter = 20}) =>
        onionVoiceBitrate(weak: weak, heard: heard, rttMs: rtt, jitterMs: jitter);
    expect(rate(weak: true), 12000);
    expect(rate(heard: false), 16000);
    expect(rate(rtt: 0), 16000);
    expect(rate(jitter: null), 16000);
    expect(rate(rtt: 680), 16000);
    expect(rate(rtt: 200, jitter: 90), 16000);
    expect(rate(rtt: 350, jitter: 50), 20000);
    expect(rate(), 24000);
  });
}
