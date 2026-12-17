import 'dart:async';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' as c;
import '../crypto/database_vault.dart';
import '../util/byte_encoding.dart';
import '../util/js_compat.dart' as js;
import 'mqtt_relay.dart';

typedef RelayReceiver =
    Future<bool> Function(
      String id,
      Uint8List envelope,
      bool Function() active,
    );

enum RelayStatus { off, offline, switching, connecting, retry, waiting, online }

enum InternetPath { unknown, none, wifi, mobile, vpn, other }

/// A TLS socket is shared only by contacts on the same configured endpoint.
/// Each contact and direction uses a separate opaque topic and envelope key.
class InternetRoutes {
  InternetRoutes({
    required this.receive,
    this.receiveCall,
    this.receiveMedia,
    required this.wake,
    required this.changed,
    this.dial = MqttRelay.connect,
    this.switchDelay = const Duration(milliseconds: 650),
    this.receiptTimeout = const Duration(seconds: 12),
  });
  final RelayReceiver receive;
  final RelayReceiver? receiveCall;
  final Future<void> Function(
    String id,
    Uint8List packet,
    bool Function() active,
  )?
  receiveMedia;
  final void Function(String) wake;
  final void Function() changed;
  final RelayDial dial;
  final Duration receiptTimeout;
  final _brokers = <String, _Broker>{};
  final _preferred = <String, _Peer>{};
  final _routes = <String, List<_Peer>>{};
  bool _closed = false;
  bool _background = false;

  void visibilityChanged(Map<String, Object?> event) {
    final hidden = event['background'];
    if (_closed || hidden is! bool || hidden == _background) return;
    _background = hidden;
    final away = event['awayMs'];
    if (hidden || !_ready || away is! int || away < 15000) return;
    for (final broker in _brokers.values) {
      broker.resume();
    }
  }

  final Duration switchDelay;
  Timer? _switch;
  int _generation = -1;
  int get generation => _generation;
  bool _validated = true;
  bool get validated => _validated;
  InternetPath _path = InternetPath.unknown;
  InternetPath get path => _path;
  bool _radioOnly = false;
  bool get radioOnly => _radioOnly;
  bool get _offline => _radioOnly || _path == InternetPath.none;
  bool get _ready => !_closed && !_offline && _switch == null;

  // Android can replace one Wi-Fi network with another of the same kind.
  // Never reuse sockets, presence or receipts across these generations.
  void networkChanged(Map<String, Object?> event) {
    final g = event['generation'], kind = event['kind'];
    if (_closed || g is! int || g <= _generation) return;
    final path = InternetPath.values.where((k) => k.name == kind).firstOrNull;
    if (path == null) return;
    _generation = g;
    _validated = event['validated'] != false || path == InternetPath.unknown;
    _path = path;
    _rebind();
  }

  void restrictToRadio(bool enabled) {
    if (_closed || _radioOnly == enabled) return;
    _radioOnly = enabled;
    _rebind();
  }

  void _rebind() {
    _preferred.clear();
    _switch?.cancel();
    _switch = null;
    for (final broker in _brokers.values) {
      broker.stop();
      broker._failures = 0;
    }
    if (!_offline && _brokers.isNotEmpty) {
      _switch = Timer(switchDelay, () {
        _switch = null;
        if (!_ready) return;
        for (final broker in _brokers.values) {
          broker.schedule();
        }
        changed();
      });
    }
    changed();
  }

  Set<String> get onlineContacts => {
    for (final id in _routes.keys)
      if (status(id) == RelayStatus.online) id,
  };

  List<String> addresses(String id) => [
    for (final p in _routes[id] ?? const <_Peer>[]) p.broker.address.toString(),
  ];
  RelayStatus status(String id) {
    final paths = _routes[id];
    if (paths == null) return RelayStatus.off;
    if (_offline) return RelayStatus.offline;
    if (_switch != null) return RelayStatus.switching;
    if (paths.any((p) => p.online)) return RelayStatus.online;
    if (paths.any((p) => p.broker.wire != null)) return RelayStatus.waiting;
    if (paths.any((p) => p.broker.retry != null)) return RelayStatus.retry;
    return RelayStatus.connecting;
  }

  void configure(
    String id,
    List<RelayAddress> endpoints,
    Uint8List seed, {
    required bool first,
    bool calls = false,
  }) {
    if (_closed) return;
    _preferred.remove(id);
    final changedBrokers = <_Broker>{};
    for (final peer in _routes.remove(id) ?? const <_Peer>[]) {
      final broker = peer.broker;
      broker.peers.remove(peer.inTopic);
      peer.reset();
      changedBrokers.add(broker);
    }
    for (final address in endpoints) {
      final broker = _brokers.putIfAbsent(
        address.toString(),
        () => _Broker(this, address),
      );
      final p = _Peer(id, broker, seed, first, calls);
      broker.peers[p.inTopic] = p;
      (_routes[id] ??= []).add(p);
      changedBrokers.add(broker);
    }
    for (final b in changedBrokers) {
      b.stop();
      if (b.peers.isEmpty) {
        _brokers.remove(b.address.toString());
      } else {
        b.schedule();
      }
    }
    changed();
  }

  bool callsEnabled(String id) => _routes[id]?.firstOrNull?.calls == true;
  bool callReady(String id) =>
      _ready && (_routes[id]?.any((p) => p.callReady) ?? false);

  // Compare only paths with authenticated presence. Coarse latency bands
  // avoid swapping brokers due to small scheduling differences.
  List<_Peer> _ranked(String id) {
    final paths = _routes[id] ?? const <_Peer>[];
    final result = paths.where((p) => p.online).toList();
    result.sort((a, b) {
      final quality = a.cost.compareTo(b.cost);
      return quality != 0
          ? quality
          : paths.indexOf(a).compareTo(paths.indexOf(b));
    });
    return result;
  }

  String? bestRelay(String id) =>
      _ranked(id).firstOrNull?.broker.address.toString();
  bool automatic(String id) => publicMqttPool(addresses(id));

  Iterable<_Peer> _callPaths(String id) sync* {
    final best = _preferred[id];
    if (best != null && best.callReady) yield best;
    for (final p in _ranked(id)) {
      if (p != best && p.callReady) yield p;
    }
  }

  bool hdReady(String id) => _callPaths(id).firstOrNull?.hdReady ?? false;

  bool fastVideo(String id) => _callPaths(id).firstOrNull?.fastVideo ?? false;

  int callRttMs(String id) => _callPaths(id).firstOrNull?.rttMs ?? 0;

  void switchCallRelay(String id) {
    final paths = _callPaths(id).toList();
    if (paths.isEmpty) return;
    paths.first.broker.check(urgent: true);
    if (paths.length > 1 && paths[1].callReady) _preferred[id] = paths[1];
  }

  Future<bool> sendCall(
    String id,
    Uint8List envelope, {
    required bool Function() valid,
  }) async {
    if (!_ready) return false;
    for (final p in _callPaths(id).toList()) {
      if (!valid()) return false;
      if (p.callReady && await p.send(envelope, call: true)) {
        if (p.callReady) _preferred[id] = p;
        return true;
      }
    }
    return false;
  }

  // Never wait for a receipt, save, fan out or retry a live media frame.
  Future<bool> sendMedia(String id, Uint8List packet) async {
    if (!_ready || !_validMedia(packet)) return false;
    final peer = _callPaths(id).firstOrNull;
    return peer != null && await peer.media(packet);
  }

  void remove(String id) => configure(id, [], Uint8List(0), first: false);

  Future<bool> send(String id, Uint8List envelope) async {
    final paths = _ranked(id);
    for (final p in paths) {
      if (p.online && await p.send(envelope, alternate: paths.length > 1)) {
        return true;
      }
    }
    return false;
  }

  void close() {
    _closed = true;
    _preferred.clear();
    _switch?.cancel();
    for (final b in _brokers.values) {
      b.stop();
    }
    _brokers.clear();
    _routes.clear();
  }
}

class _Broker {
  _Broker(this.owner, this.address);
  final InternetRoutes owner;
  final RelayAddress address;
  final peers = <String, _Peer>{};
  RelayWire? wire;
  Timer? retry, heartbeat, scheduled;
  int _epoch = 0, _failures = 0;
  void stop() {
    _epoch++;
    scheduled?.cancel();
    retry?.cancel();
    retry = null;
    heartbeat?.cancel();
    wire?.close();
    wire = null;
    for (final p in peers.values) {
      p.reset();
    }
  }

  void schedule() {
    scheduled?.cancel();
    if (owner._ready) scheduled = Timer(Duration.zero, _connect);
  }

  void check({bool publishing = false, bool urgent = false}) {
    final active = wire;
    if (active is MonitoredRelay) {
      active.check(publishing: publishing, urgent: urgent);
    }
  }

  void resume() {
    if (retry != null) {
      retry?.cancel();
      retry = null;
      schedule();
      return;
    }
    if (wire == null) return;
    check(urgent: true);
    for (final p in peers.values) {
      p.probe();
    }
  }

  void _down(int gen) {
    if (gen != _epoch) return;
    stop();
    final delay = 3 << (_failures++).clamp(0, 5);
    retry = Timer(Duration(seconds: delay), _connect);
    owner.changed();
  }

  Future<void> _connect() async {
    retry = null;
    if (!owner._ready) return;
    final gen = ++_epoch;
    owner.changed();
    try {
      final channel = await owner.dial(address, peers.keys.toList(), (
        topic,
        bytes,
      ) {
        if (gen == _epoch) peers[topic]?.accept(bytes);
      }, () => _down(gen));
      if (gen != _epoch) {
        channel.close();
        return;
      }
      wire = channel;
      _failures = 0;
      owner.changed();
      for (final p in peers.values) {
        p.probe();
      }
      heartbeat = Timer.periodic(const Duration(seconds: 55), (_) {
        var publishing = false;
        for (final p in peers.values) {
          if (p.shouldProbe(owner._background)) {
            p.probe();
            publishing = true;
          }
        }
        check(publishing: publishing);
      });
    } catch (_) {
      _down(gen);
    }
  }
}

const _hello = 1, _reply = 2, _message = 3, _ack = 4;
const _callSupport = 5, _callSignal = 6, _callMedia = 7;

bool _validMedia(Uint8List packet) =>
    packet.length >= 30 &&
    (packet[0] == 1 && packet.length <= 11000 ||
        packet[0] == 4 &&
            packet.length >= 31 &&
            packet.length <= 60030 &&
            packet[1] == 1);

class _Peer {
  _Peer(this.id, this.broker, Uint8List seed, bool first, this.calls) {
    Uint8List derive(String label, bool direction) => Uint8List.fromList(
      c.Hmac(
        c.sha256,
        seed,
      ).convert(utf8('messenger/v1/${broker.address}/$label/$direction')).bytes,
    );
    String topic(bool dir) => 'msg1/${b64url(derive('topic', dir))}';
    inTopic = topic(!first);
    outTopic = topic(first);
    _rx = derive('key', !first);
    _tx = derive('key', first);
  }
  final String id;
  final bool calls;
  Uint8List? _callSession;
  bool get callReady =>
      calls && online && _callSession != null && equal(_remote!, _callSession!);

  int _goodVideo = 0, _fastVideo = 0, _lastVideoReply = 0;
  bool _afterVideo = false;

  bool get hdReady {
    final age = js.now() - _lastVideoReply;
    return _goodVideo >= 3 &&
        age >= 0 &&
        age < 5000 &&
        rttMs > 0 &&
        rttMs <= 120;
  }

  bool get fastVideo => hdReady && _fastVideo >= 5 && rttMs <= 90;

  void _clearVideo() {
    _goodVideo = _fastVideo = _lastVideoReply = 0;
    _afterVideo = false;
  }

  Future<bool> media(Uint8List frame) async {
    if (!callReady) return false;
    final video = frame.first == 4;
    final origin = _session;
    final sent = await _write(
      _callMedia,
      concat([_remote!, origin, frame]),
      video: video,
    );
    if (origin != _session || !callReady) return false;
    if (!sent || (video && frame.length == 31)) {
      // A refused write or the one-byte encrypted camera-off marker
      // cancels the previous promotion, including an outstanding sample.
      _clearVideo();
      return sent;
    }
    // A challenge immediately AFTER a video frame shares the same TCP
    // stream. Its authenticated reply reflects media queueing as well as RTT.
    final elapsed = js.now() - _lastProbe;
    if (elapsed >= (video ? 1200 : 5000)) {
      probe(sample: true, afterVideo: video);
    }
    return true;
  }

  final _Broker broker;
  late final String inTopic, outTopic;
  late final Uint8List _tx, _rx;
  final _seen = <String>{};
  final _waiting = <String, Completer<bool>>{};
  Uint8List _session = random(16);
  Uint8List? _remote, _challenge;
  Timer? _expiry;
  int _lastProbe = 0, _measuredAt = 0, _rtt = 0, _skipped = 0, _backoff = 0;
  bool _sample = false;

  int _latency = 0, _penaltyUntil = 0, _losses = 0;
  int get cost {
    final base = _latency == 0 ? 500 : _latency;
    return base ~/ 25 + (js.now() < _penaltyUntil ? 500 + _losses * 20 : 0);
  }

  void _sampleLatency(int ms) {
    if (ms <= 0 || ms > 12000) return;
    _latency = _latency == 0 ? ms : (_latency * 3 + ms) ~/ 4;
  }

  int get rttMs {
    final age = js.now() - _measuredAt;
    return age >= 0 && age < 12000 ? _rtt : 0;
  }

  // Unreachable contacts still answer an incoming hello immediately.
  // Never slow down the 55 s refresh for an online contact (85 s expiry).
  bool shouldProbe(bool background) {
    if (online || !background) {
      _backoff = _skipped = 0;
      return true;
    }
    if (_skipped > 0) {
      _skipped--;
      return false;
    }
    _backoff = (_backoff + 1).clamp(0, 2);
    _skipped = (1 << _backoff) - 1;
    return true;
  }

  bool _answered = false;
  int _work = 0;
  Future<void> _serial = Future.value();
  bool get online => _remote != null && broker.wire != null;
  void reset() {
    if (broker.owner._preferred[id] == this) broker.owner._preferred.remove(id);
    _session = random(16);
    _remote = _challenge = _callSession = null;
    _expiry?.cancel();
    _lastProbe = _measuredAt = _rtt = _backoff = _skipped = 0;
    _latency = 0;
    _sample = false;
    _clearVideo();
    _answered = false;
    _seen.clear();
    for (final response in _waiting.values) {
      if (!response.isCompleted) response.complete(false);
    }
    _waiting.clear();
  }

  Future<bool> _write(int kind, List<int> bytes, {bool video = false}) async {
    final remote = _remote;
    final wire = broker.wire;
    final session = _session;
    if (wire == null) return false;
    try {
      final nonce = random(12);
      final box = await gcmSeal(
        _tx,
        nonce,
        utf8(outTopic),
        concat([
          [kind],
          bytes,
        ]),
      );
      if (session != _session || wire != broker.wire) return false;
      final packet = concat([nonce, box]);
      if (kind == _callMedia || kind == _callSignal) {
        if (!callReady || remote == null || !equal(remote, _remote!)) {
          return false;
        }
        if (kind == _callMedia && wire is MqttRelay) {
          return wire.publishLive(outTopic, packet, video);
        }
      }
      wire.publish(outTopic, packet);
      return true;
    } catch (_) {
      return false;
    }
  }

  void probe({bool sample = false, bool afterVideo = false}) {
    if (_afterVideo) _clearVideo();
    _afterVideo = afterVideo;
    _lastProbe = js.now();
    _sample = sample;
    _answered = false;
    _challenge = random(16);
    unawaited(_write(_hello, concat([_challenge!, _session])));
  }

  Future<bool> send(
    Uint8List envelope, {
    bool call = false,
    bool alternate = false,
  }) async {
    final remote = _remote;
    if (remote == null || envelope.isEmpty || envelope.length > 65536) {
      return false;
    }
    if (call) _clearVideo();
    final token = random(16);
    final key = hex(token);
    final done = Completer<bool>();
    _waiting[key] = done;
    final started = js.now();
    final initial = _session;
    bool ok = false;
    try {
      if (!await _write(
        call ? _callSignal : _message,
        concat([remote, token, if (call) _session, envelope]),
      )) {
        return false;
      }
      final cap = Duration(
        milliseconds: call
            ? 4000
            : alternate
            ? 3000
            : 12000,
      );
      ok = await done.future.timeout(
        broker.owner.receiptTimeout < cap ? broker.owner.receiptTimeout : cap,
        onTimeout: () => false,
      );
      return ok;
    } finally {
      if (initial == _session) {
        if (ok) {
          _sampleLatency(js.now() - started);
          _losses = _penaltyUntil = 0;
        } else {
          _losses = (_losses + 1).clamp(1, 5);
          _penaltyUntil = js.now() + 30000 * _losses;
          broker.check(urgent: true);
        }
        broker.owner.changed();
      }
      _waiting.remove(key);
    }
  }

  void accept(Uint8List packet) {
    if (_work >= 32 || packet.length < 45 || packet.length > 65600) return;
    final session = _session;
    _work++;
    _serial = _serial.then((_) async {
      try {
        if (session != _session) return;
        final clear = await gcmOpen(
          _rx,
          packet.sublist(0, 12),
          utf8(inTopic),
          Uint8List.sublistView(packet, 12),
        );
        if (session != _session) return;
        final nonce = hex(packet.sublist(0, 12));
        if (!_seen.add(nonce)) return;
        if (_seen.length > 512) _seen.remove(_seen.first);
        final arg = clear.sublist(1, 17);
        switch (clear[0]) {
          case _hello:
            if (clear.length != 33) return;
            await _write(_reply, concat([arg, session]));
            if (session != _session) return;
            // A peer may reconnect before the last presence expires. Confirm
            // the new session with a fresh challenge before sending anything.
            if (_remote != null && !equal(_remote!, clear.sublist(17))) {
              _remote = _callSession = _challenge = null;
              _rtt = 0;
              _clearVideo();
              _answered = false;
              broker.owner.changed();
            }
            if (_answered) return;
            _answered = true;
            if (!online) {
              if (_challenge == null) {
                _challenge = random(16);
                _lastProbe = js.now();
                _sample = false;
              }
              await _write(_hello, concat([_challenge!, _session]));
            }
          case _reply:
            if (clear.length != 33 ||
                _challenge == null ||
                !equal(_challenge!, arg)) {
              return;
            }
            _challenge = null;
            final remote = clear.sublist(17);
            final samePeer = callReady && equal(_remote!, remote);
            final sampleOnly = _sample && samePeer;
            _sample = false;
            _measuredAt = js.now();
            final elapsed = _measuredAt - _lastProbe;
            _rtt = elapsed < 0 || elapsed > 12000 ? 0 : elapsed.clamp(1, 12000);
            _sampleLatency(_rtt);
            if (!samePeer || _rtt == 0 || _rtt > 120) {
              _clearVideo();
            } else if (_afterVideo) {
              final gap = _measuredAt - _lastVideoReply;
              _goodVideo = gap < 0 || gap >= 5000
                  ? 1
                  : (_goodVideo + 1).clamp(1, 3);
              if (_rtt > 90) {
                _fastVideo = 0;
              } else {
                _fastVideo = gap < 0 || gap >= 5000
                    ? 1
                    : (_fastVideo + 1).clamp(1, 5);
              }
              _lastVideoReply = _measuredAt;
            }
            _afterVideo = false;
            _backoff = _skipped = 0;
            _remote = remote;
            // Separate capability message leaves v1 text-only handshakes intact.
            if (calls && !sampleOnly) {
              unawaited(_write(_callSupport, concat([_remote!, session])));
            }
            _expiry?.cancel();
            _expiry = Timer(const Duration(seconds: 85), () {
              _remote = _callSession = _challenge = null;
              _answered = false;
              _rtt = 0;
              _clearVideo();
              broker.owner.changed();
            });
            if (!sampleOnly) {
              broker.owner.changed();
              broker.owner.wake(id);
            }
          case _callSupport:
            if (!calls || clear.length != 33 || !equal(arg, session)) return;
            final wasReady = callReady;
            _callSession = clear.sublist(17);
            if (callReady != wasReady) broker.owner.changed();
          case _callMedia:
            if (!callReady ||
                clear.length <= 33 ||
                !equal(arg, session) ||
                !equal(clear.sublist(17, 33), _remote!)) {
              return;
            }
            final frame = Uint8List.sublistView(clear, 33);
            if (!_validMedia(frame)) return;
            final origin = _remote!;
            await broker.owner.receiveMedia?.call(
              id,
              frame,
              () => session == _session && callReady && equal(origin, _remote!),
            );
          case _callSignal:
          case _message:
            final call = clear[0] == _callSignal;
            if (clear.length <= 33 ||
                !equal(arg, session) ||
                (call && !callReady)) {
              return;
            }
            if (call) {
              if (clear.length <= 49 ||
                  !equal(clear.sublist(33, 49), _remote!)) {
                return;
              }
              broker.owner._preferred[id] = this;
            }
            final origin = _remote;
            final receive = call
                ? broker.owner.receiveCall
                : broker.owner.receive;
            if (receive == null) return;
            final ok = await receive(
              id,
              Uint8List.sublistView(clear, call ? 49 : 33),
              () =>
                  session == _session &&
                  (!call || (callReady && equal(origin!, _remote!))),
            );
            if (ok && session == _session) {
              await _write(_ack, clear.sublist(17, 33));
            }
          case _ack:
            if (clear.length != 17) return;
            final done = _waiting[hex(arg)];
            if (done != null && !done.isCompleted) done.complete(true);
        }
      } catch (_) {
        // Authentication failure, malformed envelope or storage error: no ACK.
      } finally {
        _work--;
      }
    });
  }
}
