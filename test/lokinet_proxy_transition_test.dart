import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:ripplo/simplex/chat.dart';
import 'package:ripplo/simplex/native.dart';
import 'package:ripplo/simplex/transport_policy.dart';

class _NetworkTransport implements SimplexTransport {
  Map<String, dynamic> network = {'other': 7};
  bool drift = false;
  Completer<void>? readBarrier;
  int reads = 0, writes = 0;
  @override
  Future<bool> drain() async => false;
  @override
  Future<Map> command(String cmd) async {
    if (cmd == '/network') {
      reads++;
      if (readBarrier != null && reads == 2) await readBarrier!.future;
      return {'result': {'type': 'networkConfig', 'networkConfig': Map.of(network)}};
    }
    if (cmd.startsWith('/_network {')) {
      writes++;
      network = Map<String, dynamic>.from(jsonDecode(cmd.substring(10)) as Map);
      if (drift) network['socksProxy'] = '127.0.0.1:9151';
      return {'result': {'type': 'cmdOk'}};
    }
    if (cmd == '/_stop') return {'result': {'type': 'chatStopped'}};
    throw StateError('unexpected command');
  }
}

const _ready = LokinetReadiness(
  nativeVerified: true, exitVerified: true, peerVerified: false,
  smpVerified: true, xftpVerified: true, signalingVerified: true,
);
Future<void> _configure(SimplexChat chat, {
  TransportProfile profile = TransportProfile.balanced,
  bool Function()? current,
  LokinetReadiness readiness = _ready,
}) => chat.configureLokinetProxy(9151, profile: profile, readiness: readiness,
    username: '0123456789abcdef0123456789abcdef',
    password: 'abcdef0123456789abcdef0123456789',
    current: current ?? () => true);

void main() {
  test('241 checked Lokinet transition only permitted profiles with SDK readback', () async {
    final backend = _NetworkTransport();
    final engine = SimplexChat(backend, operatorTerms: 'test');
    for (final profile in [TransportProfile.maximum]) {
      await expectLater(_configure(engine, profile: profile), throwsStateError);
    }
    await expectLater(_configure(engine,
      readiness: const LokinetReadiness.unavailable()), throwsStateError);
    expect(backend.writes, 0);
    await _configure(engine);
    expect(engine.configuredProxyTransport, PrivateTransport.lokinet);
    expect(backend.network['other'], 7);
    expect(backend.network['smpProxyFallback'], 'prohibit');
    engine.running = true;
    await expectLater(_configure(engine), throwsStateError);
    expect(engine.configuredProxyTransport, isNull);
    await engine.stop();
    await engine.configureProxy(9150);
    expect(engine.configuredProxyTransport, PrivateTransport.tor);
    expect(backend.network['socksProxy'], '127.0.0.1:9150');
    expect(backend.network['requiredHostMode'], false);
  });
  test('241 Veilid transition is generation-scoped and Performance only', () async {
    final backend = _NetworkTransport();
    final engine = SimplexChat(backend, operatorTerms: 'test');
    const ready = VeilidReadiness(nativeVerified: true, privateRouteVerified: true,
        gatewayAuthenticated: true, exitVerified: true, smpVerified: true,
        xftpVerified: true, signalingVerified: true);
    var current = true;
    Future<void> start(TransportProfile profile, VeilidReadiness proof) =>
        engine.configureVeilidProxy(9152, profile: profile, readiness: proof,
            username: '0123456789abcdef0123456789abcdef',
            password: 'abcdef0123456789abcdef0123456789',
            current: () => current);
    for (final profile in [TransportProfile.maximum, TransportProfile.balanced]) {
      await expectLater(start(profile, ready), throwsStateError);
    }
    await expectLater(start(TransportProfile.performance,
        const VeilidReadiness()), throwsStateError);
    expect(backend.writes, 0);
    backend.readBarrier = Completer<void>();
    final pending = start(TransportProfile.performance, ready);
    final rejected = expectLater(pending, throwsStateError);
    for (var i = 0; i < 10 && backend.reads < 2; i++) {
      await Future<void>.delayed(Duration.zero);
    }
    expect(backend.reads, 2);
    current = false;
    engine.revokeProxy();
    backend.readBarrier!.complete();
    await rejected;
    expect(engine.configuredProxyTransport, isNull);
    current = true;
    await start(TransportProfile.performance, ready);
    expect(engine.configuredProxyTransport, PrivateTransport.veilid);
    await _configure(engine, profile: TransportProfile.performance);
    expect(engine.configuredProxyTransport, PrivateTransport.lokinet);
    await engine.configureProxy(9150);
    expect(engine.configuredProxyTransport, PrivateTransport.tor);
    expect(backend.network['socksProxy'], '127.0.0.1:9150');
    expect(backend.network['requiredHostMode'], false);
  });
  test('241 mismatched protected SDK config never authorizes traffic', () async {
    final backend = _NetworkTransport()..drift = true;
    final engine = SimplexChat(backend, operatorTerms: 'test');
    await expectLater(_configure(engine), throwsStateError);
    expect(engine.configuredProxyTransport, isNull);
    await expectLater(engine.start(), throwsStateError);
    backend.drift = false;
    await engine.configureProxy(9150);
    expect(engine.configuredProxyTransport, PrivateTransport.tor);
  });
  test('241 retired route generation cannot publish late SDK readback', () async {
    final backend = _NetworkTransport()..readBarrier = Completer<void>();
    final engine = SimplexChat(backend, operatorTerms: 'test');
    var current = true;
    final pending = _configure(engine, current: () => current);
    final rejected = expectLater(pending, throwsStateError);
    for (var i = 0; i < 10 && backend.reads < 2; i++) {
      await Future<void>.delayed(Duration.zero);
    }
    expect(backend.reads, 2);
    current = false;
    engine.revokeProxy();
    backend.readBarrier!.complete();
    await rejected;
    expect(engine.configuredProxyTransport, isNull);
    await engine.configureProxy(9150);
    expect(engine.configuredProxyTransport, PrivateTransport.tor);
  });
}
