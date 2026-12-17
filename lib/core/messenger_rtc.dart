part of 'messenger_core.dart';

// A probe has no media key, SDP or camera data. A late response cannot
// create a session or change the transport of an invitation already sent.
class _CallProbe {
  _CallProbe(this.peer, this.callId);
  final String peer, callId;
  final token = b64(random(16));
  final result = Completer<bool>();

  void complete(bool ok) {
    if (!result.isCompleted) result.complete(ok);
  }
}

class _RtcSession {
  _RtcSession(this.peer, this.id, this.caller);
  final String peer, id;
  final bool caller;
  RtcLink? link;
  CallFeedback? feedback;
  bool connected = false, answered = false;
  bool resumable = false, moving = false;
  bool mqttResume = false, mqttPending = false;
  Stopwatch? mqttAttempt;
  int revision = 0, generation = -1;
  Stopwatch? lastAttempt;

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
  _CallProbe? _probe;

  bool _checking(String peer, Object? id) =>
      _probe?.peer == peer && _probe?.callId == id;

  Future<bool> _checkRoute(String peer, String id) async {
    final check = _probe = _CallProbe(peer, id);
    final generation = _core.internet.generation;
    _core.state.call = {...?_core.state.call, 'checkingRoute': true};
    try {
      if (!identical(_probe, check)) return false;
      fire(
        _post(peer, {'k': 'probe', 'id': check.token}).then<void>((sent) {
          if (!sent) check.complete(false);
        }),
      );
      final ok = await check.result.future.timeout(
        Duration(milliseconds: _core.tm('callProbe')),
        onTimeout: () => false,
      );
      return ok &&
          identical(_probe, check) &&
          _core.internet.generation == generation &&
          available(peer);
    } finally {
      if (identical(_probe, check)) {
        _probe = null;
        final call = _core.state.call;
        if (call != null &&
            call.peer == peer &&
            call.id == id &&
            call.status == 'ringing') {
          _core.state.call = {...call, 'checkingRoute': false};
        }
      }
    }
  }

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
  bool _carriesMedia(String peer) => owns(peer) && !_session!.moving;

  bool _allowsWifi(String peer) =>
      options(peer)?.wifiHandover == true &&
      allowed(peer) &&
      _core.mobile.paired(peer);

  // The key, permissions and sequence counters stay with the live local call.
  // Reserve only the WebRTC transport, without ringing or re-accepting it.
  _RtcSession _attach(String peer, String id, int role) {
    final s = _RtcSession(peer, id, role == 0)
      ..moving = true
      ..resumable = true;
    s.ready.complete(true);
    _session = s;
    return s;
  }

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
        final move = row['wifiHandover'] == true;
        _options[peer] = row['mode'] == 'direct'
            ? RtcOptions.direct(wifiHandover: move)
            : RtcOptions.turn(
                row['server'],
                row['user'],
                row['password'],
                wifiHandover: move,
              );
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
        if (value.wifiHandover) 'wifiHandover': true,
        ...value.values,
      });
      _core.documents.cancelInternet(peer);
      _options[peer] = value;
    }
    _core.state.touch();
  }

  void _cancel([String? peer]) {
    _core.documents.cancelInternet(peer);
    final check = _probe;
    if (check != null && (peer == null || check.peer == peer)) {
      _core.calls.hangup();
    }
    final s = _session;
    if (s == null || (peer != null && peer != s.peer)) return;
    if (!s.moving) _core.calls.hangup();
    _finish(s.peer, s.id);
  }

  void _finish(String peer, String id) {
    if (_checking(peer, id)) {
      _probe!.complete(false);
      _probe = null;
    }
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
    final feedback = s.feedback;
    feedback?.sent(packet);
    final ok = await s.link!.send(packet);
    if (!ok) feedback?.refused(packet);
    return ok;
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

  // Recovery is negotiated by both devices and confined to the active
  // call. Keep the existing frame key, sequence counters and audio engine.
  bool _canResume(_RtcSession s) {
    final call = _core.state.call;
    return s.resumable &&
        identical(s, _session) &&
        active(s.peer) &&
        call?.id == s.id &&
        call?.status == 'active';
  }

  void _failed(_RtcSession s, RtcLink link) {
    if (!identical(_session, s) || !identical(link, s.link)) return;
    s.connected = false;
    if (!_canResume(s)) {
      _core.calls.transportFailed(s.peer, s.id);
      return;
    }
    s.link = null;
    s.feedback = null;
    fire(link.close());
    _core.calls.reconnectingRtc(s.peer, s.id);
  }

  // Advertise this only for contacts with voice/video enabled on MQTT.
  // Exclusive TURN and older clients keep WebRTC-only recovery.
  bool _mqttEnabled(String peer) =>
      options(peer)?.relayOnly == false && _core.internet.callsEnabled(peer);

  bool _canMove(_RtcSession s) =>
      s.mqttResume &&
      _canResume(s) &&
      _mqttEnabled(s.peer) &&
      _core.internet.callReady(s.peer);

  bool _onMqtt(String peer, String id) {
    final call = _core.state.call;
    return call?.peer == peer &&
        call?.id == id &&
        call?.status == 'active' &&
        call?['mqttResumed'] == true;
  }

  // The MQTT transport acknowledges only after the receiving phone accepts
  // this exact call. A fresh request after a lost receipt is idempotent.
  bool _moveToMqtt(String peer, String id) {
    if (_onMqtt(peer, id)) return true;
    final s = _session;
    if (s == null || s.peer != peer || s.id != id || !_canMove(s)) return false;
    _finish(peer, id);
    _core.calls.reconnectingRtc(peer, id);
    _core.state.call = {
      ...?_core.state.call,
      'simplexCall': false,
      'mqttCall': true,
      'mqttResumed': true,
      'internetPath': _core.internet.path == InternetPath.mobile
          ? 'mobile'
          : 'internet',
    };
    return true;
  }

  // Audio validated with the original call key also proves that the other
  // phone switched, even if the MQTT control receipt itself was lost.
  void _mqttAudio(String peer) {
    final s = _session;
    if (s != null && s.peer == peer && s.mqttAttempt != null) {
      _moveToMqtt(peer, s.id);
    }
  }

  bool _canEndMqtt(String peer, String id) {
    final s = _session;
    return s != null && s.peer == peer && s.id == id && _canMove(s);
  }

  Future<void> _requestMqtt(_RtcSession s) async {
    final contact = _core.contactOf(s.peer);
    if (contact == null ||
        s.mqttPending ||
        (s.mqttAttempt?.elapsedMilliseconds ?? 4000) < 4000) {
      return;
    }
    s.mqttPending = true;
    s.mqttAttempt = Stopwatch()..start();
    bool valid() => _canMove(s) && identical(contact, _core.contactOf(s.peer));
    try {
      final packet = await _core.buildPacket(contact, {
        't': 'call',
        'k': 'switchMqtt',
        'id': s.id,
        'ts': now(),
      }, true);
      if (!valid()) return;
      final accepted = await _core.internet.sendCall(
        s.peer,
        decodePacket(packet).payload,
        valid: valid,
      );
      if (accepted && valid()) _moveToMqtt(s.peer, s.id);
    } catch (_) {
      // A missing receipt must not tear down the WebRTC recovery attempt.
    } finally {
      s.mqttPending = false;
    }
  }

  // Invoked by the existing call timer. Android can change network
  // generations without losing audio. Do not disturb a flowing stream.
  bool _recover(String peer, String id, int silenceMs) {
    var s = _session;
    if (s == null) {
      final role = _core.calls.wifiRole(peer, id);
      if (role == null) return false;
      // Preserve a working local or mutually enabled MQTT path. Wait out
      // brief Wi-Fi flaps before starting ICE or sharing any candidates.
      if (_core.internet.callReady(peer)) return false;
      // Android can report cellular service before the LAN neighbor expires.
      // Keep Wi-Fi Direct or Bluetooth while media still arrives.
      if (_core._direct(peer) &&
          (_core.internet.path != InternetPath.mobile || silenceMs < 4000)) {
        return false;
      }
      if (silenceMs < 2000 || !available(peer)) return true;
      s = _attach(peer, id, role);
    }
    if (s.peer != peer || s.id != id || !_canResume(s)) return false;
    if (s.moving &&
        silenceMs < 2000 &&
        (_core._direct(peer) || _core.internet.callReady(peer))) {
      return false;
    }
    final changed = _core.internet.generation != s.generation;
    if (s.connected && silenceMs < 2000) return false;
    if (s.connected && silenceMs < (changed ? 3000 : 6000)) return true;
    // Let ICE recover first. A channel can also remain open but silent.
    if (_canMove(s) && silenceMs >= (s.connected ? 8000 : 5000)) {
      fire(_requestMqtt(s));
    }
    if (!available(peer)) return true;
    if (s.caller) {
      // Only the original recipient generates SDP offers. This avoids
      // competing offers if both radios switch at the same time.
      if ((s.lastAttempt?.elapsedMilliseconds ?? 4000) >= 4000) {
        s.lastAttempt = Stopwatch()..start();
        fire(_post(peer, {'id': id, 'k': 'resumeRequest', 'rev': s.revision}));
      }
    } else {
      _offerResume(s);
    }
    return true;
  }

  void _offerResume(_RtcSession s) {
    if (s.caller || !_canResume(s) || !available(s.peer)) return;
    // Allow time for ICE gathering and an SMP round trip before retrying.
    if ((s.lastAttempt?.elapsedMilliseconds ?? 12000) < 12000) return;
    _replaceLink(s, s.revision + 1, null);
  }

  void _replaceLink(_RtcSession s, int revision, String? offer) {
    final old = s.link;
    s.link = null;
    s.connected = s.answered = false;
    s.revision = revision;
    s.lastAttempt = Stopwatch()..start();
    _core.calls.reconnectingRtc(s.peer, s.id);
    if (old != null) fire(old.close());
    fire(
      _negotiate(s, offer, {
        'id': s.id,
        'k': offer == null ? 'resumeOffer' : 'resumeAnswer',
        'rev': revision,
      }),
    );
  }

  void _resumeSignal(_RtcSession s, Map<String, dynamic> msg) {
    final rev = msg['rev'];
    if (!_canResume(s) || rev is! int || rev < 0 || rev > 0x7fffffff) return;
    switch (msg['k']) {
      case 'resumeRequest':
        if (rev == s.revision) _offerResume(s);
      case 'resumeOffer':
        if (!s.caller || rev <= s.revision || !validRtcSdp(msg['sdp'])) return;
        _replaceLink(s, rev, msg['sdp']);
      case 'resumeAnswer':
        if (s.caller ||
            rev == 0 ||
            rev != s.revision ||
            s.answered ||
            s.link == null ||
            !validRtcSdp(msg['sdp'])) {
          return;
        }
        fire(_applyAnswer(s, msg['sdp']));
    }
  }

  Future<void> _applyAnswer(_RtcSession s, String description) async {
    final link = s.link!;
    s.answered = true;
    try {
      await link.answer(description);
    } catch (_) {
      _failed(s, link);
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
    final feedback = s.feedback = CallFeedback();
    void acknowledge(Uint8List bytes) {
      if (!identical(_session, s) || !identical(link, s.link) || !s.connected) {
        return;
      }
      final reply = feedback.reply(bytes);
      if (reply != null) fire(link.send(reply));
    }

    s.generation = _core.internet.generation;
    bool current() =>
        identical(s, _session) && identical(s.link, link) && active(s.peer);
    try {
      final sdp = await link.start(
        _options[s.peer]!,
        offer,
        (bytes) {
          if (current() &&
              s.connected &&
              bytes.isNotEmpty &&
              bytes.length <= 60030) {
            if (bytes.first == CallFeedback.receiptTag) {
              feedback.receive(bytes);
              return;
            }
            fire(
              _core.calls.onMedia(
                bytes,
                null,
                relayPeer: s.peer,
                active: current,
                onAudio: () => acknowledge(bytes),
                onVideo: () => acknowledge(bytes),
              ),
            );
          }
        },
        (open) {
          if (!current()) return;
          s.connected = open;
          if (open && s.moving) {
            if (!_canResume(s)) return;
            s.moving = false;
            _core.state.call = {
              ...?_core.state.call,
              'simplexCall': true,
              'internetPath': _core.internet.path == InternetPath.mobile
                  ? 'mobile'
                  : 'internet',
            };
          }
          if (!s.ready.isCompleted) s.ready.complete(open);
          if (!open) _failed(s, link);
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
    if (current()) _failed(s, link);
    return false;
  }

  Future<bool> _signal(String peer, Map<String, Object?> msg) async {
    final id = msg['id'] as String;
    if (msg['k'] == 'offer') {
      if (_session != null || !available(peer)) return false;
      _session = _RtcSession(peer, id, true)..mqttResume = _mqttEnabled(peer);
      _core.state.call = {...?_core.state.call, 'simplexCall': true};
    }
    final s = _session;
    if (s == null || s.peer != peer || s.id != id) return false;
    if (msg['k'] == 'offer') {
      return _post(peer, {
        ...msg,
        'resume': 1,
        if (s.mqttResume) 'mqttResume': 1,
      });
    }
    if (msg['k'] == 'accept') {
      s.mqttResume = s.mqttResume && _mqttEnabled(peer);
      return _negotiate(s, null, {
        ...msg,
        if (s.resumable) 'resume': 1,
        if (s.mqttResume) 'mqttResume': 1,
      });
    }
    return _post(peer, msg);
  }

  // Called exclusively after Signal decryption and contact identity checks.
  Future<void> _receive(String peer, Map<String, dynamic> msg) async {
    final id = msg['id'], stamp = msg['ts'], kind = msg['k'];
    if (!available(peer) ||
        msg['v'] != 1 ||
        id is! String ||
        id.length > 24 ||
        stamp is! int ||
        (now() - stamp).abs() > 45000) {
      return;
    }
    if (kind == 'probe' || kind == 'ready') {
      if (id.length != 24 || (now() - stamp).abs() > 10000) return;
      try {
        if (unb64(id).length != 16) return;
      } catch (_) {
        return;
      }
      if (kind == 'probe') {
        fire(_post(peer, {'k': 'ready', 'id': id}));
      } else {
        final check = _probe;
        if (check != null && check.peer == peer && check.token == id) {
          check.complete(true);
        }
      }
      return;
    }
    if (id.length > 16 ||
        !const {
          'offer',
          'accept',
          'answer',
          'end',
          'decline',
          'resumeRequest',
          'resumeOffer',
          'resumeAnswer',
        }.contains(kind)) {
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
    var s = _session;
    // A hangup can race the MQTT receipt while the sender still owns RTC.
    if (kind == 'end' && _onMqtt(peer, id)) {
      await _core.calls.onSignal(peer, msg, viaRelay: true);
      return;
    }
    if (s == null &&
        (kind == 'resumeRequest' || kind == 'resumeOffer' || kind == 'end')) {
      final role = _core.calls.wifiRole(peer, id);
      if (role == null) return;
      if (kind == 'end') {
        await _core.calls.onSignal(peer, msg, viaRelay: true);
        return;
      }
      final rev = msg['rev'];
      if (rev is! int) return;
      if (kind == 'resumeRequest') {
        if (role != 1 || rev != 0) return;
      } else if (role != 0 ||
          rev < 1 ||
          rev > 0x7fffffff ||
          !validRtcSdp(msg['sdp'])) {
        return;
      }
      s = _attach(peer, id, role);
    }
    if (kind == 'offer') {
      if (_ended.containsKey('$peer/$id')) return;
      if (s != null ||
          (_core.state.call != null && _core.state.call?.status != 'ended')) {
        if (s?.peer != peer || s?.id != id) {
          fire(_post(peer, {'k': 'decline', 'id': id, 'r': 'busy'}));
        }
        return;
      }
      _session = _RtcSession(peer, id, false)
        ..resumable = msg['resume'] == 1
        ..mqttResume =
            msg['resume'] == 1 && msg['mqttResume'] == 1 && _mqttEnabled(peer);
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
    if (kind == 'resumeRequest' ||
        kind == 'resumeOffer' ||
        kind == 'resumeAnswer') {
      _resumeSignal(s, msg);
      return;
    }
    if (kind == 'accept') {
      if (!s.caller ||
          s.revision != 0 ||
          s.ready.isCompleted ||
          s.link != null ||
          !validRtcSdp(msg['sdp'])) {
        return;
      }
      s.resumable = msg['resume'] == 1;
      s.mqttResume =
          s.mqttResume && msg['mqttResume'] == 1 && _mqttEnabled(peer);
      fire(_negotiate(s, msg['sdp'], {'id': id, 'k': 'answer'}));
      fire(_core.calls.onSignal(peer, msg, viaRelay: true));
    } else if (kind == 'answer') {
      if (s.caller ||
          s.revision != 0 ||
          s.link == null ||
          s.answered ||
          !validRtcSdp(msg['sdp'])) {
        return;
      }
      await _applyAnswer(s, msg['sdp']);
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
