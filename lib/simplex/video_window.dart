import 'dart:async';
import 'dart:typed_data';
import '../util/byte_encoding.dart' show hex;

// A successful TCP write says nothing about delivery. Limit outstanding
// video by the tags of frames actually opened at the other phone.
class VideoWindow {
  VideoWindow({int Function()? clock}) : _now = clock ?? _monotonic();
  static int Function() _monotonic() {
    final watch = Stopwatch()..start();
    return () => watch.elapsedMilliseconds;
  }

  final int Function() _now;
  final _stalled = <String>{};
  final _waiters = <Completer<void>>{};

  // Wake a blocked camera on an authenticated receipt rather than waiting
  // the entire preview interval. Every waiter expires even if the peer dies.
  Future<void> waitForChange(int maxMs) async {
    final done = Completer<void>();
    _waiters.add(done);
    try {
      await done.future.timeout(Duration(milliseconds: maxMs), onTimeout: () {});
    } finally {
      _waiters.remove(done);
    }
  }

  void _changed() {
    final pending = _waiters.toList();
    _waiters.clear();
    for (final done in pending) {
      if (!done.isCompleted) done.complete();
    }
  }

  bool _probing = false;
  bool codecMode = false;
  int _pendingBytes = 0;
  void reset({bool preserveAudio = false}) {
    _inFlight.clear();
    _pendingBytes = 0;
    codecMode = false;
    _stalled.clear();
    _probing = false;
    _tier = preserveAudio && _tier == 0 ? 0 : 1;
    _good = _rtt = _promotions = _demotions = 0;
    _clearSamples();
    _probeDelay = 4500;
    _rateLimitUntil = 0;
    _changed();
    _last = -10000;
    if (preserveAudio) return;
    _pause = 0;
    _slowAudio = 0;
    _lastSlowAudio = null;
  }

  // Receipts on the old path can arrive after the new private path wins.
  // Never apply old delivery estimates or in-flight tags to a different
  // route. Keep audio protection and the negotiated codec intact.
  void routeChanged() {
    final codec = codecMode;
    final promotions = _promotions;
    final demotions = _demotions;
    reset(preserveAudio: true);
    codecMode = codec;
    _promotions = promotions;
    _demotions = demotions;
  }

  int _slowAudio = 0;
  int? _lastSlowAudio;

  // Use only measured audio acknowledgements. A single delayed sample
  // during a route change should not collapse the video stream.
  void audioSample(int ms) {
    if (ms <= 0) return;
    if (ms < 850) {
      _slowAudio = 0;
      return;
    }
    final now = _now();
    final previous = _lastSlowAudio;
    if (previous == null || now - previous > 4500) _slowAudio = 0;
    _lastSlowAudio = now;
    if (++_slowAudio >= 2) {
      congested(audio: true);
      _slowAudio = 0;
    }
  }

  final _inFlight = <String, ({int sent, int bytes})>{};
  final _samples = <int>[];
  int _probeDelay = 4500, _queueGrowth = 0;
  int _bucketAt = -1, _bucketBytes = 0, _ackKbps = 0, _rateAt = -10000;
  int _promotions = 0, _demotions = 0, _rateLimitUntil = 0;
  bool get _rateLimited => _now() < _rateLimitUntil;
  int get _baseRtt => _samples.isEmpty
      ? 0 : _samples.reduce((a, b) => a < b ? a : b);
  bool get _ackKnown => _now() - _rateAt < 4000;
  int get ackKbps => _ackKnown ? _ackKbps : 0;
  // H.264/AV1/HEVC can use a stable, intrinsically slow Onion path.
  // Never confuse propagation with a growing queue or a stale receipt.
  bool get _codecStable => codecMode && !_probing && !_rateLimited &&
      !_audioSlow && _now() >= _pause && _samples.length >= 4 &&
      rtt > 0 && rtt <= 1000 && rtt - _baseRtt <= 125 && _queueGrowth == 0;
  Map<String, int> get diagnostics => {
    'torVideoTargetHeight': height,
    'torVideoAckKbps': ackKbps,
    'torVideoAckKnown': _ackKnown ? 1 : 0,
    'torVideoStable': _codecStable ? 1 : 0,
    'torVideoRateLimited': _rateLimited ? 1 : 0,
    'torVideoBaseRtt': rtt > 0 ? _baseRtt : 0,
    'torVideoPending': _inFlight.length,
    'torVideoPendingBytes': _pendingBytes,
    'torVideoWindowLimit': _limit,
    'torVideoPromotions': _promotions,
    'torVideoDemotions': _demotions,
    'torVideoPauseMs': (_pause - _now()).clamp(0, 1800),
  };

  void _clearSamples() {
    _samples.clear();
    _queueGrowth = 0;
    _bucketAt = -1;
    _bucketBytes = _ackKbps = 0;
    _rateAt = -10000;
  }

  void _delivery(int now, int bytes) {
    // Measured delivered payload, not a TCP bandwidth estimate. Ignore
    // old receipts and use a full interval rather than a single frame/RTT.
    if (_bucketAt < 0 || now - _bucketAt >= 4000) {
      _bucketAt = now;
      _bucketBytes = 0;
      return; // the first ACK defines the interval boundary, not its payload
    }
    _bucketBytes += bytes;
    final elapsed = now - _bucketAt;
    if (elapsed >= 1000) {
      _ackKbps = (_bucketBytes * 8 / elapsed).round();
      _rateAt = now;
      _bucketBytes = 0;
      _bucketAt = now;
    }
  }
  static const sizes = [144, 240, 360, 480, 720];
  int _tier = 1, _good = 0, _pause = 0, _last = -10000, _rtt = 0;
  int get height => sizes[_tier];
  int get rtt => _now() - _last < 4000 ? _rtt : 0;
  String _tag(Uint8List frame) => hex(Uint8List.sublistView(frame, frame.length - 16));

  void congested({bool audio = false, bool keepDelivery = false}) {
    final previous = _tier;
    _tier = audio || _tier == 0 ? 0 : _tier - 1;
    if (_tier < previous) _demotions++;
    _queueGrowth = 0;
    _good = 0;
    // A real stall, route reset or audio emergency invalidates the sample.
    // For ordinary codec queue pressure retain the measured goodput (with
    // its original expiry) and separately apply a short send-rate penalty.
    if (!keepDelivery || audio || !codecMode) {
      _bucketAt = -1;
      _bucketBytes = _ackKbps = 0;
      _rateAt = -10000;
    }
    if (codecMode) _rateLimitUntil = _now() + 3000;
    if (audio) _pause = _now() + 1800;
  }

  bool get _audioSlow => _slowAudio > 0 &&
      _now() - (_lastSlowAudio ?? -10000) <= 4500;

  int get _limit {
    final ms = rtt;
    if (_probing || ms > 1000) return 1;
    if (_codecStable && ms > 650 && _ackKnown && ackKbps > 0) {
      // A slow but stable route may pipeline a few small predictive units.
      // Never enlarge the byte cap; require measured delivered bitrate.
      final cap = ackKbps < 60 ? 3 : ackKbps < 100 ? 4 : 6;
      return (ms * 10 / 1000).ceil().clamp(3, cap);
    }
    // A stable propagation delay is not equivalent to a growing queue.
    // Permit the existing three-frame maximum on a proven 500–650ms
    // path, while a weak or newly measured path keeps two slots.
    if (ms > 500 && (ms > 650 || _samples.length < 4 ||
        ms - _baseRtt > 100 || _queueGrowth > 0 || _audioSlow)) {
      return 2;
    }
    // Predictive units are much smaller than JPEG images. Grow the window
    // only on proven stable, audio-safe paths; keep a hard byte ceiling.
    if (codecMode && ms > 0 && ms <= 650 && _samples.length >= 4 &&
        ms - _baseRtt <= 100 && _queueGrowth == 0 && !_audioSlow && !_rateLimited) {
      return (ms * 16 / 1000).ceil().clamp(4, 10);
    }
    return 3;
  }

  void _markStall(int now) {
    if (_inFlight.isEmpty || now - _inFlight.values.first.sent <= 1600) return;
    final oldest = _inFlight.keys.first;
    if (_stalled.contains(oldest)) return;
    _stalled.addAll(_inFlight.keys);
    // Previously measured stable onion paths can try one fresh frame
    // sooner. Unknown or slow paths retain the conservative timeout.
    _probeDelay = rtt > 0 && rtt <= 550 ? 3200 : 4500;
    congested();
  }

  // A hint before JPEG encoding. Admission below still owns the deadline
  // and rechecks the queue after capture, even if the route has changed.
  bool get previewOnly {
    final now = _now();
    if (now < _pause) return true;
    if (_inFlight.isEmpty) return false;
    _markStall(now);
    final age = now - _inFlight.values.first.sent;
    return age < _probeDelay && (age > 1600 || _inFlight.length >= _limit ||
        (codecMode && _pendingBytes >= 52000));
  }

  bool admit(Uint8List frame) {
    final now = _now();
    if (frame.length < 31 || frame.length > 60030) return false;
    if (frame.length == 31) return true;
    if (now < _pause) return false;
    if (_inFlight.isNotEmpty && now - _inFlight.values.first.sent > 1600) {
      _markStall(now);
      // One low-rate probe after feedback loss, never a backlog of frames.
      if (now - _inFlight.values.first.sent < _probeDelay) return false;
      _inFlight.clear();
      _pendingBytes = 0;
      _stalled.clear();
      _probing = true;
      _good = 0;
      _clearSamples();
    }
    // Avoid a queue of several already stale frames on a slow path.
    if (_inFlight.length >= _limit || (codecMode && _inFlight.isNotEmpty &&
        _pendingBytes + frame.length > 60030)) {
      return false;
    }
    final tag = _tag(frame);
    if (_inFlight.containsKey(tag)) return false;
    _inFlight[tag] = (sent: now, bytes: frame.length);
    _pendingBytes += frame.length;
    return true;
  }

  void discard(Uint8List frame) {
    final tag = _tag(frame);
    final removed = _inFlight.remove(tag);
    if (removed != null) {
      _pendingBytes -= removed.bytes;
      if (!_stalled.remove(tag)) congested();
      _changed();
    }
  }

  void receipt(Uint8List data) {
    if (data.length != 17 || data.first != 5) return;
    final tag = _tag(data);
    if (!_inFlight.containsKey(tag)) return;
    _markStall(_now());
    final start = _inFlight.remove(tag);
    if (start == null) return;
    _pendingBytes -= start.bytes;
    _probing = false;
    _changed();
    final now = _now();
    if (now - _last >= 4000) {
      _good = 0;
      _clearSamples();
    }
    _last = now;
    _rtt = (now - start.sent).clamp(1, 60000);
    if (_stalled.remove(tag)) {
      _good = 0;
      return;
    }
    _delivery(now, start.bytes);
    _samples.add(_rtt);
    if (_samples.length > 16) _samples.removeAt(0);
    final baseline = _baseRtt;
    final growth = _rtt - baseline;
    _queueGrowth = growth > 150 ? _queueGrowth + 1 : 0;
    // Preserve the original JPEG policy. The hardware route demotes for
    // severe delay or measured queue growth, not simply RTT > 650ms.
    final overloaded = codecMode
        ? _rtt > 1000 || growth >= 350 || _queueGrowth >= 2
        : _rtt > 650 || _queueGrowth >= 2;
    if (overloaded) {
      congested(keepDelivery: codecMode);
      return;
    }
    final audioSlow = _audioSlow;
    // Tor has intrinsic propagation delay. Sustained stable ACKs on a
    // 400–500ms route are healthy, not a reason to remain at 144p.
    // Probe the lower tiers without requiring throughput they cannot offer.
    final stable = codecMode && _rtt > 650
        ? _codecStable
        : growth <= 125 && _rtt <= 650 && (!codecMode || !_rateLimited);
    final fast = _rtt < 300;
    // Keep fast/legacy promotion unchanged. On high-RTT hardware paths,
    // each higher tier requires more real throughput; no blind HD jump.
    final eligible = codecMode && _rtt > 650
        ? _ackKnown && (_tier == 0 && ackKbps >= 20 ||
            _tier == 1 && ackKbps >= 48 ||
            _tier == 2 && _rtt <= 800 && ackKbps >= 120)
        : fast || (_tier < 2 || (_tier == 2 && _rtt <= 550 && ackKbps >= 100));
    if (now < _pause || audioSlow || !stable || !eligible) {
      _good = 0;
      return;
    }
    final needed = !fast && _tier == 0 ? 8 : 12;
    if (++_good >= needed) {
      _good = 0;
      if (_tier < sizes.length - 1) {
        _tier++;
        _promotions++;
      }
    }
  }
}
