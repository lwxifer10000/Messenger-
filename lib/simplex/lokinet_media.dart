import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';

import '../crypto/call_frame_encryption.dart';
import 'transport_policy.dart';

enum LokinetMediaKind { audio, videoChunk, control }

/// A negotiated endpoint from the *authenticated* call signaling envelope.
/// Do not construct it from discovery or a generic incoming network packet.
class LokinetMediaOffer {
  LokinetMediaOffer._(this.peer, this.port, this._generation);
  final String peer;
  final int port;
  final Uint8List _generation;
  Uint8List get generation => Uint8List.fromList(_generation);

  static LokinetMediaOffer? validate({
    required TransportProfile profile,
    required LokinetReadiness readiness,
    required bool authenticated,
    required bool callAccepted,
    required String peer,
    required int port,
    required Uint8List generation,
  }) {
    // Exact stable C ABI canonical base32z identity format, not a short
    // service name, DNS host, public IP or user-configured address.
    if (profile != TransportProfile.balanced || !authenticated ||
        !callAccepted || !readiness.readyFor(TransportPurpose.media) ||
        peer.length != 57 ||
        !RegExp(r'^[ybndrfg8ejkmcpqxot1uwisza345h769]{51}[oy]\.loki$').hasMatch(peer) ||
        peer.startsWith(List.filled(52, 'y').join()) || port < 1 || port > 65535 ||
        generation.length != 16 || generation.every((b) => b == 0)) {
      return null;
    }
    return LokinetMediaOffer._(peer, port, Uint8List.fromList(generation));
  }
}

/// One accepted call generation, isolated from the existing Tor/RTC key
/// domain. Uses the existing audited AES-GCM frame format and HKDF.
/// The native layer separately authenticates the expected peer and port.
/// Not wired to the live call manager until public routing is verified.
class LokinetMediaCipher {
  LokinetMediaCipher._(this._key, this._callId, this._role);
  final SecretKey _key;
  final Uint8List _callId;
  final int _role;
  final Replay _replay = Replay(256);
  int _next = 0;
  bool _closed = false;
  static const maxDatagram = 1200;
  static const maxPayload = maxDatagram - 29 - 1;

  static Future<LokinetMediaCipher> create({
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
      info: 'messenger-lokinet-media-v1'.codeUnits,
    );
    return LokinetMediaCipher._(key, id, role);
  }

  Future<Uint8List> seal(LokinetMediaKind kind, Uint8List payload) async {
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

  Future<({int sequence, LokinetMediaKind kind, Uint8List payload})?> open(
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
      // validation succeed. Delayed/duplicated UDP packets are bounded.
      if (_closed || plain.length < 2 ||
          plain.length > maxPayload + 1 ||
          plain[0] >= LokinetMediaKind.values.length ||
          !_replay.accept(result.seq)) {
        return null;
      }
      return (sequence: result.seq, kind: LokinetMediaKind.values[plain[0]],
          payload: Uint8List.fromList(plain.sublist(1)));
    } catch (_) {
      return null;
    }
  }

  void close() {
    _closed = true;
  }
}
