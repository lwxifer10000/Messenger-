import 'dart:async';
import 'dart:math';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';

import 'overlay_media_link.dart';
import 'transport_policy.dart';

/// One provisional private media route. Both peers must demonstrate possession
/// of the accepted call key and round-trip datagrams before any media is sent.
/// Keep Tor warm outside this class: it never opens or changes another route.
class OverlayCallMedia {
  OverlayCallMedia._(this._current, this._packet, this._changed,
      this._lost, this._freshMs, this._startupMs);

  static const _challenge = 0xa1, _response = 0xa2, _feedback = 0xa3;
  static const _nonceLen = 16;
  final bool Function() _current;
  final void Function(OverlayMediaPacketKind, Uint8List) _packet;
  final void Function(bool) _changed;
  final void Function() _lost;
  final int _freshMs, _startupMs;
  final _clock = Stopwatch()..start();
  final _random = Random.secure();
  OverlayMediaLink? _link;
  Timer? _timer;
  Uint8List? _pending, _reply;
  bool _closed = false, _ticking = false, _published = false, _everReady = false;
  int? _roundTripMs;
  int _sentAt = -1;
  bool _ambiguous = false;
  int _sampleAt = -1;
  int? get roundTripMs => ready && _fresh(_sampleAt) ? _roundTripMs : null;
  int _ackAt = -1, _peerAt = -1, _remoteReadyAt = -1;

  /// Native binding has already matched the private endpoint. This confirms
  /// it independently using the same generation-scoped AEAD as media frames.
  static Future<OverlayCallMedia?> start({
    required OverlayMediaDatagrams wire,
    required TransportProfile profile,
    required SecretKey callKey,
    required Uint8List callId,
    required Uint8List generation,
    required int role,
    required bool Function() current,
    required void Function(OverlayMediaPacketKind, Uint8List) packet,
    required void Function(bool) changed,
    required void Function() lost,
    Duration interval = const Duration(milliseconds: 450),
    Duration freshness = const Duration(seconds: 4),
    Duration startup = const Duration(seconds: 14),
  }) async {
    final session = OverlayCallMedia._(current, packet, changed, lost,
        freshness.inMilliseconds, startup.inMilliseconds);
    // These are native *binding* evidence only. They are never published as
    // call readiness; encrypted challenges below must still succeed.
    final link = await OverlayMediaLink.create(wire: wire, profile: profile,
      authenticated: true, accepted: true,
      lokinet: LokinetReadiness(nativeVerified: wire.transport == PrivateTransport.lokinet,
          exitVerified: false, peerVerified: wire.transport == PrivateTransport.lokinet),
      veilid: VeilidReadiness(nativeVerified: wire.transport == PrivateTransport.veilid,
          privateRouteVerified: wire.transport == PrivateTransport.veilid,
          peerVerified: wire.transport == PrivateTransport.veilid),
      callKey: callKey, callId: callId, generation: generation, role: role,
      current: () => session._valid,
      packet: session._receive, lost: session._fail);
    if (link == null || !session._valid) {
      link?.close(); session.close(); return null;
    }
    session._link = link;
    session._timer = Timer.periodic(interval, (_) => unawaited(session._tick()));
    unawaited(session._tick());
    return session;
  }

  bool get _valid {
    if (_closed) return false;
    try { return _current(); } catch (_) { return false; }
  }
  bool _fresh(int at) => at >= 0 && _clock.elapsedMilliseconds - at < _freshMs;
  bool get _localProof => _fresh(_ackAt) && _fresh(_peerAt);
  bool get canReceive => _valid && _link?.live == true && _localProof;
  bool get ready => canReceive && _fresh(_remoteReadyAt);
  PrivateTransport? get transport => ready ? _link?.transport : null;
  bool get retired => _closed;

  bool _same(Uint8List? a, Uint8List b) {
    if (a == null || a.length != b.length) return false;
    var diff = 0;
    for (var i = 0; i < a.length; i++) { diff |= a[i] ^ b[i]; }
    return diff == 0;
  }
  Uint8List _newNonce() => Uint8List.fromList(List.generate(_nonceLen, (_) => _random.nextInt(256)));
  Uint8List _control(int tag, Uint8List nonce) =>
      Uint8List.fromList([tag, _localProof ? 1 : 0, ...nonce]);

  void _report() {
    final value = ready;
    if (value) _everReady = true;
    if (value == _published) return;
    _published = value;
    try { _changed(value); } catch (_) {}
  }

  // Reply without waiting for the next periodic challenge. Responses
  // never elicit responses and the existing control mailbox stays bounded.
  bool _replying = false;
  Future<void> _flushReply() async {
    final reply = _reply;
    if (!_valid || reply == null || _replying) return;
    _replying = true;
    try {
      if (await _link!.send(OverlayMediaPacketKind.control, _control(_response, reply)) &&
          _valid) {
        _peerAt = _clock.elapsedMilliseconds;
        if (identical(reply, _reply)) _reply = null;
        _report();
      }
    } catch (_) { _fail(); } finally { _replying = false; }
  }

  Future<void> _tick() async {
    if (_ticking || _closed) return;
    if (!_valid || _link?.live != true) { _fail(); return; }
    _report();
    final now = _clock.elapsedMilliseconds;
    if ((!_everReady && now >= _startupMs) ||
        (_everReady && (!_fresh(_ackAt) || !_fresh(_peerAt) || !_fresh(_remoteReadyAt)))) {
      _fail(); return;
    }
    _ticking = true;
    try {
      await _flushReply();
      if (!_valid || _replying) return;
      final nonce = _pending ??= _newNonce();
      if (_sentAt >= 0) _ambiguous = true;
      _sentAt = _clock.elapsedMilliseconds;
      await _link!.send(OverlayMediaPacketKind.control, _control(_challenge, nonce));
      _report();
    } catch (_) { _fail(); } finally { _ticking = false; }
  }

  void _receive(OverlayMediaPacketKind kind, Uint8List data) {
    if (!_valid || data.isEmpty) return;
    if (kind != OverlayMediaPacketKind.control) {
      if (canReceive) _packet(kind, data);
      return;
    }
    if (data.first == _feedback) {
      if (canReceive && data.length == 19) {
        _packet(kind, Uint8List.sublistView(data, 1));
      }
      return;
    }
    if (data.length != 2 + _nonceLen || data[1] > 1) return;
    final nonce = Uint8List.fromList(data.sublist(2));
    final now = _clock.elapsedMilliseconds;
    if (data.first == _challenge) {
      // Bounded single reply slot. Retransmissions use a fresh outer AEAD
      // sequence but the same challenge, so cannot prove a new local nonce.
      _reply = nonce;
      unawaited(_flushReply());
      if (data[1] == 1) _remoteReadyAt = now;
    } else if (data.first == _response && _same(_pending, nonce)) {
      if (!_ambiguous && _sentAt >= 0) {
        final sample = max(1, now - _sentAt);
        if (!_fresh(_sampleAt)) _roundTripMs = null;
        _sampleAt = now;
        _roundTripMs = _roundTripMs == null ? sample : (3 * _roundTripMs! + sample + 2) ~/ 4;
      }
      _sentAt = -1;
      _ambiguous = false;
      _pending = null;
      _ackAt = now;
      if (data[1] == 1) _remoteReadyAt = now;
    } else { return; }
    _report();
  }

  /// Existing inner encrypted media frames. Call feedback is separately
  /// framed and cannot be interpreted as a challenge/control transition.
  Future<bool> send(OverlayMediaPacketKind kind, Uint8List data) async {
    if (!ready) return false;
    final payload = kind == OverlayMediaPacketKind.control
        ? Uint8List.fromList([_feedback, ...data]) : data;
    if (kind == OverlayMediaPacketKind.control && data.length != 18) return false;
    try { return await _link!.send(kind, payload) && ready; }
    catch (_) { _fail(); return false; }
  }

  void _fail() {
    if (_closed) return;
    close();
    try { _lost(); } catch (_) {}
  }
  void close() {
    if (_closed) return;
    _closed = true;
    _timer?.cancel(); _timer = null;
    _link?.close(); _link = null;
    _pending = _reply = null;
    if (_published) {
      _published = false;
      try { _changed(false); } catch (_) {}
    }
  }
}
