import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:ripplo/crypto/call_frame_encryption.dart';
import 'package:ripplo/simplex/lokinet_media.dart';
import 'package:ripplo/simplex/transport_policy.dart';

void main() {
  test('241 native media offer requires accepted authenticated non-Maximum peer', () {
    final peer = 'b${List.filled(51, 'y').join()}.loki';
    final generation = Uint8List.fromList(List.filled(16, 1));
    const readiness = LokinetReadiness(
      nativeVerified: true, peerVerified: true, exitVerified: false,
    );
    LokinetMediaOffer? offer({
      TransportProfile profile = TransportProfile.balanced,
      bool authenticated = true, bool accepted = true, String? address,
      int port = 24001,
    }) => LokinetMediaOffer.validate(
      profile: profile, readiness: readiness, authenticated: authenticated,
      callAccepted: accepted, peer: address ?? peer, port: port,
      generation: generation,
    );
    expect(offer(), isNotNull);
    expect(offer(profile: TransportProfile.maximum), isNull);
    expect(offer(profile: TransportProfile.performance), isNotNull);
    expect(offer(authenticated: false), isNull);
    expect(offer(accepted: false), isNull);
    expect(offer(address: 'exit.loki'), isNull);
    expect(offer(address: '${List.filled(52, 'y').join()}.loki'), isNull);
    expect(offer(port: 0), isNull);
    final acceptedOffer = offer()!;
    final copy = acceptedOffer.generation;
    copy[0] = 9;
    expect(acceptedOffer.generation[0], 1);
  });

  test('241 Lokinet media AEAD is separate, bidirectional and replay safe', () async {
    final key = importCallKey(List.filled(32, 7));
    final call = Uint8List.fromList(List.filled(8, 8));
    final gen = Uint8List.fromList(List.filled(16, 9));
    Future<LokinetMediaCipher> create(int role, [Uint8List? generation]) =>
      LokinetMediaCipher.create(callKey: key, callId: call,
          generation: generation ?? gen, role: role);
    final a = await create(0), b = await create(1);
    final p = await a.seal(LokinetMediaKind.audio, Uint8List.fromList([1, 2, 3]));
    final q = await a.seal(LokinetMediaKind.videoChunk, Uint8List.fromList([4, 5, 6]));
    // Reordering UDP frames is allowed; duplicates are rejected.
    expect((await b.open(q))!.kind, LokinetMediaKind.videoChunk);
    expect((await b.open(p))!.payload, [1, 2, 3]);
    expect(await b.open(p), isNull);
    expect(await a.open(q), isNull);
    final back = await b.seal(LokinetMediaKind.control, Uint8List.fromList([7]));
    expect((await a.open(back))!.payload, [7]);
    final next = await a.seal(LokinetMediaKind.audio, Uint8List.fromList([8]));
    final tampered = Uint8List.fromList(next);
    tampered[next.length - 1] ^= 1;
    expect(await b.open(tampered), isNull);
    expect((await b.open(next))!.payload, [8]);
    final fresh = await create(1, Uint8List.fromList(List.filled(16, 10)));
    expect(await fresh.open(p), isNull);
    // Original Tor/RTC key must not open the derived-domain media packet.
    await expectLater(openFrame(key, call, 0, p), throwsA(anything));
    final max = await a.seal(LokinetMediaKind.videoChunk,
        Uint8List(LokinetMediaCipher.maxPayload));
    expect(max.length, LokinetMediaCipher.maxDatagram);
    await expectLater(a.seal(LokinetMediaKind.videoChunk,
        Uint8List(LokinetMediaCipher.maxPayload + 1)), throwsStateError);
    b.close();
    expect(await b.open(max), isNull);
    a.close();
    await expectLater(a.seal(LokinetMediaKind.audio, Uint8List(1)), throwsStateError);
  });
}
