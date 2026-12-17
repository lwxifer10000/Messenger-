part of 'messenger_core.dart';

class _RtcSession {
  _RtcSession(this.peer, this.id, this.caller);
  final String peer, id;
  final bool caller;
  RtcLink? link;
  bool connected = false, answered = false;
  final ready = Completer<bool>();
}

// SMP carries only call control inside the authenticated Messenger envelope.
// Negotiate a single unordered WebRTC data channel after explicit acceptance.
// The call manager still owns the audio/video keys, permissions and replay checks.
class SimplexCalls {
  SimplexCalls._(this._core, this._create);
  final _Base _core;
  final RtcLink Function()? _create;
  final _options = <String, RtcOptions>{};
  final _ended = <String, int>{};
  _RtcSession? _session;
  bool get supported => _create != null && _core.mobile.supported;
  RtcOptions? options(String id) => _options[id];
  bool allowed(String id) =>
      supported &&
      _options.containsKey(id) &&
      !_core._delivery.closed &&
      !_core.internet.radioOnly &&
      _core.mobile._known(id) &&
      _core.canCall(_core.contactOf(id));
  bool available(String id) => allowed(id) && _core.mobile.available(id);
  bool owns(String peer) => _session?.peer == peer;
  bool active(String peer) => owns(peer) && allowed(peer);
  bool get connected => _session?.connected == true;

  String get _root => 'rtcCalls/${_core.me.id}/';
  Future<void> _restore(bool reset) async {
    if (!supported) return;
    for (final k in await _core.db.keysByPrefix('kv', _root)) {
      final peer = k.substring(_root.length);
      if (reset || _core.contactOf(peer) == null) {
        await _core.db.del('kv', k);
        continue;
      }
      try {
        final row = await _core.db.get('kv', k);
        if (row is! Map || row['v'] != 1) continue;
        _options[peer] = row['mode'] == 'direct'
            ? const RtcOptions.direct()
            : RtcOptions.turn(row['server'], row['user'], row['password']);
      } catch (_) {
        // Never downgrade an unreadable relay-only setting to direct.
      }
    }
  }

  Future<void> configure(String peer, RtcOptions? value) async {
    if (value == null) {
      _cancel(peer);
      _options.remove(peer);
      await _core.db.del('kv', '$_root$peer');
    } else {
      if (!supported ||
          !_core.mobile._known(peer) ||
          _core.state.insecureStorage ||
          owns(peer)) {
        throw StateError('unavailable');
      }
      await _core.db.put('kv', '$_root$peer', {
        'v': 1,
        'mode': value.relayOnly ? 'turn' : 'direct',
        ...value.values,
      });
      _core.documents.cancelInternet(peer);
      _options[peer] = value;
    }
    _core.state.touch();
  }

  void _cancel([String? peer]) {
    _core.documents.cancelInternet(peer);
    final s = _session;
    if (s == null || (peer != null && peer != s.peer)) return;
    _core.calls.hangup();
    _finish(s.peer, s.id);
  }

  void _finish(String peer, String id) {
    final s = _session;
    if (s == null || s.peer != peer || s.id != id) return;
    _session = null;
    _remember(peer, id);
    if (!s.ready.isCompleted) s.ready.complete(false);
    final link = s.link;
    if (link != null) fire(link.close());
  }

  void _remember(String peer, String id) {
    _ended.removeWhere((_, ts) => now() - ts > 120000);
    if (_ended.length >= 128) _ended.remove(_ended.keys.first);
    _ended['$peer/$id'] = now();
  }

  Future<bool> _wait(String peer, String id) async {
    final s = _session;
    if (s == null || s.peer != peer || s.id != id) return true;
    final ok = await s.ready.future.timeout(
      const Duration(seconds: 27),
      onTimeout: () => false,
    );
    return ok && identical(s, _session) && active(peer);
  }

  Future<bool> _send(String peer, Uint8List packet) async {
    final s = _session;
    if (s == null || !s.connected || !active(peer)) return false;
    return s.link!.send(packet);
  }

  Future<bool> _post(String peer, Map<String, Object?> msg) async {
    if (!available(peer)) return false;
    try {
      await _core.mobile._post(peer, {
        ...msg,
        't': 'rtcCall',
        'v': 1,
        'ts': now(),
      });
      return true;
    } catch (_) {
      return false;
    }
  }

  // The receiving phone makes the SDP offer only when its user answers.
  Future<bool> _negotiate(
    _RtcSession s,
    String? offer,
    Map<String, Object?> msg,
  ) async {
    if (!identical(_session, s) || s.link != null || !available(s.peer)) {
      return false;
    }
    final link = s.link = _create!();
    bool current() => identical(s, _session) && active(s.peer);
    try {
      final sdp = await link.start(
        _options[s.peer]!,
        offer,
        (bytes) {
          if (current() &&
              s.connected &&
              bytes.isNotEmpty &&
              bytes.length <= 60030) {
            fire(
              _core.calls.onMedia(
                bytes,
                null,
                relayPeer: s.peer,
                active: current,
              ),
            );
          }
        },
        (open) {
          if (!current()) return;
          s.connected = open;
          if (!s.ready.isCompleted) s.ready.complete(open);
          if (!open) _core.calls.transportFailed(s.peer, s.id);
        },
      );
      if (current() &&
          validRtcSdp(sdp) &&
          await _post(s.peer, {...msg, 'sdp': sdp})) {
        return true;
      }
    } catch (_) {
      // Keep local SDP, ICE server details and credentials out of diagnostics.
    }
    if (current()) _core.calls.transportFailed(s.peer, s.id);
    return false;
  }

  Future<bool> _signal(String peer, Map<String, Object?> msg) async {
    final id = msg['id'] as String;
    if (msg['k'] == 'offer') {
      if (_session != null || !available(peer)) return false;
      _session = _RtcSession(peer, id, true);
      _core.state.call = {...?_core.state.call, 'simplexCall': true};
    }
    final s = _session;
    if (s == null || s.peer != peer || s.id != id) return false;
    if (msg['k'] == 'accept') return _negotiate(s, null, msg);
    return _post(peer, msg);
  }

  // Called exclusively after Signal decryption and contact identity checks.
  Future<void> _receive(String peer, Map<String, dynamic> msg) async {
    final id = msg['id'], stamp = msg['ts'], kind = msg['k'];
    if (!available(peer) ||
        msg['v'] != 1 ||
        id is! String ||
        id.length > 16 ||
        stamp is! int ||
        (now() - stamp).abs() > 45000 ||
        !const {'offer', 'accept', 'answer', 'end', 'decline'}.contains(kind)) {
      return;
    }
    try {
      if (unb64(id).length != 8) return;
      if (kind == 'offer' &&
          (msg['key'] is! String || unb64(msg['key']).length != 32)) {
        return;
      }
    } catch (_) {
      return;
    }
    final s = _session;
    if (kind == 'offer') {
      if (_ended.containsKey('$peer/$id')) return;
      if (s != null ||
          (_core.state.call != null && _core.state.call?.status != 'ended')) {
        if (s?.peer != peer || s?.id != id) {
          fire(_post(peer, {'k': 'decline', 'id': id, 'r': 'busy'}));
        }
        return;
      }
      _session = _RtcSession(peer, id, false);
      await _core.calls.onSignal(peer, msg, viaRelay: true);
      if (_core.state.call?.id != id || _core.state.call?.status != 'ringing') {
        _finish(peer, id);
      } else {
        _core.state.call = {...?_core.state.call, 'simplexCall': true};
      }
      return;
    }
    if (kind == 'end' || kind == 'decline') _remember(peer, id);
    if (s == null || s.peer != peer || s.id != id) return;
    if (kind == 'accept') {
      if (!s.caller || s.link != null || !validRtcSdp(msg['sdp'])) return;
      fire(_negotiate(s, msg['sdp'], {'id': id, 'k': 'answer'}));
      fire(_core.calls.onSignal(peer, msg, viaRelay: true));
    } else if (kind == 'answer') {
      if (s.caller ||
          s.link == null ||
          s.answered ||
          !validRtcSdp(msg['sdp'])) {
        return;
      }
      s.answered = true;
      try {
        await s.link!.answer(msg['sdp']);
      } catch (_) {
        _core.calls.transportFailed(peer, id);
      }
    } else {
      await _core.calls.onSignal(peer, msg, viaRelay: true);
    }
  }
}

// A saved chat pairing does not imply consent to share IP addresses or
// permission to send live media to an MQTT broker.
enum SimplexCallStatus {
  unsupported,
  unpaired,
  disabled,
  validating,
  connecting,
  failed,
  ready,
}

enum MqttCallStatus { unconfigured, disabled, waiting, ready }

class CallAccess {
  const CallAccess(this.simplex, this.mqtt, {this.local = false});

  final SimplexCallStatus simplex;
  final MqttCallStatus mqtt;
  final bool local;

  bool get ready =>
      local ||
      simplex == SimplexCallStatus.ready ||
      mqtt == MqttCallStatus.ready;
}
