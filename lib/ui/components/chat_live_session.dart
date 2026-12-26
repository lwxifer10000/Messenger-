import 'dart:async';
import 'dart:math' as math;
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import '../../core/app_state.dart';
import '../../translations.dart';
import 'location_sensors.dart';

/// One explicit, identity-bound grant. Never persist or queue a GPS sample.
class ChatLiveSession extends ChangeNotifier {
  ChatLiveSession({
    required this.allowed,
    required this.publish,
    required this.failed,
    required this.now,
    this.elapsedMs,
    this.hasRoute,
    required this.state,
    required this.peer,
  });
  static const _gps = MethodChannel('messenger/chat_location');
  static const _events = MethodChannel('messenger/live_events');
  static ChatLiveSession? _current;
  static ChatLiveSession? of(RipploState state) =>
      identical(_current?.state, state) ? _current : null;
  final RipploState state;
  final String peer;
  final bool Function() allowed;
  final bool Function()? hasRoute;
  int _failedSends = 0, _slowMs = 0;
  bool _deferred = false;
  bool _waitingForRoute = false;
  final Future<bool> Function(ChatPoint?, bool Function()) publish;
  final ValueChanged<String> failed;
  final int Function() now;
  final _token = DateTime.now().microsecondsSinceEpoch.toString();
  ChatPoint? _lastSent;
  int _fixTick = 0, _lastSentAt = 0, _misses = 0;

  // The local radar follows the sensor. The outgoing card must only show
  // a sample accepted by the transport, never an unsent local movement.
  ChatPoint? get sharedPoint =>
      active && ready && latest != null && _ticks - _lastSentAt < 30000
      ? _lastSent
      : null;
  Timer? _deadline, _ticker, _next, _pendingFix;
  final _elapsed = Stopwatch();
  final int Function()? elapsedMs;
  int get _ticks =>
      elapsedMs?.call() ??
      math.max(_elapsed.elapsedMilliseconds, (_ticker?.tick ?? 0) * 1000);
  int? _end;
  bool active = false, ready = false, confirmed = false;
  int _readErrors = 0;
  ChatPoint? latest;
  final _stream = RadarStream();
  Object? _viewer;
  bool _nativeReady = false;
  ChatPoint? _preview;
  int _previewTick = 0;

  // Display only. Never publish from the foreground preview callback.
  bool get _usePreview =>
      _preview != null && (latest == null || _previewTick >= _fixTick);
  int get localRemainingMs =>
      (15000 - (_ticks - (_usePreview ? _previewTick : _fixTick))).clamp(
        0,
        15000,
      );
  ChatPoint? get localPoint => !active || localRemainingMs == 0
      ? null
      : (_usePreview ? _preview : latest);

  void followLocal(Object viewer) {
    if (!active || identical(viewer, _viewer)) return;
    _viewer = viewer;
    if (latest != null && (_preview == null || _previewTick < _fixTick)) {
      _preview = latest;
      _previewTick = _fixTick;
    }
    if (_nativeReady) _watch();
  }

  Timer? _retryWatch;
  int _watchGeneration = 0;
  void _watch([int attempt = 0]) {
    _retryWatch?.cancel();
    final generation = ++_watchGeneration;
    unawaited(
      _stream
          .start((point) {
            if (_viewer == null || !_valid) return;
            final tick = _ticks - (point?.ageMs ?? 0);
            if (point != null && _preview != null && tick < _previewTick) {
              return;
            }
            _preview = point;
            _previewTick = tick;
            notifyListeners();
          }, live: _token)
          .then((ok) {
            if (ok ||
                generation != _watchGeneration ||
                !_valid ||
                _viewer == null ||
                attempt >= 4) {
              return;
            }
            _retryWatch = Timer(Duration(milliseconds: 250 << attempt), () {
              if (generation == _watchGeneration && _viewer != null && _valid) {
                _watch(attempt + 1);
              }
            });
          }),
    );
  }

  void unfollowLocal(Object viewer) {
    if (!identical(_viewer, viewer)) return;
    _watchGeneration++;
    _retryWatch?.cancel();
    _stream.stop();
    // A map/radar switch detaches the sensor, but the latest local
    // sample keeps its original expiry until the session ends.
    _viewer = null;
  }

  int _lastFix = 0, _generation = 0;
  int get lastFix => _lastFix;
  bool _started = false, _published = false;
  int? get remaining =>
      _end == null ? null : ((_end! - _ticks) / 1000).ceil().clamp(0, 86400);
  bool get _valid => active && (_end == null || _ticks < _end!) && allowed();

  static bool _withinNoise(ChatPoint a, ChatPoint b) {
    final radius = math.min(a.accuracy ?? 4, b.accuracy ?? 4).clamp(4, 15);
    final dy = (a.lat - b.lat) * 111320;
    final dx = (a.lon - b.lon) * 111320 * math.cos(a.lat * math.pi / 180);
    return dx * dx + dy * dy < radius * radius;
  }

  void start(int minutes) {
    if (_started ||
        _current != null ||
        !const {15, 30, 60, 1440, 0}.contains(minutes) ||
        !allowed()) {
      failed('liveUnavailable');
      return;
    }
    _current = this;
    _started = active = true;
    state.touch();
    final duration = Duration(minutes: minutes);
    _elapsed.start();
    if (minutes != 0) {
      _end = duration.inMilliseconds;
      _deadline = Timer(duration, stop);
    }
    _events.setMethodCallHandler((call) async {
      if (call.method == 'stopped' && call.arguments == _token && active) {
        stop();
      }
    });
    _ticker = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!_valid) {
        stop();
        return;
      }
      if (_waitingForRoute && hasRoute?.call() == true) {
        _waitingForRoute = false;
        _next?.cancel();
        _readNext();
      }
      final expired = latest != null && _ticks - _fixTick > 15000;
      if (expired) latest = null;
      final previewExpired = _preview != null && _ticks - _previewTick >= 15000;
      if (previewExpired) _preview = null;
      if (hasListeners && (expired || previewExpired || _end != null)) {
        notifyListeners();
      }
    });
    unawaited(_begin(minutes == 0 ? null : duration.inMilliseconds));
  }

  Future<void> _begin(int? duration) async {
    try {
      final start = _gps.invokeMethod<bool>('liveStart', {
        'token': _token,
        'duration': duration,
        'title': t('chatLive'),
        'stop': t('chatLiveStop'),
      });
      // Never create a second grant. Recheck the same Android request if
      // the permission dialog outlives the original startup deadline.
      var wait = const Duration(seconds: 15);
      bool? ok;
      while (_valid) {
        try {
          ok = await start.timeout(wait);
          break;
        } on TimeoutException {
          if (!_valid) return;
          final pending = await _gps
              .invokeMethod<bool>('livePermissionPending', {'token': _token})
              .timeout(const Duration(seconds: 2), onTimeout: () => false);
          if (pending != true) {
            ok = await _health() == 'running';
            break;
          }
          wait = const Duration(seconds: 5);
        }
      }
      if (!active) return;
      if (ok != true) {
        stop();
        failed('liveUnavailable');
        return;
      }
      _nativeReady = true;
      if (_viewer != null) _watch();
      await _sample();
    } catch (e) {
      if (!active) return;
      stop();
      failed(switch (e) {
        PlatformException(code: 'permission') => 'gpsPermission',
        PlatformException(code: 'disabled') => 'gpsDisabled',
        _ => 'liveUnavailable',
      });
    }
  }

  Future<Object?> _health() => _gps
      .invokeMethod<Object?>('liveHealth', {'token': _token})
      .timeout(
        const Duration(seconds: 2),
        onTimeout: () => throw PlatformException(code: 'timeout'),
      );

  int _emptyReads = 0;

  Future<void> _sample() async {
    if (!_valid) {
      stop();
      return;
    }
    _waitingForRoute = false;
    final sampleAt = now();
    final started = _ticks;
    Object? value;
    try {
      value = await _gps
          .invokeMethod<Object?>('liveFix', {
            'token': _token,
            if (_slowMs >= 5000 && _failedSends < 2) 'fresh': true,
          })
          .timeout(
            const Duration(seconds: 3),
            onTimeout: () => throw PlatformException(code: 'timeout'),
          );
      if (value == null) {
        // A healthy provider may have no satellite fix. A single empty
        // reply between channel failures is not proof of recovery.
        _emptyReads++;
        if (_valid && (_readErrors > 0 || _misses >= 2)) {
          final health = await _health();
          if (health == 'stopped') {
            throw PlatformException(code: 'stopped');
          }
        }
        if (_emptyReads >= 2) _readErrors = 0;
      } else {
        _emptyReads = _readErrors = 0;
      }
    } on PlatformException catch (error) {
      _emptyReads = 0;
      if (!const {'temporary', 'timeout', 'unavailable'}.contains(error.code) ||
          ++_readErrors > 4) {
        rethrow;
      }
      // Use the ordinary missing-fix backoff. Revocation is never retried.
      value = null;
    }
    if (!_valid || value == false) {
      stop();
      return;
    }
    ChatPoint? point;
    if (value case [num lat, num lon, num accuracy, ...final extra]
        when (extra.isEmpty ||
                (extra.length == 1 &&
                    extra.first is int &&
                    (extra.first as int) >= 0 &&
                    (extra.first as int) <= 10000)) &&
            accuracy.isFinite &&
            accuracy > 0) {
      point = ChatPoint.checked(
        lat.toDouble(),
        lon.toDouble(),
        accuracy.toDouble(),
      );
    }
    final hadPoint = latest != null || ready;
    latest = point;
    final generation = ++_generation;
    if (point != null) {
      _misses = 0;
      _lastFix =
          sampleAt -
          (value is List && value.length == 4 ? value.last as int : 0);
      _fixTick = started - (sampleAt - _lastFix);
      // A missed transport sample must not reveal an older preview. Keep
      // the original measurement time so the local pin still expires.
      if ((_viewer != null || _preview != null) &&
          (_preview == null || _previewTick < _fixTick)) {
        _preview = point;
        _previewTick = _fixTick;
      }
      // A slow route needs a newer sensor sample. Do not refresh the
      // timestamp of an old fix or queue it beyond its original lifetime.
      if (!_deferred && _slowMs > 0 && _ticks - _fixTick + _slowMs >= 15000) {
        // A latency estimate may defer one sample, never all future
        // samples. The next send still expires at the original fix TTL.
        _deferred = true;
        ready = false;
        notifyListeners();
        _schedule(3);
        return;
      }
      _deferred = false;
      final previous = _lastSent;
      if (ready &&
          previous != null &&
          (_ticks - _lastSentAt < 9000 ||
              (_fixTick == _lastSentAt &&
                  point.lat == previous.lat &&
                  point.lon == previous.lon &&
                  point.accuracy == previous.accuracy)) &&
          _withinNoise(point, previous) &&
          (point.accuracy ?? 0) >= (previous.accuracy ?? 0) - 3) {
        notifyListeners();
        if (active) _schedule(5);
        return;
      }
      final sentAt = _fixTick;
      // A transport timeout can leave the packet in flight. Withdraw even
      // if the send has not completed, but never contact a peer for a
      // rejected permission prompt or a session that got no fix.
      // Do not hold the local map behind a slow network. Coalesce fast
      // responses into the ordinary completion notification.
      _pendingFix = Timer(const Duration(milliseconds: 200), () {
        if (_valid && generation == _generation) notifyListeners();
      });
      confirmed = false;
      _published = true;
      final sendStart = _ticks;
      try {
        final delivered = await publish(
          point,
          () => _valid && generation == _generation && _ticks - sentAt < 15000,
        ).timeout(const Duration(seconds: 14));
        if (!active || generation != _generation) return;
        ready = delivered;
        if (delivered) {
          _lastSent = point;
          _lastSentAt = sentAt;
        }
      } catch (_) {
        ready = false;
      } finally {
        if (active && generation == _generation) {
          _slowMs = (_ticks - sendStart).clamp(0, 12000);
          _failedSends = ready ? 0 : math.min(4, _failedSends + 1);
        }
        _pendingFix?.cancel();
        _generation++;
      }
    } else {
      ready = false;
    }
    if (!_valid) {
      stop();
      return;
    }
    if (point != null || hadPoint) notifyListeners();
    if (active) {
      if (point == null && _misses < 4) _misses++;
      if (point != null && ready) {
        // Count transport time toward the interval. Keep one send in flight.
        final delay = (5000 - (_ticks - started)).clamp(250, 5000);
        _next = Timer(Duration(milliseconds: delay), _readNext);
      } else {
        if (point != null) {
          _waitingForRoute = hasRoute?.call() == false;
          _schedule(
            _slowMs >= 5000 && !_waitingForRoute && _failedSends == 1
                ? 2
                : const [5, 5, 10, 20, 30][_failedSends],
          );
          return;
        }
        // Retry intermittent channel failures within the same bounded
        // window, without increasing the polling rate in a GPS dead zone.
        _schedule(
          _readErrors > 0
              ? const [5, 2, 4, 5, 5][_misses]
              : const [5, 2, 4, 8, 10][_misses],
        );
      }
    }
  }

  void _schedule(int seconds) {
    if (active) _next = Timer(Duration(seconds: seconds), _readNext);
  }

  void _readNext() {
    unawaited(
      _sample().catchError((Object error) {
        if (active) {
          stop();
          failed(
            error is PlatformException && error.code == 'timeout'
                ? 'gpsTimeout'
                : 'gpsUnavailable',
          );
        }
      }),
    );
  }

  Future<void> _stopNative() async {
    try {
      await _gps
          .invokeMethod<void>('liveStop', {'token': _token})
          .timeout(const Duration(seconds: 3));
    } catch (_) {
      // Retry only our own grant; Android ignores obsolete tokens.
      try {
        await _gps
            .invokeMethod<void>('liveStop', {'token': _token})
            .timeout(const Duration(seconds: 3));
      } catch (_) {}
    }
  }

  Future<void> _withdraw() async {
    // A stalled platform channel must not delay the remote withdrawal.
    unawaited(_stopNative());
    if (!_published) return;
    try {
      await publish(null, () => _current?.peer != peer);
    } catch (_) {
      // A peer that missed the stop removes the pin after its 30 s TTL.
    }
  }

  void stop() {
    if (!active) return;
    if (_viewer != null) unfollowLocal(_viewer!);
    _elapsed.stop();
    active = ready = false;
    _generation++;
    _current = null;
    _events.setMethodCallHandler(null);
    _preview = null;
    latest = null;
    _lastSent = null;
    _pendingFix?.cancel();
    _deadline?.cancel();
    _ticker?.cancel();
    _next?.cancel();
    unawaited(_withdraw());
    state.touch();
    notifyListeners();
  }

  @override
  void dispose() {
    stop();
    super.dispose();
  }
}
