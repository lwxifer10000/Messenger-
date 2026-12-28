part of 'messenger_core.dart';

// Only one-to-one, explicitly approved calls advertise the extra transport.
// Both endpoints use the existing authenticated SMP envelope and media keys.
extension _ReserveCalls on SimplexCalls {
  bool _eligible(_RtcSession s) =>
      identical(_session, s) && s.acceptedHere && !s.moving &&
      (_core.torGateway is AndroidTor || audioControl != null) &&
      _core.state.call?.id == s.id &&
      _core.state.call?.status != 'ended' &&
      !_core._suspendTraffic &&
      options(s.peer)?.direct == true && active(s.peer) &&
      _core.contactOf(s.peer)?.ik == s.identity && s.identity != null &&
      s.profile == _core.state.settings.profile &&
      (!_core.state.settings.maximum || _core.mobile.torReady);

  void _consent(_RtcSession s) {
    s.acceptedHere = true;
    s.identity = _core.contactOf(s.peer)?.ik;
    s.profile = _core.state.settings.profile;
  }

  void _releaseReserve(_RtcSession s) {
    s.deadline?.cancel();
    s.quicLimit?.cancel();
    s.reserve = false;
    s.retryDirect?.cancel();
    _discardTrial(s);
    s.videoDeadline?.cancel();
    s.visual?.close();
    s.visual = null;
    s.visualReady = false;
    if (s.onion != null) {
      s.onion!.close();
      // Leave shared message circuits and existing bootstrap ownership alone.
      final mobile = _core.mobile;
      final gateway = _core.torGateway;
      if (audioControl == null && gateway is AndroidTor &&
          !mobile.briarTor && !mobile._requestedTor && !mobile._warmingBriar) {
        fire(gateway.stop());
      }
    }
    s.onion = null;
    final quic = s.quic;
    s.quic = null;
    quic?.close();
  }

  void _propose(_RtcSession s) {
    if (s.caller || !_eligible(s) || !s.capable || s.ready.isCompleted ||
        s.reserve || s.proposed || s.accept == null) {
      return;
    }
    s.proposed = true;
    fire(_post(s.peer, {
      ...s.accept!,
      'k': 'reserve192',
      if (s.enhanced) 'enhanced193': 1,
      'voice': _core.state.settings.maximum && (!s.video || s.enhanced),
    }, needed: () => _eligible(s) && !s.ready.isCompleted && !s.reserve));
  }

  bool _rescue(_RtcSession s) {
    if (!s.capable || !_eligible(s) || s.ready.isCompleted) return false;
    if (s.caller) {
      fire(_post(s.peer, {'id': s.id, 'k': 'retry192'}));
    } else {
      _propose(s);
    }
    return true;
  }

  void _detachIce(_RtcSession s) {
    s.retry?.cancel();
    s.deadline?.cancel();
    s.reserve = true;
    final old = s.link;
    s.link = null;
    s.feedback = null;
    if (old != null) fire(old.close());
  }

  void _routeLabel(_RtcSession s, String label) {
    if (!_eligible(s)) return;
    _core.state.call = {...?_core.state.call, 'reserveRoute': label,
        'retryingIce': false};
  }

  void _openedReserve(_RtcSession s, String label) {
    if (!_eligible(s) || !s.reserve || s.ready.isCompleted) return;
    s.quicLimit?.cancel();
    s.connected = true;
    s.generation = _core.internet.generation;
    _routeLabel(s, label);
    if (s.enhanced) _enableExtras(s);
    s.ready.complete(true);
  }

  void _lostReserve(_RtcSession s) {
    if (!identical(_session, s) || !s.reserve || !s.connected) return;
    s.connected = false;
    _releaseReserve(s);
    _core.calls.repairingControl(s.peer, s.id);
  }

  void _packet(_RtcSession s, Uint8List data) {
    bool current() => s.reserve && s.connected && _eligible(s);
    if (!current() || data.isEmpty || data.length > 60030) return;
    fire(_core.calls.onMedia(data, null, relayPeer: s.peer, active: current));
  }

  Future<void> _announce(_RtcSession s, Map<String, Object?> data) async {
    bool valid() => s.reserve && _eligible(s) && !s.ready.isCompleted;
    if (valid()) {
      await _post(s.peer, {...data, 'id': s.id, 'k': 'path192'}, needed: valid);
    }
  }

  void _voice(_RtcSession s) {
    if (!_eligible(s) || !s.reserve || s.ready.isCompleted || s.onion != null) return;
    s.quicLimit?.cancel();
    final old = s.quic;
    s.quic = null;
    old?.close();
    _routeLabel(s, 'Tor · Onion Audio');
    final channel = s.onion = OnionAudio(audioControl ?? NativeAudioControl(),
        () => _eligible(s) && s.reserve,
        () => _openedReserve(s, 'Tor · Onion Audio'),
        (data) => s.enhanced ? _onionPacket(s, data, false) : _packet(s, data),
        () => _lostReserve(s), feedback: s.enhanced);
    if (!s.caller) {
      fire(channel.host((id, key) => _announce(s, {'onion': id, 'token': key})));
    }
  }

  void _quic(_RtcSession s) {
    if (!_eligible(s) || !s.reserve || s.ready.isCompleted ||
        s.onion != null || s.quic != null) {
      return;
    }
    _routeLabel(s, 'Iroh · QUIC');
    late final IrohSession session;
    bool valid() => identical(s.quic, session) && s.reserve && _eligible(s);
    session = IrohSession(valid, (data) => _announce(s, data),
      (_, data) async { if (valid()) _packet(s, data); },
      () {
        if (!valid()) return;
        if (session.link?.connected == true) {
          _openedReserve(s, 'Iroh · QUIC');
        } else if (session.closed) {
          if (s.connected) {
            _lostReserve(s);
          } else if (!s.caller) {
            _voice(s);
          } else {
            fire(_announce(s, {'noQuic': true}));
          }
        }
      });
    s.quic = session;
    if (!s.caller) {
      s.quicLimit = Timer(const Duration(seconds: 9), () => _voice(s));
    }
    fire(session.start());
  }

  void _reserveSignal(_RtcSession s, Map<String, dynamic> msg) {
    if (!s.capable || !_eligible(s) || s.ready.isCompleted) return;
    switch (msg['k']) {
      case 'retry192':
        _propose(s);
      case 'reserve192':
        if (!s.caller || s.reserve) return;
        _detachIce(s);
        s.enhanced = msg['enhanced193'] == 1;
        final voice = msg['voice'] == true ||
            (_core.state.settings.maximum && (!s.video || s.enhanced));
        if (_core.state.call?.status == 'ringing') {
          fire(_core.calls.onSignal(s.peer, {...msg, 'k': 'accept'}, viaRelay: true));
        }
        fire(_post(s.peer, {'id': s.id, 'k': 'ack192', 'voice': voice},
            needed: () => s.reserve && _eligible(s)));
        if (voice) { _voice(s); } else { _quic(s); }
      case 'ack192':
        if (s.caller || s.reserve || !s.proposed) return;
        _detachIce(s);
        if (msg['voice'] == true || (_core.state.settings.maximum && !s.video)) {
          _voice(s);
        } else {
          _quic(s);
        }
      case 'path192':
        if (!s.reserve) return;
        if (s.caller && msg['onion'] != null) {
          _voice(s);
          final onion = s.onion;
          if (onion != null) fire(onion.dial(msg['onion'], msg['token']));
        } else if (!s.caller && msg['noQuic'] == true) {
          _voice(s);
        } else {
          final quic = s.quic;
          if (quic != null) fire(quic.input(msg));
        }
    }
  }
}
