import 'dart:io';

import 'dart:convert';
import 'dart:async';

import 'package:flutter/services.dart';

import '../util/byte_encoding.dart' show hex, random;

class RtcOptions {
  static const defaultWifiHandover = true;

  const RtcOptions.direct()
    : server = '',
      user = '',
      password = '',
      wifiHandover = false,
      plainTurn = false;
  bool get direct => server.isEmpty;
  Future<Map<String, Object>> resolve() async => values;

  RtcOptions.turn(
    String address,
    this.user,
    this.password, {
    this.wifiHandover = defaultWifiHandover,
  }) : plainTurn = address.startsWith('turn:'),
       server = address.replaceFirst(RegExp(r'^turns?:'), '') {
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
  // Older v1 records only included wifiHandover when it was on.
  // An explicit false must survive saving and reopening either mode.
  factory RtcOptions.fromStored(Map row) {
    for (final flag in ['wifiHandover', 'stun', 'relayOnly', 'plainTurn']) {
      if (row.containsKey(flag) && row[flag] is! bool) {
        throw const FormatException('ICE settings');
      }
    }
    // Upgrade old automatic configurations to TURN only. A direct-only
    // profile has no relay credentials and must be configured again.
    final mode = row['mode'];
    if ((mode != 'turn' && mode != 'auto') ||
        (row.containsKey('relayOnly') &&
            row['relayOnly'] != (mode == 'turn')) ||
        row['server'] is! String ||
        row['user'] is! String ||
        row['password'] is! String) {
      throw const FormatException('ICE settings');
    }
    return RtcOptions.turn(
      row['plainTurn'] == true ? 'turn:${row['server']}' : row['server'],
      row['user'],
      row['password'],
      wifiHandover: row['wifiHandover'] ?? defaultWifiHandover,
    );
  }

  Map<String, Object> toStored() => direct
      ? throw StateError('direct not persisted as relay')
      : {'v': 1, 'mode': 'turn', 'wifiHandover': wifiHandover, ...values};

  final String server, user, password;
  final bool wifiHandover, plainTurn;
  bool get relayOnly => !direct;
  String get address => plainTurn ? 'turn:$server' : server;
  Map<String, Object> get values => direct
      ? const {'direct': true}
      : {
          if (server.isNotEmpty) ...{
            'server': server,
            'user': user,
            'password': password,
            'relayOnly': relayOnly,
            if (plainTurn) 'plainTurn': true,
          },
        };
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
  bool _group = false;
  bool _chat = false, _direct = false;
  AndroidRtcLink.chat() : file = null, _probe = false {
    _chat = true;
  }
  AndroidRtcLink.group() : file = null, _probe = false {
    _group = true;
  }
  AndroidRtcLink() : file = null, _probe = false;
  AndroidRtcLink.file(this.file) : _probe = false;
  AndroidRtcLink._probe() : file = null, _probe = true;
  final bool _probe;
  String? failureStage;
  void Function(String)? onFinalIce;

  Future<void> addFinalIce(String sdp) async {
    if (_closed || onFinalIce == null || !validRtcSdp(sdp, direct: _direct, adaptive: !_chat && file == null)) {
      return;
    }
    try {
      await _channel.invokeMethod<bool>('iceFinal', {
        'token': _token,
        'sdp': sdp,
      });
    } catch (_) {
      // The initial description is self-contained.
    }
  }

  /// Allocate a relay candidate without sending an offer or starting media.
  static Future<bool> checkRelay(RtcOptions options) async {
    if (options.server.isEmpty) return false;
    final forced = options;
    final probe = AndroidRtcLink._probe();
    try {
      final sdp = await probe
          .start(forced, null, (_) {}, (_) {})
          .timeout(const Duration(seconds: 12));
      return validRtcSdp(sdp) &&
          const LineSplitter()
              .convert(sdp)
              .any(
                (line) =>
                    line.startsWith('a=candidate:') &&
                    line.split(' ')[7] == 'relay',
              );
    } catch (_) {
      return false;
    } finally {
      await probe.close();
    }
  }

  final String? file;
  static final _events = <String, void Function(String, Object?)>{};

  @override
  Future<String> start(
    RtcOptions config,
    String? offer,
    void Function(Uint8List) packet,
    void Function(bool) connection,
  ) async {
    if (_closed) throw StateError('closed');
    _direct = config.direct;
    if ((_chat && !_direct) ||
        (offer != null && !validRtcSdp(offer, direct: _direct, adaptive: !_chat && file == null))) {
      throw const FormatException('RTC offer');
    }
    final ice = await config.resolve();
    if (_closed) throw StateError('closed');
    if (_events.isEmpty) {
      _channel.setMethodCallHandler((call) async {
        final args = call.arguments;
        if (args is Map) {
          _events[args['token']]?.call(call.method, args['value']);
        }
      });
    }
    _events[_token] = (method, value) {
      if (_closed) return;
      switch (method) {
        case 'iceFinal':
          if (value is String && validRtcSdp(value, direct: _direct, adaptive: !_chat && file == null)) {
            onFinalIce?.call(value);
          }
        case 'description':
          if (!_description.isCompleted) _description.complete(value as String);
        case 'open':
          connection(true);
        case 'failed':
          failureStage =
              const {'turn', 'gather', 'ice', 'engine', 'sdp'}.contains(value)
              ? value as String
              : 'engine';
          if (!_description.isCompleted) _description.complete('');
          connection(false);
        case 'packet':
          if (file == null && value is Uint8List) packet(value);
      }
    };
    await _channel.invokeMethod<bool>('start', {
      'token': _token,
      'offer': offer,
      ...ice,
      if (file != null) 'file': file,
      if (_probe) 'probe': true,
      if (onFinalIce != null) 'incremental': true,
      if (_group) 'group': true,
      if (_chat) 'chat': true,
    });
    return _description.future.timeout(const Duration(seconds: 11));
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
    if (_closed || frame.isEmpty || frame.length > (_group ? 61000 : 60030)) {
      return false;
    }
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
    _events.remove(_token);
    if (_events.isEmpty) {
      _channel.setMethodCallHandler(null);
    }
    try {
      await _channel.invokeMethod<bool>('close', {'token': _token});
    } catch (_) {}
  }
}

bool _publicCandidate(List<String> fields) {
  final ip = InternetAddress.tryParse(fields[4]);
  final port = int.tryParse(fields[5]);
  if (ip == null ||
      ip.isLinkLocal ||
      ip.isLoopback ||
      ip.isMulticast ||
      fields[4].contains('%') ||
      port == null ||
      port < 1 ||
      port > 65535 ||
      fields.any((v) => const {'raddr', 'rport'}.contains(v.toLowerCase()))) {
    return false;
  }
  final b = ip.rawAddress;
  if (b.length == 16) {
    return (b[0] & 224) == 32 &&
        !(b[0] == 32 && b[1] == 1 && b[2] == 13 && b[3] == 184);
  }
  return b[0] != 0 &&
      b[0] != 10 &&
      b[0] < 224 &&
      !(b[0] == 172 && b[1] >= 16 && b[1] <= 31) &&
      !(b[0] == 192 && b[1] == 168) &&
      !(b[0] == 100 && b[1] >= 64 && b[1] <= 127);
}

bool validRtcSdp(Object? sdp, {bool direct = false, bool adaptive = false}) {
  if (sdp is! String ||
      sdp.length > 8192 ||
      !sdp.startsWith('v=0') ||
      sdp.contains('\x00') ||
      !sdp.contains('a=fingerprint:sha-256 ') ||
      !sdp.contains('a=candidate:')) {
    return false;
  }
  for (final line in const LineSplitter().convert(sdp)) {
    if (line.startsWith('a=candidate:')) {
      final fields = line.split(' ');
      if (fields.length < 8 ||
          fields[2].toLowerCase() != 'udp' ||
          fields[6] != 'typ' ||
          (direct
              ? (!(adaptive ? const {'host', 'prflx', 'srflx', 'relay'} : const {'host', 'prflx'}).contains(fields[7]) ||
                    !_publicCandidate(fields))
              : fields[7] != 'relay')) {
        return false;
      }
    }
  }
  final lines = const LineSplitter()
      .convert(sdp)
      .where((e) => e.startsWith('m='));
  return lines.length == 1 &&
      RegExp(
        r'^m=application [0-9]+ UDP/DTLS/SCTP webrtc-datachannel$',
      ).hasMatch(lines.single);
}
