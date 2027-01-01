import 'dart:async';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';

import 'lokinet_media.dart';
import 'transport_policy.dart';
import 'veilid_media.dart';

enum OverlayMediaPacketKind { audio, video, control }

/// A single, native-verified private peer route, not a socket factory.
/// Only packets received on the exact authenticated remote route/port may
/// appear in [packets]. revoke must immediately stop native receive and send.
/// No direct Internet or generic fallback is allowed here.
abstract interface class OverlayMediaDatagrams {
  PrivateTransport get transport;
  bool get live;
  Stream<Uint8List> get packets;
  Future<bool> send(Uint8List datagram);
  void revoke();
}

/// Synchronous admission for a sealed video fragment. A busy result means
/// the datagram was never queued, so it is safe to try the same bytes again.
abstract interface class VideoAdmission {
  int tryVideo(Uint8List datagram); // 1 accepted, 0 busy, negative retired
}

typedef _Opened = ({OverlayMediaPacketKind kind, Uint8List payload});
typedef _Open = Future<_Opened?> Function(Uint8List);
typedef _Seal = Future<Uint8List> Function(OverlayMediaPacketKind, Uint8List);

/// A bounded media datagram adapter for the existing encrypted call frames.
/// It is not a call-negotiation protocol or evidence of native peer readiness.
/// The call owner supplies only authenticated, accepted, generation-scoped
/// peer leases. Existing Tor call handling is unchanged until such a provider
/// and mixed-profile negotiation are verified.
class OverlayMediaLink {
  OverlayMediaLink._(this._wire, this._current, this._seal, this._open,
      this._closeCipher, this._packet, this._lost, this._frames);

  static const maxDatagram = 1200;
  static const _header = 8; // version, frame ID, total size, fragment index
  static const _fragment = 1170 - _header; // <= cipher maxPayload
  static const _version = 1;
  static const _limits = [4096, 60030, 256];
  static const _ages = [300, 1500, 1000];
  static const _inflight = [8, 3, 8];

  final OverlayMediaDatagrams _wire;
  final bool Function() _current;
  final _Seal _seal;
  final _Open _open;
  final void Function() _closeCipher;
  final void Function(OverlayMediaPacketKind, Uint8List) _packet;
  final void Function() _lost;
  final _Reassembly _frames;
  final _busy = [false, false, false];
  final _sequence = [0, 0, 0];
  bool _closed = false;
  int _receiving = 0;
  StreamSubscription<Uint8List>? _incoming;

  PrivateTransport get transport => _wire.transport;

  /// Do not activate from a preferred profile, discovery or self-reported
  /// peer capability. Native verification and accepted authenticated call
  /// signaling must already have happened.
  static Future<OverlayMediaLink?> create({
    required OverlayMediaDatagrams wire,
    required TransportProfile profile,
    required bool authenticated,
    required bool accepted,
    required LokinetReadiness lokinet,
    required VeilidReadiness veilid,
    required SecretKey callKey,
    required Uint8List callId,
    required Uint8List generation,
    required int role,
    required bool Function() current,
    required void Function(OverlayMediaPacketKind, Uint8List) packet,
    required void Function() lost,
    int Function()? nowMs,
  }) async {
    void Function()? closeCipher;
    OverlayMediaLink? candidate;
    var published = false;
    try {
      final transport = wire.transport;
      bool valid() => current() && wire.live && wire.transport == transport;
      final allowed = authenticated && accepted &&
          OnlineTransportPolicy(profile).preference(TransportPurpose.media).contains(transport) &&
          (switch (transport) {
            PrivateTransport.lokinet => lokinet.readyFor(TransportPurpose.media),
            PrivateTransport.veilid => veilid.readyFor(TransportPurpose.media),
            _ => false,
          });
      if (!allowed || !valid()) return null;
      final _Seal seal;
      final _Open open;
      final void Function() retireCipher;
      if (transport == PrivateTransport.veilid) {
        final cipher = await VeilidMediaCipher.create(callKey: callKey,
            callId: callId, generation: generation, role: role);
        retireCipher = cipher.close;
        closeCipher = retireCipher;
        seal = (kind, data) => cipher.seal(VeilidMediaKind.values[kind.index], data);
        open = (data) async {
          final result = await cipher.open(data);
          return result == null ? null : (
            kind: OverlayMediaPacketKind.values[result.kind.index], payload: result.payload);
        };
      } else {
        final cipher = await LokinetMediaCipher.create(callKey: callKey,
            callId: callId, generation: generation, role: role);
        retireCipher = cipher.close;
        closeCipher = retireCipher;
        seal = (kind, data) => cipher.seal(LokinetMediaKind.values[kind.index], data);
        open = (data) async {
          final result = await cipher.open(data);
          return result == null ? null : (
            kind: OverlayMediaPacketKind.values[result.kind.index], payload: result.payload);
        };
      }
      if (!valid()) return null;
      final clock = Stopwatch()..start();
      final active = OverlayMediaLink._(wire, valid, seal, open,
          retireCipher, packet, lost, _Reassembly(nowMs ?? () => clock.elapsedMilliseconds));
      candidate = active;
      final subscription = wire.packets.listen(active._receive,
          onError: (Object _) => active._fail(), onDone: active._fail);
      if (active._closed) {
        unawaited(subscription.cancel().catchError((Object _) {}));
        return null;
      }
      active._incoming = subscription;
      if (!active.live) {
        active.close();
        return null;
      }
      published = true;
      return active;
    } catch (_) {
      return null;
    } finally {
      if (!published) {
        if (candidate != null) {
          candidate.close();
        } else {
          closeCipher?.call();
          try { wire.revoke(); } catch (_) {}
        }
      }
    }
  }

  bool get live {
    if (_closed) return false;
    try {
      if (_current()) return true;
    } catch (_) {}
    _fail();
    return false;
  }

  /// No retry queue or cross-generation retransmission. Audio, video and
  /// control each have one slot, so a video send cannot occupy the audio
  /// slot. Native backpressure is reported as a drop, not buffered forever.
  Future<bool> send(OverlayMediaPacketKind kind, Uint8List frame) async {
    final k = kind.index;
    if (!live || _busy[k] || frame.isEmpty || frame.length > _limits[k] ||
        _sequence[k] > 0xffffffff) {
      return false;
    }
    _busy[k] = true;
    final id = _sequence[k]++;
    final copy = Uint8List.fromList(frame);
    final clock = Stopwatch()..start();
    final videoWait = Stopwatch();
    try {
      for (int offset = 0, index = 0; offset < copy.length; offset += _fragment, index++) {
        if (!live || clock.elapsedMilliseconds >= _ages[k]) return false;
        final size = (copy.length - offset).clamp(0, _fragment);
        final data = Uint8List(_header + size);
        final header = ByteData.sublistView(data);
        data[0] = _version;
        header.setUint32(1, id);
        header.setUint16(5, copy.length);
        data[7] = index;
        data.setRange(_header, data.length, copy, offset);
        final sealed = await _seal(kind, data);
        if (!live || sealed.length > maxDatagram) return false;
        final left = _ages[k] - clock.elapsedMilliseconds;
        if (left <= 0) return false;
        final wire = _wire;
        if ((kind, wire) case (OverlayMediaPacketKind.video, VideoAdmission admission)) {
          // A single shared wait budget per frame. Never resubmit accepted
          // packets or occupy the audio/control path while waiting.
          while (true) {
            if (!live || clock.elapsedMilliseconds >= _ages[k] ||
                videoWait.elapsedMilliseconds >= 60) { return false; }
            final result = admission.tryVideo(sealed);
            if (result == 1) break;
            if (result != 0) { _fail(); return false; }
            videoWait.start();
            await Future<void>.delayed(const Duration(milliseconds: 2));
            videoWait.stop();
          }
        } else if (!await wire.send(sealed).timeout(Duration(milliseconds: left)) || !live) {
          return false;
        }
      }
      return live;
    } on TimeoutException {
      // The late native completion must not keep an old route alive.
      _fail();
      return false;
    } catch (_) {
      _fail();
      return false;
    } finally {
      _busy[k] = false;
    }
  }

  void _receive(Uint8List input) {
    if (!live || input.length > maxDatagram || input.length < 31 || _receiving >= 64) return;
    _receiving++;
    final data = Uint8List.fromList(input);
    unawaited(() async {
      try {
        final opened = await _open(data);
        if (!live || opened == null) return;
        final frame = _frames.add(opened.kind, opened.payload);
        if (frame != null && live) _packet(opened.kind, frame);
      } catch (_) {
        // An unauthenticated or malformed packet never reaches the call.
      } finally {
        _receiving--;
      }
    }());
  }

  void _fail() {
    if (_closed) return;
    close();
    try { _lost(); } catch (_) {}
  }

  void close() {
    if (_closed) return;
    _closed = true;
    _frames.clear();
    _closeCipher();
    try { _wire.revoke(); } catch (_) {}
    final incoming = _incoming;
    _incoming = null;
    if (incoming != null) unawaited(incoming.cancel().catchError((Object _) {}));
  }
}

class _Partial {
  _Partial(this.total, this.start, int count) : pieces = List.filled(count, null);
  final int total, start;
  final List<Uint8List?> pieces;
  int received = 0;
}

class _Reassembly {
  _Reassembly(this.now);
  final int Function() now;
  final _frames = List.generate(3, (_) => <int, _Partial>{});
  // Tombstones within a bounded frame-ID window prevent re-encrypted
  // duplicates, including expired and evicted partial frames.
  final _retired = List.generate(3, (_) => <int>{});
  final _high = [-1, -1, -1];

  void clear() {
    for (final m in _frames) { m.clear(); }
    for (final s in _retired) { s.clear(); }
  }

  Uint8List? add(OverlayMediaPacketKind kind, Uint8List body) {
    final k = kind.index;
    if (body.length <= OverlayMediaLink._header || body.length > 1170 ||
        body.first != OverlayMediaLink._version) {
      return null;
    }
    final h = ByteData.sublistView(body);
    final id = h.getUint32(1), total = h.getUint16(5), index = body[7];
    if (total < 1 || total > OverlayMediaLink._limits[k]) return null;
    const size = OverlayMediaLink._fragment;
    final count = (total + size - 1) ~/ size;
    if (index >= count ||
        body.length - OverlayMediaLink._header != (index == count - 1 ? total - index * size : size)) {
      return null;
    }
    final map = _frames[k], retired = _retired[k], stamp = now();
    void retire(int n) { map.remove(n); retired.add(n); }
    for (final entry in map.entries.toList()) {
      if (stamp - entry.value.start >= OverlayMediaLink._ages[k]) retire(entry.key);
    }
    if (id > _high[k]) {
      _high[k] = id;
      map.removeWhere((n, _) => n + 64 <= id);
      retired.removeWhere((n) => n + 64 <= id);
    }
    if (id + 64 <= _high[k] || retired.contains(id)) return null;
    if (!map.containsKey(id) && map.length >= OverlayMediaLink._inflight[k]) {
      retire(map.keys.first);
    }
    final partial = map.putIfAbsent(id, () => _Partial(total, stamp, count));
    if (partial.total != total || partial.pieces.length != count) {
      retire(id);
      return null;
    }
    if (partial.pieces[index] != null) return null;
    partial.pieces[index] = Uint8List.fromList(body.sublist(OverlayMediaLink._header));
    if (++partial.received != count) return null;
    final frame = Uint8List(total);
    var offset = 0;
    for (final piece in partial.pieces) {
      if (piece == null) { retire(id); return null; }
      frame.setRange(offset, offset + piece.length, piece);
      offset += piece.length;
    }
    retire(id);
    return frame;
  }
}
