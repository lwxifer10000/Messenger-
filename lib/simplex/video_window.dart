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
  String? _stalled;
  bool _probing = false;
  void reset({bool preserveAudio = false}) {
    _inFlight.clear();
    _stalled = null;
    _probing = false;
    _tier = preserveAudio && _tier == 0 ? 0 : 1;
    _good = _rtt = _promotions = _demotions = 0;
    _clearSamples();
    _probeDelay = 4500;
    _last = -10000;
    if (preserveAudio) return;
    _pause = 0;
    _slowAudio = 0;
    _lastSlowAudio = null;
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
  int _promotions = 0, _demotions = 0;
  int get _baseRtt => _samples.isEmpty
      ? 0 : _samples.reduce((a, b) => a < b ? a : b);
  int get ackKbps => _now() - _rateAt < 4000 ? _ackKbps : 0;
  Map<String, int> get diagnostics => {
    'torVideoTargetHeight': height,
    'torVideoAckKbps': ackKbps,
    'torVideoBaseRtt': rtt > 0 ? _baseRtt : 0,
    'torVideoPending': _inFlight.length,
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

  void congested({bool audio = false}) {
    final previous = _tier;
    _tier = audio || _tier == 0 ? 0 : _tier - 1;
    if (_tier < previous) _demotions++;
    _queueGrowth = 0;
    _good = 0;
    if (audio) _pause = _now() + 1800;
  }

  int get _limit => _probing || rtt > 1000 ? 1 : rtt > 500 ? 2 : 3;

  void _markStall(int now) {
    if (_inFlight.isEmpty || now - _inFlight.values.first.sent <= 1600) return;
    final oldest = _inFlight.keys.first;
    if (_stalled == oldest) return;
    _stalled = oldest;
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
    return age < _probeDelay && (age > 1600 || _inFlight.length >= _limit);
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
      _stalled = null;
      _probing = true;
      _good = 0;
      _clearSamples();
    }
    // Avoid a queue of several already stale frames on a slow path.
    if (_inFlight.length >= _limit) return false;
    final tag = _tag(frame);
    if (_inFlight.containsKey(tag)) return false;
    _inFlight[tag] = (sent: now, bytes: frame.length);
    return true;
  }

  void discard(Uint8List frame) {
    if (_inFlight.remove(_tag(frame)) != null) congested();
  }

  void receipt(Uint8List data) {
    if (data.length != 17 || data.first != 5) return;
    final tag = _tag(data);
    final start = _inFlight.remove(tag);
    if (start == null) return;
    _probing = false;
    final now = _now();
    if (now - _last >= 4000) {
      _good = 0;
      _clearSamples();
    }
    _last = now;
    _rtt = (now - start.sent).clamp(1, 60000);
    if (_stalled == tag) {
      _stalled = null;
      _good = 0;
      return;
    }
    _delivery(now, start.bytes);
    _samples.add(_rtt);
    if (_samples.length > 16) _samples.removeAt(0);
    final baseline = _baseRtt;
    final growth = _rtt - baseline;
    _queueGrowth = growth > 150 ? _queueGrowth + 1 : 0;
    if (_rtt > 650 || _queueGrowth >= 2) {
      congested();
      return;
    }
    final audioSlow = _slowAudio > 0 &&
        now - (_lastSlowAudio ?? -10000) <= 4500;
    // Tor has intrinsic propagation delay. Sustained stable ACKs on a
    // 400–500ms route are healthy, not a reason to remain at 144p.
    // Probe the lower tiers without requiring throughput they cannot offer.
    final stable = growth <= 125 && _rtt <= 550;
    final fast = _rtt < 300;
    final eligible = fast || (_tier < 2 || (_tier == 2 && ackKbps >= 100));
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
