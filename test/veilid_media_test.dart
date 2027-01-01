import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:ripplo/crypto/call_frame_encryption.dart';
import 'package:ripplo/simplex/lokinet_media.dart';
import 'package:ripplo/simplex/veilid_media.dart';
import 'package:ripplo/simplex/transport_policy.dart';

void main() {
  test('241 Veilid route offer is authenticated, bounded and Performance-only', () {
    final blob = Uint8List.fromList([1, 2, 3]);
    final gen = Uint8List.fromList(List.filled(16, 1));
    const ready = VeilidReadiness(nativeVerified: true,
        privateRouteVerified: true, peerVerified: true);
    VeilidMediaOffer? offer({
      TransportProfile profile = TransportProfile.performance,
      bool authenticated = true, bool accepted = true, Uint8List? route,
      VeilidReadiness readiness = ready,
    }) => VeilidMediaOffer.validate(
      profile: profile, readiness: readiness, authenticated: authenticated,
      callAccepted: accepted, routeBlob: route ?? blob, generation: gen,
    );
    expect(offer(profile: TransportProfile.maximum), isNull);
    expect(offer(profile: TransportProfile.balanced), isNull);
    expect(offer(authenticated: false), isNull);
    expect(offer(accepted: false), isNull);
    expect(offer(readiness: const VeilidReadiness()), isNull);
    expect(offer(route: Uint8List(0)), isNull);
    expect(offer(route: Uint8List(VeilidMediaOffer.maxRouteBlob + 1)), isNull);
    final valid = offer()!;
    blob[0] = 9;
    expect(valid.routeBlob, [1, 2, 3]);
    valid.routeBlob[0] = 8;
    expect(valid.routeBlob, [1, 2, 3]);
  });

  test('241 Veilid media AEAD is separate, bidirectional and replay safe', () async {
    final key = importCallKey(List.filled(32, 7));
    final call = Uint8List.fromList(List.filled(8, 8));
    final gen = Uint8List.fromList(List.filled(16, 9));
    Future<VeilidMediaCipher> create(int role, [Uint8List? generation]) =>
      VeilidMediaCipher.create(callKey: key, callId: call,
          generation: generation ?? gen, role: role);
    final a = await create(0), b = await create(1);
    final p = await a.seal(VeilidMediaKind.audio, Uint8List.fromList([1, 2, 3]));
    final q = await a.seal(VeilidMediaKind.videoChunk, Uint8List.fromList([4, 5, 6]));
    // Reordering UDP frames is allowed; duplicates are rejected.
    expect((await b.open(q))!.kind, VeilidMediaKind.videoChunk);
    expect((await b.open(p))!.payload, [1, 2, 3]);
    expect(await b.open(p), isNull);
    expect(await a.open(q), isNull);
    final back = await b.seal(VeilidMediaKind.control, Uint8List.fromList([7]));
    expect((await a.open(back))!.payload, [7]);
    final next = await a.seal(VeilidMediaKind.audio, Uint8List.fromList([8]));
    final tampered = Uint8List.fromList(next);
    tampered[next.length - 1] ^= 1;
    expect(await b.open(tampered), isNull);
    expect((await b.open(next))!.payload, [8]);
    final fresh = await create(1, Uint8List.fromList(List.filled(16, 10)));
    expect(await fresh.open(p), isNull);
    // Original Tor/RTC key must not open the derived-domain media packet.
    await expectLater(openFrame(key, call, 0, p), throwsA(anything));
    final lokinet = await LokinetMediaCipher.create(callKey: key,
        callId: call, generation: gen, role: 1);
    expect(await lokinet.open(p), isNull);
    final max = await a.seal(VeilidMediaKind.videoChunk,
        Uint8List(VeilidMediaCipher.maxPayload));
    expect(max.length, VeilidMediaCipher.maxDatagram);
    await expectLater(a.seal(VeilidMediaKind.videoChunk,
        Uint8List(VeilidMediaCipher.maxPayload + 1)), throwsStateError);
    b.close();
    expect(await b.open(max), isNull);
    a.close();
    await expectLater(a.seal(VeilidMediaKind.audio, Uint8List(1)), throwsStateError);
  });
}
