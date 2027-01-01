import 'dart:async';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ripplo/simplex/overlay_call_media.dart';
import 'package:ripplo/simplex/overlay_media_link.dart';
import 'package:ripplo/simplex/transport_policy.dart';

class PeerWire implements OverlayMediaDatagrams {
  PeerWire(this.transport);
  @override final PrivateTransport transport;
  @override bool live = true;
  bool blackhole = false;
  PeerWire? peer;
  final incoming = StreamController<Uint8List>.broadcast(sync: true);
  int sent = 0;
  @override Stream<Uint8List> get packets => incoming.stream;
  @override Future<bool> send(Uint8List datagram) async {
    if (!live || datagram.length > 1200) return false;
    sent++;
    final other = peer;
    if (!blackhole && other != null && other.live) {
      other.incoming.add(Uint8List.fromList(datagram));
    }
    return true; // local enqueue is deliberately not delivery evidence
  }
  @override void revoke() {
    if (!live) return;
    live = false;
    unawaited(incoming.close());
  }
}

Future<void> until(bool Function() check, {int ms = 6000}) async {
  final watch = Stopwatch()..start();
  while (!check() && watch.elapsedMilliseconds < ms) {
    await Future<void>.delayed(const Duration(milliseconds: 25));
  }
  expect(check(), true, reason: 'bounded condition was not reached');
}

final callId = Uint8List.fromList(List.generate(8, (i) => i + 1));
final generation = Uint8List.fromList(List.generate(16, (i) => i + 1));
final key = SecretKey(List.filled(32, 7));

Future<OverlayCallMedia?> start(PeerWire wire, int role, {
  SecretKey? callKey, Uint8List? epoch, bool Function()? current,
  void Function(OverlayMediaPacketKind, Uint8List)? packet,
  void Function(bool)? changed, Duration startup = const Duration(seconds: 4),
}) => OverlayCallMedia.start(wire: wire,
    profile: TransportProfile.performance, callKey: callKey ?? key,
    callId: callId, generation: epoch ?? generation, role: role,
    current: current ?? () => true, packet: packet ?? (_, _) {},
    changed: changed ?? (_) {}, lost: () {},
    interval: const Duration(milliseconds: 45),
    freshness: const Duration(milliseconds: 1400), startup: startup);

void main() {
  for (final route in [PrivateTransport.veilid, PrivateTransport.lokinet]) {
    test('${route.name}: mutual proof gates audio, video, feedback and failover', () async {
      final a = PeerWire(route), b = PeerWire(route);
      a.peer = b; b.peer = a;
      addTearDown(a.revoke); addTearDown(b.revoke);
      final received = <(OverlayMediaPacketKind, Uint8List)>[];
      final changes = <bool>[];
      final left = (await start(a, 0, changed: changes.add))!;
      addTearDown(left.close);
      expect(left.roundTripMs, isNull);
      expect(left.ready, false);
      expect(await left.send(OverlayMediaPacketKind.audio, Uint8List(80)), false);
      final right = (await start(b, 1, packet: (kind, data) => received.add((kind, data))))!;
      addTearDown(right.close);
      await until(() => left.ready && right.ready);
      await until(() => left.roundTripMs != null && right.roundTripMs != null);
      expect(left.roundTripMs, greaterThan(0));
      expect(left.transport, route); expect(right.transport, route);
      final audio = Uint8List.fromList(List.generate(80, (i) => i));
      final video = Uint8List.fromList(List.generate(5030, (i) => i % 251));
      final feedback = Uint8List.fromList(List.generate(18, (i) => i));
      expect(await left.send(OverlayMediaPacketKind.audio, audio), true);
      expect(await left.send(OverlayMediaPacketKind.video, video), true);
      // A heartbeat can temporarily occupy the control slot. No unbounded queue.
      var confirmed = false;
      for (var i = 0; i < 10 && !confirmed; i++) {
        confirmed = await left.send(OverlayMediaPacketKind.control, feedback);
        if (!confirmed) await Future<void>.delayed(const Duration(milliseconds: 25));
      }
      expect(confirmed, true);
      await until(() => received.length == 3);
      expect(received.singleWhere((p) => p.$1 == OverlayMediaPacketKind.audio).$2, audio);
      expect(received.singleWhere((p) => p.$1 == OverlayMediaPacketKind.video).$2, video);
      expect(received.singleWhere((p) => p.$1 == OverlayMediaPacketKind.control).$2, feedback);
      // Simulated asymmetric loss: native enqueue continues to report true.
      a.blackhole = true;
      await until(() => left.retired && right.retired);
      expect(left.transport, isNull); expect(right.transport, isNull);
      expect(await left.send(OverlayMediaPacketKind.audio, audio), false);
      expect(changes, [true, false]);
    });
  }
  for (final wrongEpoch in [false, true]) {
    test('wrong ${wrongEpoch ? 'generation' : 'key'} never activates native binding', () async {
      final a = PeerWire(PrivateTransport.veilid), b = PeerWire(PrivateTransport.veilid);
      a.peer = b; b.peer = a;
      addTearDown(a.revoke); addTearDown(b.revoke);
      final states = <bool>[];
      const startup = Duration(milliseconds: 900);
      final left = (await start(a, 0, changed: states.add, startup: startup))!;
      addTearDown(left.close);
      final right = (await start(b, 1,
          callKey: wrongEpoch ? key : SecretKey(List.filled(32, 8)),
          epoch: wrongEpoch ? Uint8List.fromList(List.filled(16, 9)) : generation,
          startup: startup))!;
      addTearDown(right.close);
      await until(() => left.retired && right.retired);
      expect(a.sent, greaterThan(0)); expect(b.sent, greaterThan(0));
      expect(states, isEmpty);
      expect(left.ready, false); expect(right.ready, false);
    });
  }
  test('network generation revocation immediately forbids media', () async {
    final a = PeerWire(PrivateTransport.lokinet), b = PeerWire(PrivateTransport.lokinet);
    a.peer = b; b.peer = a;
    addTearDown(a.revoke); addTearDown(b.revoke);
    var current = true;
    final left = (await start(a, 0, current: () => current))!;
    final right = (await start(b, 1))!;
    addTearDown(left.close); addTearDown(right.close);
    await until(() => left.ready && right.ready);
    current = false;
    expect(await left.send(OverlayMediaPacketKind.audio, Uint8List(80)), false);
    await until(() => left.retired);
    expect(a.live, false);
  });
}
