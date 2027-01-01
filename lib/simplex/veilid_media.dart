import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';

import '../crypto/call_frame_encryption.dart';
import 'transport_policy.dart';

enum VeilidMediaKind { audio, videoChunk, control }

/// Opaque private route advertisement inside the authenticated SimpleX offer.
/// Native import/verification is still required; an arbitrary node ID,
/// public IP, or discovered endpoint is not a media route.
class VeilidMediaOffer {
  VeilidMediaOffer._(this._routeBlob, this._generation);
  final Uint8List _routeBlob, _generation;
  static const maxRouteBlob = 16384;
  Uint8List get routeBlob => Uint8List.fromList(_routeBlob);
  Uint8List get generation => Uint8List.fromList(_generation);

  static VeilidMediaOffer? validate({
    required TransportProfile profile,
    required VeilidReadiness readiness,
    required bool authenticated,
    required bool callAccepted,
    required Uint8List routeBlob,
    required Uint8List generation,
  }) {
    if (profile != TransportProfile.performance || !authenticated ||
        !callAccepted || !readiness.readyFor(TransportPurpose.media) ||
        routeBlob.isEmpty || routeBlob.length > maxRouteBlob ||
        routeBlob.every((b) => b == 0) || generation.length != 16 ||
        generation.every((b) => b == 0)) {
      return null;
    }
    return VeilidMediaOffer._(Uint8List.fromList(routeBlob),
        Uint8List.fromList(generation));
  }
}

/// One accepted call generation, isolated from the existing Tor/RTC key
/// domain. Uses the existing audited AES-GCM frame format and HKDF.
/// The native layer separately validates the expected private route; no NodeId target.
/// Not wired to the live call manager until public routing is verified.
class VeilidMediaCipher {
  VeilidMediaCipher._(this._key, this._callId, this._role);
  final SecretKey _key;
  final Uint8List _callId;
  final int _role;
  final Replay _replay = Replay(256);
  int _next = 0;
  bool _closed = false;
  static const maxDatagram = 1200;
  static const maxPayload = maxDatagram - 29 - 1;

  static Future<VeilidMediaCipher> create({
    required SecretKey callKey,
    required Uint8List callId,
    required Uint8List generation,
    required int role,
  }) async {
    if (callId.length != 8 || generation.length != 16 ||
        generation.every((b) => b == 0) || (role != 0 && role != 1)) {
      throw ArgumentError('invalid call generation');
    }
    final id = Uint8List.fromList(callId);
    final salt = Uint8List.fromList([...id, ...generation]);
    final key = await Hkdf(hmac: Hmac.sha256(), outputLength: 32).deriveKey(
      secretKey: callKey,
      nonce: salt,
      info: 'messenger-veilid-media-v1'.codeUnits,
    );
    return VeilidMediaCipher._(key, id, role);
  }

  Future<Uint8List> seal(VeilidMediaKind kind, Uint8List payload) async {
    if (_closed || payload.isEmpty || payload.length > maxPayload ||
        _next > 0xffffffff) {
      throw StateError('invalid or retired media generation');
    }
    // Allocate before awaiting the cipher. Never reuse a sequence even if
    // a packet is dropped or the session closes during encryption.
    final seq = _next++;
    final plain = Uint8List.fromList([kind.index, ...payload]);
    final packet = await sealFrame(_key, _callId, _role, seq, plain);
    if (_closed || packet.length > maxDatagram) {
      throw StateError('retired media packet');
    }
    return packet;
  }

  Future<({int sequence, VeilidMediaKind kind, Uint8List payload})?> open(
      Uint8List untrusted) async {
    if (_closed || untrusted.length > maxDatagram ||
        untrusted.length < 31) {
      return null;
    }
    try {
      final packet = Uint8List.fromList(untrusted);
      final result = await openFrame(_key, _callId, 1 - _role, packet);
      final plain = result.plain;
      // Do not advance replay state until GCM authentication and frame
      // validation succeed. Delayed/duplicated private route packets are bounded.
      if (_closed || plain.length < 2 ||
          plain.length > maxPayload + 1 ||
          plain[0] >= VeilidMediaKind.values.length ||
          !_replay.accept(result.seq)) {
        return null;
      }
      return (sequence: result.seq, kind: VeilidMediaKind.values[plain[0]],
          payload: Uint8List.fromList(plain.sublist(1)));
    } catch (_) {
      return null;
    }
  }

  void close() {
    _closed = true;
  }
}
