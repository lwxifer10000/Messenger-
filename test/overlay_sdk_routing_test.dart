import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:ripplo/simplex/chat.dart';
import 'package:ripplo/simplex/native.dart';
import 'package:ripplo/simplex/overlay_sdk_routing.dart';
import 'package:ripplo/simplex/public_operator_routes.dart';
import 'package:ripplo/simplex/transport_policy.dart';

class _Sdk implements SimplexTransport {
  Map<String, dynamic> network = {'unchanged': 7};
  final calls = <String>[];
  int starts = 0, stops = 0;
  bool badStart = false, badStop = false;
  String? driftPort;
  Completer<void>? readback;
  int reads = 0;

  @override
  Future<bool> drain() async => false;

  @override
  Future<Map> command(String cmd) async {
    calls.add(cmd);
    Map result(String type, [Map values = const {}]) =>
        {'result': {'type': type, ...values}};
    if (cmd.startsWith('/_create user ')) {
      return result('activeUser', {
        'user': {'userId': 1, 'localDisplayName': 'fixture'},
      });
    }
    if (cmd == '/network') {
      reads++;
      if (reads == 2 && readback != null) await readback!.future;
      return result('networkConfig', {'networkConfig': Map.of(network)});
    }
    if (cmd.startsWith('/_network {')) {
      network = Map<String, dynamic>.from(jsonDecode(cmd.substring(10)) as Map);
      if (driftPort != null &&
          (network['socksProxy'] as String).endsWith(driftPort!)) {
        network['socksProxy'] = '127.0.0.1:9999';
      }
      return result('cmdOk');
    }
    if (cmd == '/_start main=on') {
      starts++;
      return result(badStart ? 'rejected' : 'chatStarted');
    }
    if (cmd == '/_stop') {
      stops++;
      return result(badStop ? 'rejected' : 'chatStopped');
    }
    if (cmd == '/reconnect') return result('cmdOk');
    throw StateError('unexpected command');
  }
}

const _lokinet = LokinetReadiness(
  nativeVerified: true, exitVerified: true, peerVerified: true,
  smpVerified: true, xftpVerified: true, signalingVerified: true,
);
const _veilid = VeilidReadiness(
  nativeVerified: true, privateRouteVerified: true, peerVerified: true,
  gatewayAuthenticated: true, exitVerified: true, smpVerified: true,
  xftpVerified: true, signalingVerified: true,
);

class _Provider implements OverlaySmpProvider {
  final acquisitions = <OverlaySmpRequest>[];
  final revoked = <PrivateTransport>[];
  final coverage = publicOperatorRoutes.toSet();
  bool healthy = true, peerOnly = false;
  Completer<OverlaySmpLease?>? delay;
  OverlaySmpLease lease(OverlaySmpRequest req) => OverlaySmpLease(
    request: req,
    verifiedDestinations: coverage,
    port: req.transport == PrivateTransport.veilid ? 9152 : 9151,
    username: '0123456789abcdef0123456789abcdef',
    password: 'abcdef0123456789abcdef0123456789',
    lokinet: _lokinet,
    veilid: peerOnly ? const VeilidReadiness(
      nativeVerified: true, privateRouteVerified: true, peerVerified: true,
    ) : _veilid,
    live: () => healthy,
    revoke: () => revoked.add(req.transport),
  );

  @override
  Future<OverlaySmpLease?> acquire(OverlaySmpRequest request) async {
    acquisitions.add(request);
    if (request.transport == PrivateTransport.veilid && delay != null) {
      return delay!.future;
    }
    return lease(request);
  }
}

Future<SimplexChat> _engine(_Sdk backend) async {
  final chat = SimplexChat(backend, operatorTerms: 'fixture');
  await chat.create('fixture');
  return chat;
}

Future<void> _start(OverlaySdkRouting routing, SimplexChat chat,
    TransportProfile profile, {int generation = 1, bool Function()? current}) =>
  routing.start(chat, torPort: 9150, profile: profile, generation: generation,
      current: current ?? () => true, starting: () {});

Future<void> _stop(OverlaySdkRouting route, SimplexChat chat) async {
  route.invalidate();
  await chat.stop();
  route.stopped();
}

void main() {
  test('public SDK targets use exact aliases and protocol ports', () {
    expect(publicOperatorRoutes.where((r) => r.file), hasLength(12));
    expect(publicOperatorRoutes.where((r) => !r.file), hasLength(20));
    expect(publicOperatorRoutes.map((r) => r.onion).toSet(), hasLength(32));
    for (final r in publicOperatorRoutes) {
      expect(base64Url.decode(r.pin), hasLength(32));
      expect(r.onion, matches(RegExp(r'^[a-z2-7]{56}\.onion
  test('241 native provider absent is exactly the existing Tor path', () async {
    final backend = _Sdk();
    final engine = await _engine(backend);
    final route = OverlaySdkRouting();
    await _start(route, engine, TransportProfile.performance);
    expect(backend.starts, 1);
    expect(engine.configuredProxyTransport, PrivateTransport.tor);
    expect(backend.network['socksProxy'], '127.0.0.1:9150');
    expect(route.activeOverlay, isNull);
    expect(route.usable, isTrue);
    await _stop(route, engine);
  });

  for (final (profile, expected) in const [
    (TransportProfile.performance, PrivateTransport.veilid),
    (TransportProfile.balanced, PrivateTransport.lokinet),
    (TransportProfile.maximum, PrivateTransport.tor),
  ]) {
    test('241 profile starts exactly one verified SDK route: $profile', () async {
      final backend = _Sdk();
      final engine = await _engine(backend);
      final provider = _Provider();
      final route = OverlaySdkRouting(provider: provider);
      await _start(route, engine, profile);
      expect(backend.starts, 1);
      expect(engine.configuredProxyTransport, expected);
      expect(route.activeOverlay, expected == PrivateTransport.tor ? null : expected);
      expect(provider.acquisitions.map((r) => r.transport),
          expected == PrivateTransport.tor ? isEmpty : [expected]);
      expect(backend.network['unchanged'], 7);
      expect(backend.network['smpProxyFallback'], 'prohibit');
      await _stop(route, engine);
      expect(provider.revoked, expected == PrivateTransport.tor ? isEmpty : [expected]);
    });
  }

  test('241 peer-only proof or bad readback fall back privately before start', () async {
    final backend = _Sdk()..driftPort = ':9151';
    final engine = await _engine(backend);
    final provider = _Provider()..peerOnly = true;
    final route = OverlaySdkRouting(provider: provider);
    await _start(route, engine, TransportProfile.performance);
    expect(provider.acquisitions.map((r) => r.transport),
        [PrivateTransport.veilid, PrivateTransport.lokinet]);
    expect(provider.revoked, [PrivateTransport.veilid, PrivateTransport.lokinet]);
    expect(engine.configuredProxyTransport, PrivateTransport.tor);
    expect(backend.starts, 1);
    expect(backend.network['socksProxy'], '127.0.0.1:9150');
    await _stop(route, engine);
  });

  test('241 health loss revokes every SDK command before fallback and quarantines the route', () async {
    final backend = _Sdk();
    final engine = await _engine(backend);
    final provider = _Provider();
    final route = OverlaySdkRouting(provider: provider);
    await _start(route, engine, TransportProfile.performance);
    await engine.reconnect();
    provider.healthy = false;
    final commandCount = backend.calls.length;
    await expectLater(engine.reconnect(), throwsStateError);
    expect(backend.calls.length, commandCount);
    expect(engine.configuredProxyTransport, isNull);
    expect(route.needsStop, isTrue);
    expect(provider.revoked, [PrivateTransport.veilid]);
    await expectLater(_start(route, engine, TransportProfile.performance), throwsStateError);
    provider.healthy = true;
    // A previous lease may not revive when the native provider recovers.
    await expectLater(engine.reconnect(), throwsStateError);
    await _stop(route, engine);
    await _start(route, engine, TransportProfile.performance);
    expect(engine.configuredProxyTransport, PrivateTransport.lokinet);
    expect(backend.starts, 2);
    await _stop(route, engine);
    await _start(route, engine, TransportProfile.performance, generation: 2);
    expect(engine.configuredProxyTransport, PrivateTransport.veilid);
    await _stop(route, engine);
  });

  test('241 a late native acquisition is revoked, never used after deadline', () async {
    final backend = _Sdk();
    final engine = await _engine(backend);
    final provider = _Provider()..delay = Completer<OverlaySmpLease?>();
    final route = OverlaySdkRouting(provider: provider,
        acquireTimeout: const Duration(milliseconds: 20));
    await _start(route, engine, TransportProfile.performance);
    expect(engine.configuredProxyTransport, PrivateTransport.lokinet);
    final late = provider.lease(provider.acquisitions.first);
    provider.delay!.complete(late);
    await Future<void>.delayed(Duration.zero);
    expect(late.live, isFalse);
    expect(provider.revoked, [PrivateTransport.veilid]);
    expect(backend.starts, 1);
    await _stop(route, engine);
  });

  test('241 profile or network invalidation during SDK readback cannot start a stale engine', () async {
    final backend = _Sdk()..readback = Completer<void>();
    final engine = await _engine(backend);
    final provider = _Provider();
    final route = OverlaySdkRouting(provider: provider);
    final pending = _start(route, engine, TransportProfile.performance);
    for (var i = 0; i < 50 && backend.reads < 2; i++) {
      await Future<void>.delayed(Duration.zero);
    }
    expect(backend.reads, 2);
    route.invalidate();
    backend.readback!.complete();
    await pending;
    expect(backend.starts, 0);
    expect(route.needsStop, isTrue);
    expect(engine.configuredProxyTransport, isNull);
    await _stop(route, engine);
    await _start(route, engine, TransportProfile.maximum, generation: 2);
    expect(engine.configuredProxyTransport, PrivateTransport.tor);
    expect(provider.revoked, [PrivateTransport.veilid]);
    await _stop(route, engine);
  });

  test('241 uncertain native overlay start requires a confirmed native stop', () async {
    final backend = _Sdk()..badStart = true;
    final engine = await _engine(backend);
    final provider = _Provider();
    final route = OverlaySdkRouting(provider: provider);
    await expectLater(_start(route, engine, TransportProfile.balanced),
        throwsA(isA<SxException>()));
    expect(engine.running, isFalse);
    expect(route.needsStop, isTrue);
    await expectLater(engine.configureProxy(9150), throwsStateError);
    backend.badStop = true;
    await expectLater(engine.stop(), throwsA(isA<SxException>()));
    expect(backend.stops, 1);
    await expectLater(engine.configureProxy(9150), throwsStateError);
    backend.badStop = false;
    await engine.stop();
    expect(backend.stops, 2);
    route.stopped();
    backend.badStart = false;
    await _start(route, engine, TransportProfile.balanced);
    expect(engine.configuredProxyTransport, PrivateTransport.tor);
    await _stop(route, engine);
  });
}
)));
      expect(operatorDestination(r.host, 443), r);
      expect(operatorDestination(r.onion, 5223), r.file ? isNull : equals(r));
      expect(operatorDestination('${r.onion}.invalid', 443), isNull);
      expect(operatorDestination(r.host, 80), isNull);
    }
    expect(operatorDestination('127.0.0.1', 443), isNull);
    expect(operatorDestination('smp7.simplex.im', 5223), isNull);
  });

  test('partial public bridge coverage preserves the Tor reserve', () async {
    final provider = _Provider();
    provider.coverage.removeWhere((r) => r.file);
    final route = OverlaySdkRouting(provider: provider);
    final engine = await _engine(_Sdk());
    await _start(route, engine, TransportProfile.performance);
    expect(engine.configuredProxyTransport, PrivateTransport.tor);
    expect(provider.revoked, [PrivateTransport.veilid, PrivateTransport.lokinet]);
    await _stop(route, engine);
  });

  test('live public coverage loss retires this SDK generation', () async {
    final provider = _Provider();
    final route = OverlaySdkRouting(provider: provider);
    final engine = await _engine(_Sdk());
    await _start(route, engine, TransportProfile.balanced);
    final request = provider.acquisitions.single;
    final service = request.destinations.first;
    expect(request.resolve(service.onion, 5223), service);
    provider.coverage.remove(service);
    expect(route.usable, isFalse);
    expect(request.resolve(service.onion, 5223), isNull);
    expect(engine.configuredProxyTransport, isNull);
    await _stop(route, engine);
  });

  test('241 native provider absent is exactly the existing Tor path', () async {
    final backend = _Sdk();
    final engine = await _engine(backend);
    final route = OverlaySdkRouting();
    await _start(route, engine, TransportProfile.performance);
    expect(backend.starts, 1);
    expect(engine.configuredProxyTransport, PrivateTransport.tor);
    expect(backend.network['socksProxy'], '127.0.0.1:9150');
    expect(route.activeOverlay, isNull);
    expect(route.usable, isTrue);
    await _stop(route, engine);
  });

  for (final (profile, expected) in const [
    (TransportProfile.performance, PrivateTransport.veilid),
    (TransportProfile.balanced, PrivateTransport.lokinet),
    (TransportProfile.maximum, PrivateTransport.tor),
  ]) {
    test('241 profile starts exactly one verified SDK route: $profile', () async {
      final backend = _Sdk();
      final engine = await _engine(backend);
      final provider = _Provider();
      final route = OverlaySdkRouting(provider: provider);
      await _start(route, engine, profile);
      expect(backend.starts, 1);
      expect(engine.configuredProxyTransport, expected);
      expect(route.activeOverlay, expected == PrivateTransport.tor ? null : expected);
      expect(provider.acquisitions.map((r) => r.transport),
          expected == PrivateTransport.tor ? isEmpty : [expected]);
      expect(backend.network['unchanged'], 7);
      expect(backend.network['smpProxyFallback'], 'prohibit');
      await _stop(route, engine);
      expect(provider.revoked, expected == PrivateTransport.tor ? isEmpty : [expected]);
    });
  }

  test('241 peer-only proof or bad readback fall back privately before start', () async {
    final backend = _Sdk()..driftPort = ':9151';
    final engine = await _engine(backend);
    final provider = _Provider()..peerOnly = true;
    final route = OverlaySdkRouting(provider: provider);
    await _start(route, engine, TransportProfile.performance);
    expect(provider.acquisitions.map((r) => r.transport),
        [PrivateTransport.veilid, PrivateTransport.lokinet]);
    expect(provider.revoked, [PrivateTransport.veilid, PrivateTransport.lokinet]);
    expect(engine.configuredProxyTransport, PrivateTransport.tor);
    expect(backend.starts, 1);
    expect(backend.network['socksProxy'], '127.0.0.1:9150');
    await _stop(route, engine);
  });

  test('241 health loss revokes every SDK command before fallback and quarantines the route', () async {
    final backend = _Sdk();
    final engine = await _engine(backend);
    final provider = _Provider();
    final route = OverlaySdkRouting(provider: provider);
    await _start(route, engine, TransportProfile.performance);
    await engine.reconnect();
    provider.healthy = false;
    final commandCount = backend.calls.length;
    await expectLater(engine.reconnect(), throwsStateError);
    expect(backend.calls.length, commandCount);
    expect(engine.configuredProxyTransport, isNull);
    expect(route.needsStop, isTrue);
    expect(provider.revoked, [PrivateTransport.veilid]);
    await expectLater(_start(route, engine, TransportProfile.performance), throwsStateError);
    provider.healthy = true;
    // A previous lease may not revive when the native provider recovers.
    await expectLater(engine.reconnect(), throwsStateError);
    await _stop(route, engine);
    await _start(route, engine, TransportProfile.performance);
    expect(engine.configuredProxyTransport, PrivateTransport.lokinet);
    expect(backend.starts, 2);
    await _stop(route, engine);
    await _start(route, engine, TransportProfile.performance, generation: 2);
    expect(engine.configuredProxyTransport, PrivateTransport.veilid);
    await _stop(route, engine);
  });

  test('241 a late native acquisition is revoked, never used after deadline', () async {
    final backend = _Sdk();
    final engine = await _engine(backend);
    final provider = _Provider()..delay = Completer<OverlaySmpLease?>();
    final route = OverlaySdkRouting(provider: provider,
        acquireTimeout: const Duration(milliseconds: 20));
    await _start(route, engine, TransportProfile.performance);
    expect(engine.configuredProxyTransport, PrivateTransport.lokinet);
    final late = provider.lease(provider.acquisitions.first);
    provider.delay!.complete(late);
    await Future<void>.delayed(Duration.zero);
    expect(late.live, isFalse);
    expect(provider.revoked, [PrivateTransport.veilid]);
    expect(backend.starts, 1);
    await _stop(route, engine);
  });

  test('241 profile or network invalidation during SDK readback cannot start a stale engine', () async {
    final backend = _Sdk()..readback = Completer<void>();
    final engine = await _engine(backend);
    final provider = _Provider();
    final route = OverlaySdkRouting(provider: provider);
    final pending = _start(route, engine, TransportProfile.performance);
    for (var i = 0; i < 50 && backend.reads < 2; i++) {
      await Future<void>.delayed(Duration.zero);
    }
    expect(backend.reads, 2);
    route.invalidate();
    backend.readback!.complete();
    await pending;
    expect(backend.starts, 0);
    expect(route.needsStop, isTrue);
    expect(engine.configuredProxyTransport, isNull);
    await _stop(route, engine);
    await _start(route, engine, TransportProfile.maximum, generation: 2);
    expect(engine.configuredProxyTransport, PrivateTransport.tor);
    expect(provider.revoked, [PrivateTransport.veilid]);
    await _stop(route, engine);
  });

  test('241 uncertain native overlay start requires a confirmed native stop', () async {
    final backend = _Sdk()..badStart = true;
    final engine = await _engine(backend);
    final provider = _Provider();
    final route = OverlaySdkRouting(provider: provider);
    await expectLater(_start(route, engine, TransportProfile.balanced),
        throwsA(isA<SxException>()));
    expect(engine.running, isFalse);
    expect(route.needsStop, isTrue);
    await expectLater(engine.configureProxy(9150), throwsStateError);
    backend.badStop = true;
    await expectLater(engine.stop(), throwsA(isA<SxException>()));
    expect(backend.stops, 1);
    await expectLater(engine.configureProxy(9150), throwsStateError);
    backend.badStop = false;
    await engine.stop();
    expect(backend.stops, 2);
    route.stopped();
    backend.badStart = false;
    await _start(route, engine, TransportProfile.balanced);
    expect(engine.configuredProxyTransport, PrivateTransport.tor);
    await _stop(route, engine);
  });
}
