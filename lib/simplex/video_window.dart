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
    _good = _rtt = 0;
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

  final _inFlight = <String, int>{};
  static const sizes = [144, 240, 360, 480, 720];
  int _tier = 1, _good = 0, _pause = 0, _last = -10000, _rtt = 0;
  int get height => sizes[_tier];
  int get rtt => _now() - _last < 4000 ? _rtt : 0;
  String _tag(Uint8List frame) => hex(Uint8List.sublistView(frame, frame.length - 16));

  void congested({bool audio = false}) {
    _tier = audio || _tier == 0 ? 0 : _tier - 1;
    _good = 0;
    if (audio) _pause = _now() + 1800;
  }

  int get _limit => _probing || rtt > 1000 ? 1 : rtt > 500 ? 2 : 3;

  // A hint before JPEG encoding. Admission below still owns the deadline
  // and rechecks the queue after capture, even if the route has changed.
  bool get previewOnly {
    final now = _now();
    if (now < _pause) return true;
    if (_inFlight.isEmpty) return false;
    final age = now - _inFlight.values.first;
    return age < 4500 && (age > 1600 || _inFlight.length >= _limit);
  }

  bool admit(Uint8List frame) {
    final now = _now();
    if (frame.length < 31 || frame.length > 60030) return false;
    if (frame.length == 31) return true;
    if (now < _pause) return false;
    if (_inFlight.isNotEmpty && now - _inFlight.values.first > 1600) {
      final oldest = _inFlight.keys.first;
      if (_stalled != oldest) {
        _stalled = oldest;
        congested();
      }
      // One low-rate probe after feedback loss, never a backlog of frames.
      if (now - _inFlight.values.first < 4500) return false;
      _inFlight.clear();
      _stalled = null;
      _probing = true;
    }
    // Avoid a queue of several already stale frames on a slow path.
    if (_inFlight.length >= _limit) return false;
    _inFlight[_tag(frame)] = now;
    return true;
  }

  void discard(Uint8List frame) {
    _inFlight.remove(_tag(frame));
    congested();
  }

  void receipt(Uint8List data) {
    if (data.length != 17 || data.first != 5) return;
    final tag = _tag(data);
    final start = _inFlight.remove(tag);
    if (start == null) return;
    _probing = false;
    if (_now() - _last >= 4000) _good = 0;
    _last = _now();
    _rtt = (_last - start).clamp(1, 60000);
    if (_stalled == tag) {
      _stalled = null;
    } else if (_rtt > 650) {
      congested();
    } else if (_rtt < 300 && ++_good >= 12) {
      _good = 0;
      if (_tier < sizes.length - 1) _tier++;
    } else if (_rtt >= 300) {
      _good = 0;
    }
  }
}
