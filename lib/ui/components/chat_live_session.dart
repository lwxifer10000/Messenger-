import 'dart:async';
import 'package:flutter/foundation.dart';
import 'location_sensors.dart';

/// One foreground, identity-bound session. Never queue a GPS sample for retry.
class ChatLiveSession extends ChangeNotifier {
  ChatLiveSession({
    required this.allowed,
    required this.publish,
    required this.failed,
    required this.now,
  });
  final bool Function() allowed;
  final Future<bool> Function(ChatPoint?, bool Function()) publish;
  final ValueChanged<String> failed;
  final int Function() now;
  final _gps = GpsRequest();
  Timer? _deadline, _ticker, _next;
  int? _end;
  bool active = false, ready = false;
  ChatPoint? latest;
  int _lastFix = 0;
  int get lastFix => _lastFix;
  bool _started = false;
  int? get remaining =>
      _end == null ? null : ((_end! - now()) / 1000).ceil().clamp(0, 86400);
  bool get _valid => active && (_end == null || now() < _end!) && allowed();

  void start(int minutes) {
    if (_started ||
        !const {15, 30, 60, 1440, 0}.contains(minutes) ||
        !allowed()) {
      return;
    }
    _started = active = true;
    if (minutes != 0) {
      final duration = Duration(minutes: minutes);
      _end = now() + duration.inMilliseconds;
      _deadline = Timer(duration, stop);
    }
    _ticker = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!_valid) {
        stop();
        return;
      }
      if (now() - _lastFix > 15000) latest = null;
      notifyListeners();
    });
    unawaited(_sample());
  }

  Future<void> _sample() async {
    if (!_valid) {
      stop();
      return;
    }
    final fix = await _gps.read();
    if (!_valid) {
      stop();
      return;
    }
    final point = fix?.point;
    if (point == null) {
      stop();
      failed(fix?.error ?? 'gpsUnavailable');
      return;
    }
    latest = point;
    _lastFix = now();
    bool sent;
    try {
      sent = await publish(
        point,
        () => _valid,
      ).timeout(const Duration(seconds: 14));
    } catch (_) {
      sent = false;
    }
    if (!_valid) {
      stop();
      return;
    }
    if (!sent) {
      stop();
      failed('liveUnavailable');
      return;
    }
    ready = true;
    notifyListeners();
    if (active) _next = Timer(const Duration(seconds: 5), _sample);
  }

  Future<void> _withdraw() async {
    try {
      await publish(null, () => true);
    } catch (_) {
      // A peer that missed the stop removes the pin after its 30 s TTL.
    }
  }

  void stop() {
    if (!active) return;
    active = false;
    latest = null;
    _deadline?.cancel();
    _ticker?.cancel();
    _next?.cancel();
    _gps.cancel();
    unawaited(_withdraw());
    notifyListeners();
  }

  @override
  void dispose() {
    stop();
    super.dispose();
  }
}
