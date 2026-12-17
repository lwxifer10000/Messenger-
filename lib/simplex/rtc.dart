import 'dart:async';
import 'package:flutter/services.dart';
import '../util/byte_encoding.dart' show hex, random;

class RtcOptions {
  const RtcOptions.direct() : server = '', user = '', password = '';
  RtcOptions.turn(this.server, this.user, this.password) {
    final parts = server.split(':');
    final port = parts.length == 2 ? int.tryParse(parts.last) : null;
    if (server.length > 255 ||
        port == null ||
        port < 1 ||
        port > 65535 ||
        !RegExp(r'^[0-9]+$').hasMatch(parts.last) ||
        !parts.first.contains('.') ||
        parts.first
            .split('.')
            .any(
              (l) => !RegExp(
                r'^[a-zA-Z0-9](?:[a-zA-Z0-9-]{0,61}[a-zA-Z0-9])?$',
              ).hasMatch(l),
            ) ||
        user.isEmpty ||
        password.isEmpty ||
        user.length > 256 ||
        password.length > 512 ||
        RegExp(r'[\x00-\x1f]').hasMatch(user + password)) {
      throw const FormatException('TURN');
    }
  }
  final String server, user, password;
  bool get relayOnly => server.isNotEmpty;
  Map<String, String> get values =>
      relayOnly ? {'server': server, 'user': user, 'password': password} : {};
}

abstract interface class RtcLink {
  Future<String> start(
    RtcOptions config,
    String? offer,
    void Function(Uint8List) packet,
    void Function(bool) connection,
  );
  Future<void> answer(String sdp);
  Future<bool> send(Uint8List frame);
  Future<void> close();
}

class AndroidRtcLink implements RtcLink {
  static const _channel = MethodChannel('messenger/simplexRtc');
  final _token = hex(random(16));
  final _description = Completer<String>();
  bool _closed = false;
  static AndroidRtcLink? _owner;

  @override
  Future<String> start(
    RtcOptions config,
    String? offer,
    void Function(Uint8List) packet,
    void Function(bool) connection,
  ) async {
    if (_closed) throw StateError('closed');
    _owner = this;
    _channel.setMethodCallHandler((call) async {
      final args = call.arguments as Map;
      if (_closed || args['token'] != _token) return;
      switch (call.method) {
        case 'description':
          if (!_description.isCompleted) {
            _description.complete(args['value'] as String);
          }
        case 'open':
          connection(true);
        case 'failed':
          if (!_description.isCompleted) _description.complete('');
          connection(false);
        case 'packet':
          packet(args['value'] as Uint8List);
      }
    });
    await _channel.invokeMethod<bool>('start', {
      'token': _token,
      'offer': offer,
      if (config.relayOnly) ...{
        'server': 'turns:${config.server}?transport=tcp',
        'user': config.user,
        'password': config.password,
      },
    });
    return _description.future.timeout(const Duration(seconds: 9));
  }

  @override
  Future<void> answer(String sdp) async {
    if (_closed ||
        await _channel.invokeMethod<bool>('answer', {
              'token': _token,
              'sdp': sdp,
            }) !=
            true) {
      throw StateError('rtc');
    }
  }

  @override
  Future<bool> send(Uint8List frame) async {
    if (_closed || frame.isEmpty || frame.length > 60030) return false;
    try {
      return await _channel.invokeMethod<bool>('send', {
            'token': _token,
            'data': frame,
          }) ==
          true;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    if (!_description.isCompleted) _description.complete('');
    if (_owner == this) {
      _owner = null;
      _channel.setMethodCallHandler(null);
    }
    try {
      await _channel.invokeMethod<bool>('close', {'token': _token});
    } catch (_) {}
  }
}
