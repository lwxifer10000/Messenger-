import 'dart:async';

import 'package:flutter/services.dart';

/// The complete WebRTC description travels over the encrypted Messenger
/// call channel. Android gathers and checks numeric ICE candidates before
/// releasing the description. TURN credentials stay on this device.
const directTag = 247;
const _offer = 1, _answer = 2, _ack = 4, _pulse = 5, _stop = 6;
const _requestVideo = 7, _starting = 8, _startFailed = 9;

/// Lives for the whole call, including native transport replacements.
class DirectStarts {
  int _next = 0;
  int _lastPeer = -1;
}

class DirectConfig {
  const DirectConfig({required this.lan, this.ice = const {}, this.resolveIce});
  final Future<Map<String, Object>> Function()? resolveIce;
  final bool lan;
  final Map<String, Object> ice;
}

class DirectPacket {
  const DirectPacket(this.kind, this.serial, this.id, this.parts);
  final int kind, serial, id;
  final List<Uint8List> parts;

  Uint8List encode() {
    if (kind < 1 ||
        kind > 2 ||
        serial < 1 ||
        serial > 65535 ||
        parts.isEmpty ||
        parts.length > 1 ||
        parts.any((b) => b.isEmpty || b.length > 16384)) {
      throw const FormatException('WebRTC control');
    }
    final length = parts.fold<int>(12, (sum, part) => sum + 2 + part.length);
    if (length > 32768) throw const FormatException('WebRTC size');
    final bytes = Uint8List(length)
      ..[0] = directTag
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

  static DirectPacket? read(Uint8List bytes) {
    if (bytes.length < 15 ||
        bytes.length > 32768 ||
        bytes[0] != directTag ||
        bytes[1] < 1 ||
        bytes[1] > 2) {
      return null;
    }
    final view = ByteData.sublistView(bytes);
    final serial = view.getUint16(2);
    if (serial == 0) return null;
    final parts = <Uint8List>[];
    var at = 12;
    while (at < bytes.length) {
      if (at + 2 > bytes.length || parts.isNotEmpty) {
        return null;
      }
      final n = view.getUint16(at);
      at += 2;
      if (n == 0 || n > 16384 || at + n > bytes.length) return null;
      parts.add(Uint8List.sublistView(bytes, at, at + n));
      at += n;
    }
    return DirectPacket(bytes[1], serial, view.getInt64(4), parts);
  }
}

/// Retry timing for the encrypted control link only. Media has its own
/// congestion controller in WebRTC. Never time a retransmitted packet:
/// its ACK may still correspond to an earlier attempt.
class DirectSignalTiming {
  DirectSignalTiming({required this.lan});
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
class DirectCall {
  DirectCall({
    required this.config,
    required this.token,
    required this.caller,
    required this.send,
    required this.event,
    this.localOnDemand = false,
    this.scopedAck = true,
    this.scopedControl = false,
    this.starts,
    this.retiredOffers = const {},
    this.canResume,
    this.channel = const MethodChannel('messenger/directRtc'),
  }) : _attempt = starts == null ? 0 : starts._next++;
  final DirectConfig config;
  final String token;
  final bool caller;
  final Future<bool> Function(Uint8List) send;
  final void Function(String, Object?) event;
  final MethodChannel channel;
  final bool localOnDemand;
  final bool scopedAck, scopedControl;
  final DirectStarts? starts;
  final int _attempt;
  int? _peerAttempt;
  final bool Function()? canResume;
  final Set<int> retiredOffers;
  int? get offerId => _session;
  bool _started = false;
  bool get started => _started;
  bool closed = false, connected = false;
  bool _delivering = false;
  int _serial = 0, _seen = 0, _latestPulse = -1;
  int? _session;
  int _ticks = 0, _quiet = 0;
  late final _timing = DirectSignalTiming(lan: config.lan);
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
    var ice = config.ice;
    if (!config.lan && config.resolveIce != null) {
      try {
        ice = await config.resolveIce!();
      } catch (_) {
        if (!closed) fail();
        return;
      }
      if (closed) return;
    }
    channel.setMethodCallHandler(onNative);
    if (localOnDemand && !caller && _session == null) {
      _wakeCaller();
    } else if (starts != null && _session == null) {
      _startup(_starting, _attempt);
    }
    if (!await _invoke('start', {
      'caller': caller,
      'lan': config.lan,
      if (!config.lan) ...ice,
    })) {
      fail();
    }
  }

  // Only the original caller makes an offer, even for simultaneous taps.
  // A request negotiates transport and never grants camera access.
  void _startup(int kind, int id) {
    final packet = Uint8List(6)
      ..[0] = directTag
      ..[1] = kind;
    ByteData.sublistView(packet).setUint32(2, id);
    unawaited(send(packet).catchError((_) => false));
  }

  void _wakeCaller() {
    if (starts != null) {
      _startup(_requestVideo, _attempt);
      return;
    }
    unawaited(
      send(Uint8List.fromList([directTag, _requestVideo]))
          .catchError((_) => false),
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
          if (!ok) fail(stage: 'signal');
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
        fail(stage: data is String ? data : null);
        return false;
      case 'mediaRoute':
        // ICE can select an adapter before the connected event.
        if (!const {null, 'mobile', 'wifi', 'vpn', 'ethernet'}.contains(data)) {
          return false;
        }
      case 'viaTurn':
        if (data is! bool) return false;
      case 'voiceStats':
      case 'videoStats':
        if (!connected || data is! Map) return false;
      case 'mediaStall':
        if (!connected || data is! int || data < 6000) return false;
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
    final parts = (data['parts'] as List).cast<Uint8List>();
    final packet = DirectPacket(kind, ++_serial, id, parts).encode();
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
    if (closed || b.length < 2 || b.first != directTag) return false;
    final kind = b[1];
    final history = starts;
    if (history != null &&
        (kind == _requestVideo || kind == _starting || kind == _startFailed)) {
      if (b.length != 6) return false;
      final id = ByteData.sublistView(b).getUint32(2);
      if (kind == _startFailed) {
        // The local offer can race a peer's native startup failure.
        // Once the peer has signalled, only session-scoped stops apply.
        if (!_started ||
            id != _attempt ||
            connected ||
            _seen != 0 ||
            _delivering) {
          return false;
        }
        fail(notify: false, stage: 'peer');
        return true;
      }
      if (kind == _requestVideo && !caller) return false;
      if (id <= history._lastPeer) return false;
      history._lastPeer = id;
      // Remember late requests even when this connection is already up.
      if (_session != null || connected) return false;
      _peerAttempt = id;
      if (kind == _requestVideo && localOnDemand && !_started) {
        unawaited(start());
      }
      return true;
    }
    if (localOnDemand &&
        caller &&
        !_started &&
        kind == _requestVideo &&
        b.length == 2) {
      unawaited(start());
      return true;
    }
    if (!_started && !(localOnDemand && !caller && kind == _offer)) {
      return false;
    }
    if (kind == _pulse || kind == _stop) {
      if (b.length != (scopedControl ? 10 : 2)) return false;
      if (scopedControl &&
          (_session == null ||
              ByteData.sublistView(b).getInt64(2) != _session)) {
        return false;
      }
      if (kind == _stop) {
        fail(notify: false, stage: 'peer');
      } else {
        if (seq <= _latestPulse) return false;
        _latestPulse = seq;
        _quiet = 0;
      }
      return true;
    }
    if (kind == _ack) {
      if (b.length != (scopedAck ? 12 : 4)) return false;
      if (scopedAck && ByteData.sublistView(b).getInt64(4) != _session) {
        return false;
      }
      final pending = _wait;
      if (pending == null ||
          pending.isCompleted ||
          ByteData.sublistView(b).getUint16(2) != _serial) {
        return false;
      }
      pending.complete(true);
      return true;
    }
    final packet = DirectPacket.read(b);
    if (packet == null ||
        retiredOffers.contains(packet.id) ||
        packet.serial > _seen + 1 ||
        packet.serial < _seen) {
      return false;
    }
    if (packet.serial == _seen) {
      if (_seen > 0 && packet.id == _session) _confirm(_seen);
      return false;
    }
    if (_delivering) return false;
    if (kind == _offer) {
      if (caller || _session != null) return false;
      _session = packet.id;
    } else if (_session != packet.id || kind == _answer && !caller) {
      return false;
    }
    if (!_started) unawaited(start());
    _delivering = true;
    unawaited(_deliver(packet));
    return true;
  }

  Future<void> _deliver(DirectPacket packet) async {
    if (!await _invoke('signal', {
      'kind': packet.kind,
      'id': packet.id,
      'parts': packet.parts,
    })) {
      fail();
    } else if (!closed) {
      _seen = packet.serial;
      _delivering = false;
      _confirm(packet.serial);
    }
  }

  void _confirm(int n) {
    // Serial numbers restart on media recovery within the same call.
    final ack = Uint8List(scopedAck ? 12 : 4)
      ..[0] = directTag
      ..[1] = _ack;
    final view = ByteData.sublistView(ack)..setUint16(2, n);
    if (scopedAck) view.setInt64(4, _session!);
    unawaited(send(ack).catchError((_) => false));
  }

  // Older peers have no offer id on these two control frames.
  void _control(int kind) {
    final id = _session;
    if (scopedControl && id == null) return;
    final packet = Uint8List(scopedControl ? 10 : 2)
      ..[0] = directTag
      ..[1] = kind;
    if (scopedControl) ByteData.sublistView(packet).setInt64(2, id!);
    unawaited(send(packet).catchError((_) => false));
  }

  void tick() {
    if (closed || !_started) return;
    if (!connected && ++_ticks >= (config.lan ? 18 : 30) ||
        connected && ++_quiet > 6) {
      fail(
        stage: connected
            ? 'ice'
            : _session == null
            ? 'signal'
            : 'ice',
      );
      return;
    }
    if (localOnDemand && !caller && _session == null) {
      _wakeCaller();
    } else {
      _control(_pulse);
    }
  }

  Future<bool> camera(bool on, bool front) async =>
      !closed &&
      connected &&
      await _invoke('camera', {'on': on, 'front': front});

  void fail({bool notify = true, String? stage}) {
    if (closed) return;
    // An ICE failure is local to this transport. Sending a session-wide
    // stop would clear the peer's camera request during the repair.
    final moving = connected && stage == 'ice' && canResume?.call() == true;
    if (notify && _started && !moving) {
      if (starts != null && _session == null) {
        // Only the initial attempt has a known shared number before
        // hearing from the peer. Never guess a replacement's number.
        final target = _peerAttempt ?? (_attempt == 0 ? 0 : null);
        if (target != null) _startup(_startFailed, target);
      } else {
        _control(_stop);
      }
    }
    close();
    event('failed', stage);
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
