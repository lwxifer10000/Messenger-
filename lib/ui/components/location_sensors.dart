import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../translations.dart';
import '../ui_request_state.dart';

/// Only a latitude/longitude pair. Never launch arbitrary text from a message.
class ChatPoint {
  const ChatPoint._(this.lat, this.lon, this.accuracy);
  final double lat, lon;
  final int? accuracy;

  static ChatPoint? checked(double lat, double lon, [double? accuracy]) {
    if (!lat.isFinite || !lon.isFinite || lat.abs() > 90 || lon.abs() > 180) {
      return null;
    }
    return ChatPoint._(
      lat,
      lon,
      accuracy != null && accuracy.isFinite && accuracy >= 0
          ? accuracy.ceil()
          : null,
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

  Future<void> open() async {
    final uri = Platform.isAndroid
        ? Uri.parse('$message?q=$coordinates')
        : Uri.https('www.openstreetmap.org', '/', {
            'mlat': lat.toStringAsFixed(5),
            'mlon': lon.toStringAsFixed(5),
          });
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
  Object? _token;

  void cancel() {
    if (_token == null || _owner != _token) return;
    _owner = _token = null;
    unawaited(_command('cancel'));
  }

  Future<({ChatPoint? point, String error})?> read() async {
    if (_owner != null) return (point: null, error: 'gpsUnavailable');
    final token = Object();
    _owner = _token = token;
    ChatPoint? point;
    var error = 'gpsUnavailable';
    try {
      final values = await _location.invokeMethod<Object?>('current');
      if (values case [num lat, num lon, final accuracy]) {
        point = ChatPoint.checked(
          lat.toDouble(),
          lon.toDouble(),
          accuracy is num ? accuracy.toDouble() : null,
        );
      }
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

  void start([ChatPoint? point]) {
    value = null;
    if (_owner != this) {
      _owner?.stop();
      _owner = this;
      _location.setMethodCallHandler((call) async {
        if (_owner != this || call.method != 'heading') return;
        final n = call.arguments;
        value = n is num && n.isFinite ? n.toDouble() % 360 : null;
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
