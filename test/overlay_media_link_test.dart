import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:ripplo/crypto/call_frame_encryption.dart';
import 'package:ripplo/simplex/overlay_media_link.dart';
import 'package:ripplo/simplex/transport_policy.dart';

class _Wire implements OverlayMediaDatagrams {
  _Wire(this.transport);
  @override
  final PrivateTransport transport;
  final input = StreamController<Uint8List>();
  final output = <Uint8List>[];
  int revoked = 0;
  bool healthy = true;
  Future<bool> Function(Uint8List)? hook;
  @override
  bool get live => healthy && revoked == 0;
  @override
  Stream<Uint8List> get packets => input.stream;
  @override
  Future<bool> send(Uint8List data) async {
    if (!live) return false;
    output.add(Uint8List.fromList(data));
    return hook == null ? true : await hook!(data);
  }
  @override
  void revoke() { revoked++; }
  void deliver(Iterable<Uint8List> packets) {
    for (final p in packets) { input.add(Uint8List.fromList(p)); }
  }
}

class _PacedWire extends _Wire implements VideoAdmission {
  _PacedWire(super.transport);
  int attempts = 0;
  bool blocked = true;
  @override
  int tryVideo(Uint8List datagram) {
    attempts++;
    if (!live) return -1;
    if (blocked) return 0;
    output.add(Uint8List.fromList(datagram));
    return 1;
  }
}

const _lokinet = LokinetReadiness(nativeVerified: true, exitVerified: false, peerVerified: true);
const _veilid = VeilidReadiness(nativeVerified: true, privateRouteVerified: true, peerVerified: true);
typedef _Frame = ({OverlayMediaPacketKind kind, Uint8List payload});
final _key = importCallKey(List.filled(32, 7));
final _id = Uint8List.fromList(List.filled(8, 8));

Future<OverlayMediaLink?> _link(_Wire wire, int role, List<_Frame> frames,
    {TransportProfile profile = TransportProfile.performance,
    bool accepted = true, bool authenticated = true,
    LokinetReadiness lokinet = _lokinet, VeilidReadiness veilid = _veilid,
    int generation = 9, bool Function()? current, void Function()? lost,
    int Function()? now}) => OverlayMediaLink.create(
      wire: wire, role: role, profile: profile, authenticated: authenticated,
      accepted: accepted, lokinet: lokinet, veilid: veilid,
      callKey: _key, callId: _id, generation: Uint8List.fromList(List.filled(16, generation)),
      current: current ?? () => true,
      packet: (kind, payload) => frames.add((kind: kind, payload: payload)),
      lost: lost ?? () {}, nowMs: now);

Future<void> _until(bool Function() condition) async {
  for (var i = 0; i < 200 && !condition(); i++) {
    await Future<void>.delayed(const Duration(milliseconds: 5));
  }
  expect(condition(), true);
}

Uint8List _bytes(int length) =>
    Uint8List.fromList(List.generate(length, (i) => (i * 17 + 13) & 255));

void main() {
  for (final transport in [PrivateTransport.veilid, PrivateTransport.lokinet]) {
    test('241 $transport media fragments exact audio and video across reordered datagrams', () async {
      final aw = _Wire(transport), bw = _Wire(transport);
      final receivedA = <_Frame>[], receivedB = <_Frame>[];
      final a = (await _link(aw, 0, receivedA))!, b = (await _link(bw, 1, receivedB))!;
      addTearDown(() { a.close(); b.close(); });
      final video = _bytes(60030), audio = _bytes(4096);
      expect(await a.send(OverlayMediaPacketKind.video, video), true);
      expect(await a.send(OverlayMediaPacketKind.audio, audio), true);
      expect(aw.output.length, greaterThan(50));
      expect(aw.output.every((p) => p.length <= 1200), true);
      // A damaged packet cannot poison the exact valid copy. No duplicates.
      final bad = Uint8List.fromList(aw.output.last);
      bad[50] ^= 1;
      bw.deliver([bad, ...aw.output.reversed, ...aw.output.take(4)]);
      await _until(() => receivedB.length == 2);
      expect(receivedB.singleWhere((f) => f.kind == OverlayMediaPacketKind.video).payload, video);
      expect(receivedB.singleWhere((f) => f.kind == OverlayMediaPacketKind.audio).payload, audio);
      expect(await b.send(OverlayMediaPacketKind.control, _bytes(17)), true);
      aw.deliver(bw.output);
      await _until(() => receivedA.length == 1);
      expect(receivedA.single.payload, _bytes(17));
      expect(await a.send(OverlayMediaPacketKind.video, Uint8List(60031)), false);
      expect(await a.send(OverlayMediaPacketKind.audio, Uint8List(0)), false);
    });
  }

  test('241 overlay media profile and native peer gates never authorize direct or unaccepted calls', () async {
    final cases = [
      (PrivateTransport.veilid, TransportProfile.balanced, true, true, _veilid),
      (PrivateTransport.veilid, TransportProfile.maximum, true, true, _veilid),
      (PrivateTransport.lokinet, TransportProfile.maximum, true, true, _veilid),
      (PrivateTransport.direct, TransportProfile.performance, true, true, _veilid),
      (PrivateTransport.tor, TransportProfile.performance, true, true, _veilid),
      (PrivateTransport.veilid, TransportProfile.performance, false, true, _veilid),
      (PrivateTransport.veilid, TransportProfile.performance, true, false, _veilid),
      (PrivateTransport.veilid, TransportProfile.performance, true, true, const VeilidReadiness()),
    ];
    for (final (transport, profile, accepted, auth, readiness) in cases) {
      final wire = _Wire(transport);
      expect(await _link(wire, 0, [], profile: profile, accepted: accepted,
          authenticated: auth, veilid: readiness), isNull);
      expect(wire.revoked, 1);
      expect(wire.output, isEmpty);
    }
    final balanced = _Wire(PrivateTransport.lokinet);
    final b = await _link(balanced, 0, [], profile: TransportProfile.balanced);
    expect(b, isNotNull);
    b!.close();
  });

  test('241 old generations and cross-overlay ciphertext are rejected', () async {
    final aw = _Wire(PrivateTransport.veilid), bw = _Wire(PrivateTransport.lokinet);
    final cw = _Wire(PrivateTransport.veilid), dw = _Wire(PrivateTransport.veilid);
    final receivedB = <_Frame>[], receivedC = <_Frame>[], receivedD = <_Frame>[];
    final a = (await _link(aw, 0, []))!, b = (await _link(bw, 1, receivedB))!;
    final c = (await _link(cw, 1, receivedC, generation: 10))!;
    final d = (await _link(dw, 1, receivedD))!;
    addTearDown(() { a.close(); b.close(); c.close(); d.close(); });
    expect(await a.send(OverlayMediaPacketKind.audio, _bytes(80)), true);
    for (final wire in [bw, cw, dw]) { wire.deliver(aw.output); }
    await _until(() => receivedD.length == 1);
    expect(receivedB, isEmpty);
    expect(receivedC, isEmpty);
  });

  test('241 generation loss closes native wire once and drops late sends', () async {
    final wire = _Wire(PrivateTransport.veilid);
    var valid = true, losses = 0;
    final link = (await _link(wire, 0, [], current: () => valid, lost: () => losses++))!;
    final delayed = Completer<bool>();
    wire.hook = (_) => delayed.future;
    final pending = link.send(OverlayMediaPacketKind.video, _bytes(2400));
    await _until(() => wire.output.isNotEmpty);
    valid = false;
    expect(link.live, false);
    delayed.complete(true);
    expect(await pending, false);
    expect(wire.output.length, 1);
    expect(wire.revoked, 1);
    expect(losses, 1);
    valid = true;
    expect(await link.send(OverlayMediaPacketKind.audio, _bytes(80)), false);
    link.close();
    expect(wire.revoked, 1);
  });

  test('241 video backpressure does not occupy audio slot or queue another video', () async {
    final wire = _Wire(PrivateTransport.lokinet);
    final link = (await _link(wire, 0, []))!;
    addTearDown(link.close);
    final delayed = Completer<bool>();
    var writes = 0;
    wire.hook = (_) async { return ++writes == 1 ? await delayed.future : true; };
    final video = link.send(OverlayMediaPacketKind.video, _bytes(2000));
    await _until(() => writes == 1);
    expect(await link.send(OverlayMediaPacketKind.video, _bytes(1000)), false);
    expect(await link.send(OverlayMediaPacketKind.audio, _bytes(80)), true);
    delayed.complete(true);
    expect(await video, true);
    expect(writes, 3);
  });

  for (final route in [PrivateTransport.veilid, PrivateTransport.lokinet]) {
    test('241 $route video resumes once while audio and control pass', () async {
      final wire = _PacedWire(route);
      final link = (await _link(wire, 0, []))!;
      addTearDown(link.close);
      final pending = link.send(OverlayMediaPacketKind.video, _bytes(60030));
      await _until(() => wire.attempts > 0);
      expect(await link.send(OverlayMediaPacketKind.audio, _bytes(80)), true);
      expect(await link.send(OverlayMediaPacketKind.control, _bytes(18)), true);
      expect(wire.output, hasLength(2));
      wire.blocked = false;
      expect(await pending, true);
      expect(wire.output, hasLength(54));
    });
    test('241 $route persistent video congestion leaves voice usable', () async {
      final wire = _PacedWire(route);
      final link = (await _link(wire, 0, []))!;
      addTearDown(link.close);
      expect(await link.send(OverlayMediaPacketKind.video, _bytes(2400)), false);
      expect(wire.output, isEmpty);
      expect(await link.send(OverlayMediaPacketKind.audio, _bytes(80)), true);
      expect(wire.output, hasLength(1));
    });
    test('241 $route waiting video stops on revocation', () async {
      final wire = _PacedWire(route);
      final link = (await _link(wire, 0, []))!;
      final pending = link.send(OverlayMediaPacketKind.video, _bytes(2400));
      await _until(() => wire.attempts > 0);
      link.close();
      final attempts = wire.attempts;
      wire.blocked = false;
      expect(await pending, false);
      expect(wire.attempts, attempts);
      expect(wire.output, isEmpty);
    });
  }
}
