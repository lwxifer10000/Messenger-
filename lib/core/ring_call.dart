import 'dart:async';
import 'dart:convert';
import 'dart:io' show InternetAddress;

import 'package:flutter/services.dart';

/// The control envelope travels inside the existing authenticated call. Only
/// opaque RingRTC offers, answers, and ICE updates cross the wire. Device
/// identity keys and TURN credentials always come from local storage.
const ringTag = 246;
const _offer = 1, _answer = 2, _ice = 3, _ack = 4, _pulse = 5, _stop = 6;
const _requestVideo = 7;

class RingConfig {
  const RingConfig(
    this.local,
    this.peer, {
    required this.lan,
    this.turn = const {},
  });
  final Uint8List local, peer;
  final bool lan;
  final Map<String, String> turn;
}

/// RingRTC v4 IceCandidate.added_V3.sdp. Fail closed on unknown fields for
/// LAN calls. No DNS lookups, server-reflexive or public interface addresses.
bool lanCandidate(Uint8List bytes, {bool linkLocalV6 = false}) {
  if (bytes.length > 2048) return false;
  var pos = 0;
  bool envelope(int tag) {
    if (pos >= bytes.length || bytes[pos++] != tag) return false;
    var n = 0;
    for (var shift = 0; shift <= 14 && pos < bytes.length; shift += 7) {
      final b = bytes[pos++];
      n |= (b & 127) << shift;
      if (b < 128) return n == bytes.length - pos;
    }
    return false;
  }

  if (!envelope(18) || !envelope(10)) return false;
  final raw = ascii.decode(bytes.sublist(pos), allowInvalid: true);
  final s = raw.endsWith('\r\n') ? raw.substring(0, raw.length - 2) : raw;
  if (!RegExp(r'^[ -~]+$').hasMatch(s)) return false;
  final parts = s.split(' ');
  if (parts.length < 8 ||
      !RegExp(r'^(a=)?candidate:[^ ]+$').hasMatch(parts[0]) ||
      parts[1] != '1' ||
      parts[2].toLowerCase() != 'udp' ||
      !RegExp(r'^[0-9]{1,5}$').hasMatch(parts[5]) ||
      int.parse(parts[5]) < 1 ||
      int.parse(parts[5]) > 65535 ||
      parts[6] != 'typ' ||
      parts[7] != 'host' ||
      parts.any(
        (p) => p.toLowerCase() == 'raddr' || p.toLowerCase() == 'rport',
      )) {
    return false;
  }
  final host = parts[4];
  if (linkLocalV6 &&
      host.contains(':') &&
      RegExp(r'^[0-9a-fA-F:]+$').hasMatch(host)) {
    // Wi-Fi Aware uses FE80::/64. Do not send interface names or indices,
    // globally routable addresses, IPv4-mapped hosts or DNS names.
    final ip = InternetAddress.tryParse(host)?.rawAddress;
    return ip != null &&
        ip.length == 16 &&
        ip[0] == 0xfe &&
        ip[1] == 0x80 &&
        ip.skip(2).take(6).every((b) => b == 0) &&
        ip.skip(8).any((b) => b != 0);
  }
  final ip = host.split('.');
  if (ip.length != 4 ||
      ip.any(
        (n) =>
            !RegExp(r'^(0|[1-9][0-9]{0,2})$').hasMatch(n) || int.parse(n) > 255,
      )) {
    return false;
  }
  return ip[0] == '10' ||
      ip[0] == '192' && ip[1] == '168' ||
      ip[0] == '172' && int.parse(ip[1]) >= 16 && int.parse(ip[1]) <= 31 ||
      ip[0] == '169' && ip[1] == '254';
}

class RingPacket {
  const RingPacket(this.kind, this.serial, this.id, this.parts);
  final int kind, serial, id;
  final List<Uint8List> parts;

  Uint8List encode() {
    if (kind < 1 ||
        kind > 3 ||
        serial < 1 ||
        serial > 65535 ||
        parts.isEmpty ||
        parts.length > (kind == _ice ? 32 : 1) ||
        parts.any((b) => b.isEmpty || b.length > 16384)) {
      throw const FormatException('RingRTC control');
    }
    final length = parts.fold<int>(12, (sum, part) => sum + 2 + part.length);
    if (length > 32768) throw const FormatException('RingRTC size');
    final bytes = Uint8List(length)
      ..[0] = ringTag
      ..[1] = kind;
    final view = ByteData.sublistView(bytes)
      ..setUint16(2, serial)
      ..setInt64(4, id);
    var at = 12;
    for (final item in parts) {
      view.setUint16(at, item.length);
      at += 2;
      bytes.setRange(at, at + item.length, item);
      at += item.length;
    }
    return bytes;
  }

  static RingPacket? read(Uint8List bytes) {
    if (bytes.length < 15 ||
        bytes.length > 32768 ||
        bytes[0] != ringTag ||
        bytes[1] < 1 ||
        bytes[1] > 3) {
      return null;
    }
    final view = ByteData.sublistView(bytes);
    final serial = view.getUint16(2);
    if (serial == 0) return null;
    final parts = <Uint8List>[];
    var at = 12;
    while (at < bytes.length) {
      if (at + 2 > bytes.length ||
          parts.length >= (bytes[1] == _ice ? 32 : 1)) {
        return null;
      }
      final n = view.getUint16(at);
      at += 2;
      if (n == 0 || n > 16384 || at + n > bytes.length) return null;
      parts.add(Uint8List.sublistView(bytes, at, at + n));
      at += n;
    }
    return RingPacket(bytes[1], serial, view.getInt64(4), parts);
  }
}

/// Retry timing for the encrypted control link only. Media has its own
/// congestion controller in RingRTC. Never time a retransmitted packet:
/// its ACK may still correspond to an earlier attempt.
class RingSignalTiming {
  RingSignalTiming({required this.lan});
  final bool lan;
  int? _roundTrip;
  int _deviation = 0;

  void sample(int ms) {
    final old = _roundTrip;
    _deviation = old == null
        ? ms ~/ 2
        : (3 * _deviation + (old - ms).abs()) ~/ 4;
    _roundTrip = old == null ? ms : (7 * old + ms) ~/ 8;
  }

  Duration wait(int attempt) {
    final estimate = _roundTrip;
    final first = estimate == null
        ? (lan ? 160 : 450)
        : (estimate + 4 * _deviation).clamp(lan ? 140 : 350, 1000);
    // Keep at least the previous 3250 ms total budget on a fast LAN.
    final floor = switch (attempt) {
      0 => 0,
      4 when first < 350 => 950 + 350 - first,
      _ => 350 + 150 * attempt,
    };
    return Duration(milliseconds: first < floor ? floor : first);
  }
}

/// One session per accepted call. The native sender advances its signaling
/// queue only after the peer confirms a complete, validated message.
class RingCall {
  RingCall({
    required this.config,
    required this.token,
    required this.caller,
    required this.send,
    required this.event,
    this.localOnDemand = false,
    this.channel = const MethodChannel('messenger/ringrtc'),
  });
  final RingConfig config;
  final String token;
  final bool caller;
  final Future<bool> Function(Uint8List) send;
  final void Function(String, Object?) event;
  final MethodChannel channel;
  final bool localOnDemand;
  bool _started = false;
  bool get started => _started;
  bool _allowedIce(Uint8List b) =>
      lanCandidate(b, linkLocalV6: localOnDemand && config.lan);
  bool closed = false, connected = false;
  int _serial = 0, _seen = 0, _latestPulse = -1;
  int? _session;
  int _ticks = 0, _quiet = 0;
  late final _timing = RingSignalTiming(lan: config.lan);
  Completer<bool>? _wait;
  Future<bool> _invoke(
    String method, [
    Map<String, Object?> args = const {},
  ]) async {
    try {
      return await channel
              .invokeMethod<bool>(method, {'token': token, ...args})
              .timeout(const Duration(seconds: 3)) ==
          true;
    } catch (_) {
      return false;
    }
  }

  Future<void> start() async {
    if (closed || _started) return;
    _started = true;
    channel.setMethodCallHandler(onNative);
    if (localOnDemand && !caller && _session == null) _wakeCaller();
    if (!await _invoke('start', {
      'caller': caller,
      'local': config.local,
      'peer': config.peer,
      'lan': config.lan,
      if (!config.lan) ...config.turn,
    })) {
      fail();
    }
  }

  // Only the original caller makes an offer, even for simultaneous taps.
  // A request negotiates transport and never grants camera access.
  void _wakeCaller() {
    unawaited(
      send(
        Uint8List.fromList([ringTag, _requestVideo]),
      ).catchError((_) => false),
    );
  }

  Future<Object?> onNative(MethodCall call) async {
    final args = call.arguments;
    if (closed || args is! Map || args['token'] != token) return false;
    final data = args['data'];
    switch (call.method) {
      case 'signal':
        try {
          final ok = await _signal(data as Map);
          if (!ok) fail();
          return ok;
        } catch (_) {
          fail();
          return false;
        }
      case 'connected':
        if (connected) return true;
        connected = true;
        _quiet = 0;
      case 'failed':
        fail();
        return false;
      case 'mediaRoute':
        // ICE can select an adapter before the connected event.
        if (!const {null, 'mobile', 'wifi', 'vpn', 'ethernet'}.contains(data)) {
          return false;
        }
      case 'uploadLimited':
        if (!connected || data is! bool) return false;
      case 'frame':
      case 'remoteOff':
      case 'cameraOff':
      case 'cameraError':
      case 'reconnecting':
        if (!connected) return false;
      default:
        return false;
    }
    event(call.method, data);
    return true;
  }

  Future<bool> _signal(Map data) async {
    final kind = data['kind'] as int;
    final id = data['id'] as int;
    if (_wait != null || (_session != null && _session != id)) return false;
    if (kind == _offer && caller && _session == null) {
      _session = id;
    } else if (_session != id || kind == _offer || kind == _answer && caller) {
      return false;
    }
    var parts = (data['parts'] as List).cast<Uint8List>();
    if (kind == _ice && config.lan) {
      parts = parts.where(_allowedIce).toList();
      if (parts.isEmpty) return true;
    }
    final packet = RingPacket(kind, ++_serial, id, parts).encode();
    final pending = _wait = Completer<bool>();
    final elapsed = Stopwatch()..start();
    try {
      for (var i = 0; i < 5 && !closed; i++) {
        // Each attempt is sealed again with a fresh Messenger sequence.
        unawaited(send(packet).catchError((_) => false));
        if (await pending.future.timeout(
          _timing.wait(i),
          onTimeout: () => false,
        )) {
          if (i == 0) _timing.sample(elapsed.elapsedMilliseconds);
          return true;
        }
      }
      return false;
    } finally {
      _wait = null;
    }
  }

  bool receive(int seq, Uint8List b) {
    if (closed || b.length < 2 || b.first != ringTag) return false;
    final kind = b[1];
    if (localOnDemand &&
        config.lan &&
        caller &&
        !_started &&
        kind == _requestVideo &&
        b.length == 2) {
      unawaited(start());
      return true;
    }
    if (!_started &&
        !(localOnDemand && config.lan && !caller && kind == _offer)) {
      return false;
    }
    if (kind == _pulse && b.length == 2 && seq > _latestPulse) {
      _latestPulse = seq;
      _quiet = 0;
      return true;
    }
    if (kind == _stop && b.length == 2) {
      fail(notify: false);
      return true;
    }
    if (kind == _ack && b.length == 4) {
      final pending = _wait;
      if (pending == null ||
          pending.isCompleted ||
          ByteData.sublistView(b).getUint16(2) != _serial) {
        return false;
      }
      pending.complete(true);
      return true;
    }
    final packet = RingPacket.read(b);
    if (packet == null || packet.serial > _seen + 1 || packet.serial < _seen) {
      return false;
    }
    if (packet.serial == _seen) {
      if (packet.id == _session) _confirm(_seen);
      return false;
    }
    if (kind == _offer) {
      if (caller || _session != null) return false;
      _session = packet.id;
    } else if (_session != packet.id || kind == _answer && !caller) {
      return false;
    }
    if (kind == _ice && config.lan && !packet.parts.every(_allowedIce)) {
      return false;
    }
    if (!_started) unawaited(start());
    _seen = packet.serial;
    unawaited(_deliver(packet));
    return true;
  }

  Future<void> _deliver(RingPacket packet) async {
    if (!await _invoke('signal', {
      'kind': packet.kind,
      'id': packet.id,
      'parts': packet.parts,
    })) {
      fail();
    } else if (!closed) {
      _confirm(packet.serial);
    }
  }

  void _confirm(int n) {
    unawaited(send(Uint8List.fromList([ringTag, _ack, n >> 8, n & 255])));
  }

  void tick() {
    if (closed || !_started) return;
    if (!connected && ++_ticks >= 18 || connected && ++_quiet > 6) {
      fail();
      return;
    }
    if (localOnDemand && !caller && _session == null) {
      _wakeCaller();
    } else {
      unawaited(
        send(Uint8List.fromList([ringTag, _pulse])).catchError((_) => false),
      );
    }
  }

  Future<bool> camera(bool on, bool front) async =>
      !closed &&
      connected &&
      await _invoke('camera', {'on': on, 'front': front});

  void fail({bool notify = true}) {
    if (closed) return;
    if (notify && _started) {
      unawaited(
        send(Uint8List.fromList([ringTag, _stop])).catchError((_) => false),
      );
    }
    close();
    event('failed', null);
  }

  void close() {
    if (closed) return;
    closed = true;
    if (!_started) return;
    final pending = _wait;
    if (pending != null && !pending.isCompleted) pending.complete(false);
    channel.setMethodCallHandler(null);
    unawaited(_invoke('end'));
  }
}
