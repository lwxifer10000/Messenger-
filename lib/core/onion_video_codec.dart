import 'dart:typed_data';

/// Protocol v1, only negotiated inside an already authenticated Onion call.
/// The old JPEG envelope and its 60,000-byte limit remain unchanged.
const onionCodecTag = 246;
const onionCodecSync = 252, onionCodecFallback = 251;
// Optional, explicitly advertised 240 control inside the same authenticated
// one-byte video envelope. It never requests more data or new transport.
const onionCodecPressure = 250;

/// Cache a definitive hardware mask (including zero), not a transient
/// platform failure. Share the in-flight probe across simultaneous calls.
class OnionCodecProbe {
  OnionCodecProbe(this.read);
  final Future<Object?> Function() read;
  int? _known;
  Future<int>? _pending;
  Future<int> get() async {
    if (_known != null) return _known!;
    return _pending ??= _run().whenComplete(() { _pending = null; });
  }
  Future<int> _run() async {
    for (var attempt = 0; attempt < 2; attempt++) {
      try {
        final raw = await read().timeout(const Duration(milliseconds: 1200));
        if (raw is int && raw >= 0 && raw <= onionCodecMask) {
          return _known = raw;
        }
      } catch (_) {
        // Missing/temporarily busy bridge is not proof of absent hardware.
      }
      if (attempt == 0) await Future<void>.delayed(const Duration(milliseconds: 120));
    }
    return 0;
  }
}

/// Per-codec recovery budget. A lower cap survives route promotions, so a
/// failing high resolution is not reopened repeatedly within one request.
class OnionEncoderRecovery {
  static const tiers = [144, 240, 360, 480, 720];
  int _cap = 720, _recoveries = 0;
  int get recoveries => _recoveries;
  int height(int requested) => requested < _cap ? requested : _cap;
  bool recover(int attempted, {int? thermalCap, bool smaller = false}) {
    if (_recoveries >= 2) return false;
    final current = height(attempted);
    if (thermalCap != null && thermalCap >= 144 && thermalCap < current) {
      _cap = tiers.lastWhere((h) => h <= thermalCap);
    } else if (smaller || _recoveries > 0) {
      if (current <= tiers.first) return false;
      _cap = tiers.lastWhere((h) => h < current);
    }
    _recoveries++;
    return true;
  }
}

/// Peer decoder pressure has a short lifetime and can only reduce the target.
/// No telemetry or decoder/device identifiers travel in this control.
class OnionCodecRate {
  OnionCodecRate({int Function()? clock}) : _now = clock ?? _monotonic();
  static int Function() _monotonic() {
    final watch = Stopwatch()..start();
    return () => watch.elapsedMilliseconds;
  }
  final int Function() _now;
  int _until = -1;
  bool get limited => _now() < _until;
  void pressure() => _until = _now() + 4000;
  void reset() => _until = -1;
  ({int kbps, int fps}) target(int height, int ackKbps, int rtt,
      {bool stable = false, bool congested = false}) {
    final base = onionCodecTarget(height, ackKbps, rtt, stable: stable, congested: congested);
    return !limited ? base : (kbps: (base.kbps * 0.7).round().clamp(32, 800),
        fps: (base.fps * 0.65).floor().clamp(6, 24));
  }
}
const onionCodecAvc = 1, onionCodecAv1 = 2, onionCodecHevc = 4;
const onionCodecMask = 7;

int validatedCodecMask(Object? value) =>
    value is int && value >= 0 && value <= onionCodecMask ? value : 0;

List<int> onionCodecOrder(int local, int peer) {
  final common = validatedCodecMask(local) & validatedCodecMask(peer);
  return [for (final c in const [onionCodecAvc, onionCodecAv1, onionCodecHevc])
    if ((common & c) != 0) c];
}

String onionCodecName(int codec) => switch (codec) {
  onionCodecAvc => 'H.264', onionCodecAv1 => 'AV1',
  onionCodecHevc => 'H.265', _ => 'JPEG',
};

class OnionCodecFrame {
  OnionCodecFrame._(this.codec, this.key, this.turns, this.width, this.height,
      this.stream, this.index, this.config, this.payload);
  final int codec, turns, width, height, stream, index;
  final bool key;
  final List<Uint8List> config;
  final Uint8List payload;

  static OnionCodecFrame? parse(Uint8List bytes) {
    if (bytes.length < 19 || bytes.length > 60000 ||
        bytes[0] != onionCodecTag || bytes[1] != 1 ||
        !const [onionCodecAvc, onionCodecAv1, onionCodecHevc].contains(bytes[2]) ||
        bytes[3] > 1 || bytes[4] > 3) {
      return null;
    }
    final d = ByteData.sublistView(bytes);
    final width = d.getUint16(5), height = d.getUint16(7);
    final stream = d.getUint32(9), index = d.getUint32(13);
    final count = bytes[17];
    if (width < 144 || width > 1280 || height < 144 || height > 720 ||
        width.isOdd || height.isOdd || stream == 0 || stream > 0x7fffffff || index > 0x7fffffff || count > 3 ||
        (bytes[3] == 0 && count != 0)) {
      return null;
    }
    var at = 18, total = 0;
    final config = <Uint8List>[];
    for (var i = 0; i < count; i++) {
      if (at + 2 > bytes.length) return null;
      final n = d.getUint16(at);
      at += 2;
      total += n;
      if (n == 0 || total > 8192 || at + n >= bytes.length) return null;
      config.add(Uint8List.sublistView(bytes, at, at + n));
      at += n;
    }
    if (at >= bytes.length) return null;
    return OnionCodecFrame._(bytes[2], bytes[3] == 1, bytes[4], width,
        height, stream, index, config, Uint8List.sublistView(bytes, at));
  }
}

/// Never feed a predictive frame after a gap, changed geometry or drop.
/// A keyframe is an independent recovery boundary; no media retransmission.
class OnionDecodeSequence {
  int? _stream, _index, _codec, _width, _height;
  bool _needKey = true;
  void reset() {
    _needKey = true;
    _stream = _index = _codec = _width = _height = null;
  }
  void dropped() => _needKey = true;
  bool accept(OnionCodecFrame f) {
    final same = _stream == f.stream && _codec == f.codec &&
        _width == f.width && _height == f.height;
    if (same && _index != null && f.index <= _index!) return false;
    if (!same || _index == null || f.index != _index! + 1) _needKey = true;
    if (_needKey && !f.key) return false;
    _stream = f.stream; _index = f.index; _codec = f.codec;
    _width = f.width; _height = f.height; _needKey = false;
    return true;
  }
}

/// Conservative video-only target, in kbps. Tor receipts describe delivered
/// bytes, not nominal link speed. Probe slowly above measured goodput.
({int kbps, int fps}) onionCodecTarget(int height, int ackKbps, int rtt,
    {bool stable = false, bool congested = false}) {
  final cap = switch (height) {
    <= 144 => 85, <= 240 => 140, <= 360 => 260, <= 480 => 450, _ => 800,
  };
  final floor = switch (height) {
    <= 144 => 32, <= 240 => 55, <= 360 => 90, <= 480 => 150, _ => 250,
  };
  // On a proven high-latency path use a small additive probe in addition
  // to delivered goodput, not an unconditional bitrate or HD increase.
  final probe = stable && !congested && rtt > 650 && rtt <= 1000 ? 6 : 0;
  final measured = ackKbps > 0 ? (ackKbps * 1.15).round() + probe : floor;
  final kbps = (congested ? (measured * 0.75).round() : measured)
      .clamp(congested ? 32 : floor, cap);
  final fps = switch (height) {
    <= 144 => 8, <= 240 => 12, <= 360 => 16, <= 480 => 20, _ => 24,
  };
  final maxFps = congested || rtt > 1000 || (rtt > 650 && !stable)
      ? 6 : rtt > 500 ? fps.clamp(6, 12) : fps;
  return (kbps: kbps, fps: maxFps);
}
