import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../translations.dart';
import '../ui_request_state.dart';

/// Only a latitude/longitude pair. Never launch arbitrary text from a message.
class ChatPoint {
  const ChatPoint._(this.lat, this.lon, this.accuracy, this.ageMs);
  final int ageMs;
  final double lat, lon;
  final int? accuracy;

  static ChatPoint? checked(
    double lat,
    double lon, [
    double? accuracy,
    int ageMs = 0,
  ]) {
    if (ageMs < 0 || ageMs >= 15000) return null;
    if (!lat.isFinite || !lon.isFinite || lat.abs() > 90 || lon.abs() > 180) {
      return null;
    }
    return ChatPoint._(
      lat,
      lon,
      accuracy != null && accuracy.isFinite && accuracy >= 0
          ? accuracy.ceil()
          : null,
      ageMs,
    );
  }

  static final _pair = RegExp(
    r'^(-?[0-9]{1,3}(?:\.[0-9]{1,12})?), *(-?[0-9]{1,3}(?:\.[0-9]{1,12})?)$',
  );

  static ChatPoint? parse(String? value, {bool clipboard = false}) {
    if (value == null || value.length > 80) return null;
    var input = value.trim();
    if (input.startsWith('geo:')) {
      input = input.substring(4);
    } else if (!clipboard) {
      return null;
    }
    final m = _pair.firstMatch(input);
    if (m == null) return null;
    return checked(double.parse(m[1]!), double.parse(m[2]!));
  }

  String get coordinates =>
      '${lat.toStringAsFixed(5)},${lon.toStringAsFixed(5)}';
  String get message => 'geo:$coordinates';

  // The host and link format are local constants, never supplied by a peer.
  Uri get mapLink => Uri.https('www.openstreetmap.org', '/', {
    'mlat': lat.toStringAsFixed(5),
    'mlon': lon.toStringAsFixed(5),
  });
  Uri get appLink => Uri.parse('geo:$coordinates?q=$coordinates');
  Future<void> openApp() => _launch(appLink);
  Future<void> open() => _launch(mapLink);
  Future<void> _launch(Uri uri) async {
    try {
      if (await launchUrl(uri, mode: LaunchMode.externalApplication)) return;
    } catch (_) {}
    toast(t('noMapApp'));
  }
}

const _location = MethodChannel('messenger/chat_location');

Future<void> _command(String name, [Map<String, double>? value]) async {
  try {
    await _location.invokeMethod<Object?>(name, value);
  } on PlatformException {
    // The compass is optional. Its absence keeps the dial north-up.
  } on MissingPluginException {
    return;
  }
}

/// One foreground request at a time. Only the owner may cancel it.
class GpsRequest {
  static Object? _owner;
  Completer<Object?>? _abort;
  Object? _token;
  int _failures = 0;

  // A transient failure should not require another tap. Limit automatic
  // retries and never repeat a permission prompt or a disabled-provider error.
  Duration? retryDelay(String? error) {
    if (error != 'gpsUnavailable' && error != 'gpsTimeout') {
      _failures = 0;
      return null;
    }
    if (_failures >= 3) return null;
    return Duration(seconds: 5 << _failures++);
  }

  void cancel() {
    _failures = 0;
    if (_token == null || _owner != _token) return;
    _owner = _token = null;
    _abort?.complete(null);
    _abort = null;
    unawaited(_command('cancel'));
  }

  Future<({ChatPoint? point, String error})?> read({
    bool chatPoint = false,
    bool radar = false,
  }) async {
    if (_owner != null) return (point: null, error: 'gpsUnavailable');
    final token = Object();
    _owner = _token = token;
    ChatPoint? point;
    var error = 'gpsUnavailable';
    final abort = _abort = Completer<Object?>();
    try {
      final values = await Future.any<Object?>([
        _location.invokeMethod<Object?>(
          'current',
          chatPoint || radar
              ? {if (chatPoint) 'chatPoint': true, if (radar) 'radar': true}
              : null,
        ),
        abort.future,
      ]).timeout(const Duration(seconds: 45));
      if (values case [num lat, num lon, num accuracy, ...final age]
          when accuracy.isFinite &&
              accuracy > 0 &&
              (age.isEmpty || radar && age.length == 1 && age.first is int)) {
        point = ChatPoint.checked(
          lat.toDouble(),
          lon.toDouble(),
          accuracy.toDouble(),
          age.isEmpty ? 0 : age.first as int,
        );
      }
    } on TimeoutException {
      if (_owner == token) unawaited(_command('cancel'));
      error = 'gpsTimeout';
    } on PlatformException catch (e) {
      error = switch (e.code) {
        'disabled' => 'gpsDisabled',
        'timeout' => 'gpsTimeout',
        'permission' => 'gpsPermission',
        _ => 'gpsUnavailable',
      };
    } on MissingPluginException {
      error = 'gpsUnavailable';
    } finally {
      if (_owner == token) _owner = null;
      if (_abort == abort) _abort = null;
    }
    if (_token != token) return null;
    _token = null;
    return (point: point, error: error);
  }
}

/// Magnetic north without location, true north with the current GPS fix.
class LocalCompass extends ValueNotifier<double?> {
  LocalCompass() : super(null);
  static LocalCompass? _owner;
  Timer? _expiry;
  bool get active => _owner == this;

  void start([ChatPoint? point]) {
    _expiry?.cancel();
    value = null;
    if (_owner != this) {
      _owner?.stop();
      _owner = this;
      _location.setMethodCallHandler((call) async {
        if (_owner != this || call.method != 'heading') return;
        _expiry?.cancel();
        final n = call.arguments;
        if (n is! num || !n.isFinite) {
          value = null;
          return;
        }
        // Some devices stop delivering sensor events without reporting an
        // accuracy change. Do not leave an old direction on the dial.
        _expiry = Timer(const Duration(seconds: 2), () => value = null);
        value = n.toDouble() % 360;
      });
    }
    unawaited(
      _command(
        'startCompass',
        point == null ? null : {'lat': point.lat, 'lon': point.lon},
      ),
    );
  }

  void stop() {
    if (_owner != this) return;
    _owner = null;
    _expiry?.cancel();
    _location.setMethodCallHandler(null);
    unawaited(_command('stopCompass'));
    value = null;
  }

  @override
  void dispose() {
    stop();
    super.dispose();
  }
}

/// Foreground-only local positions. A stale event cannot reach a new radar.
class RadarStream {
  int _failures = 0;
  void resetRetry() => _failures = 0;
  Duration nextRetry() {
    const delays = [2, 4, 8, 16, 30];
    final delay = delays[_failures];
    if (_failures < delays.length - 1) _failures++;
    return Duration(seconds: delay);
  }

  static const _events = MethodChannel('messenger/radar_gps');
  static int _next = 0;
  static String? _owner;
  String? _token;

  Future<bool> start(
    ValueChanged<ChatPoint?> update, {
    bool map = false,
    String? live,
  }) async {
    stop();
    final id = (++_next).toString();
    _owner = _token = id;
    _events.setMethodCallHandler((call) async {
      if (_owner != id || _token != id) return;
      if (call.method == 'disabled' && call.arguments == id) {
        update(null);
      } else if (call.arguments
          case [String token, num lat, num lon, num accuracy, ...final age]
          when call.method == 'position' &&
              (age.isEmpty || age.length == 1 && age.first is int) &&
              token == id &&
              accuracy.isFinite &&
              accuracy > 0) {
        final point = ChatPoint.checked(
          lat.toDouble(),
          lon.toDouble(),
          accuracy.toDouble(),
          age.isEmpty ? 0 : age.first as int,
        );
        if (point != null) update(point);
      }
    });
    try {
      return await _location.invokeMethod<bool>('radarStart', {
            'token': id,
            if (map) 'map': true,
            'live': ?live,
          }) ==
          true;
    } on PlatformException {
      return false;
    } on MissingPluginException {
      return false;
    }
  }

  void stop() {
    final id = _token;
    if (id == null) return;
    _token = null;
    if (_owner == id) {
      _owner = null;
      _events.setMethodCallHandler(null);
    }
    unawaited(_end(id));
  }

  Future<void> _end(String id) async {
    try {
      await _location.invokeMethod<void>('radarStop', {'token': id});
    } on PlatformException {
      return;
    } on MissingPluginException {
      return;
    }
  }
}
