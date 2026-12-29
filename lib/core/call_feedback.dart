import 'dart:typed_data';

import 'video_stability.dart';
import 'call_video.dart' show videoTag;
import '../util/byte_encoding.dart' show hex;

// A receipt echoes only the existing 16-byte AES-GCM tag, never media.
// It travels on the same encrypted WebRTC channel. It is not a voice frame,
// cannot keep a call alive and is too short to be media on older clients.
class CallFeedback {
  CallFeedback({int Function()? clock}) : _clock = clock ?? _monotonicClock();

  static int Function() _monotonicClock() {
    final timer = Stopwatch()..start();
    return () => timer.elapsedMilliseconds;
  }

  static const receiptTag = 5;
  final int Function() _clock;
  final _pending = <String, ({int at, bool video})>{};
  int _lastVoice = -2000, _lastVideo = -2000;
  int _measured = -5000, _rtt = 0, _videoAt = -5000;
  final _quality = VideoStability();

  int get rttMs => _clock() - _measured < 3500 ? _rtt : 0;
  // Variation of consecutive round trips, not one-way RTP jitter.
  int? _variation;
  int? get variationMs => rttMs == 0 ? null : _variation;
  bool get hdReady => (variationMs ?? 0) < 90 && _quality.hd && _clock() - _videoAt < 2800;
  bool get fast => hdReady && (variationMs ?? 0) < 55 && _quality.fast;

  void resetVideo() {
    _quality.reset();
    _pending.removeWhere((_, sample) => sample.video);
  }

  static Uint8List _tag(Uint8List frame) =>
      Uint8List.sublistView(frame, frame.length - 16);

  void sent(Uint8List frame) {
    final video = frame.first == videoTag;
    if (video && frame.length == 31) {
      resetVideo();
      return;
    }
    // Store only tags and timestamps, bounded even if the peer is older.
    if (_pending.length >= 100) _pending.remove(_pending.keys.first);
    _pending[hex(_tag(frame))] = (at: _clock(), video: video);
  }

  void refused(Uint8List frame) {
    _pending.remove(hex(_tag(frame)));
    if (frame.first == videoTag &&
        frame.length > 31 &&
        hdReady &&
        _quality.isolatedBusy(_clock())) {
      return;
    }
    resetVideo();
  }

  // Invoked only after authentication, sequence and media validation.
  Uint8List? reply(Uint8List frame) {
    final now = _clock();
    if (frame.first == videoTag) {
      if (frame.length == 31 || now - _lastVideo < 900) return null;
      _lastVideo = now;
    } else {
      if (now - _lastVoice < 1500 || now - _lastVideo < 1400) return null;
      _lastVoice = now;
    }
    return Uint8List(17)
      ..[0] = receiptTag
      ..setRange(1, 17, _tag(frame));
  }

  int? receive(Uint8List packet) {
    if (packet.length != 17 || packet.first != receiptTag) return null;
    final sample = _pending.remove(hex(_tag(packet)));
    if (sample == null || sample.at < _measured - _rtt) return null;
    final now = _clock();
    final elapsed = now - sample.at;
    if (elapsed < 0 || elapsed > 3500) return null;
    if (now - _measured >= 3500 || _rtt == 0) {
      _variation = null;
    } else {
      final delta = (_rtt - elapsed).abs();
      _variation = (3 * (_variation ?? delta) + delta + 2) ~/ 4;
    }
    _measured = now;
    _rtt = elapsed.clamp(1, 3500);
    if (_rtt > VideoStability.maxRtt) {
      resetVideo();
    } else if (sample.video) {
      final gap = now - _videoAt;
      if (gap < 600) return null;
      if (gap >= 2200) _quality.reset();
      _videoAt = now;
      _quality.sample(_rtt);
    }
    return sample.video ? null : _rtt;
  }
}
