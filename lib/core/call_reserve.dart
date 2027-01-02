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
    _retireOverlay(s);
    s.metrics.clock.stop();
    s.deadline?.cancel();
    s.reserve = false;
    _discardTrial(s);
    s.videoDeadline?.cancel();
    _clearDeferredVideo(s);
    s.visualResend?.cancel();
    s.visualResend = null;
    s.visual?.close();
    s.visual = null;
    s.visualReady = false;
    s.codec239 = false;
    s.localCodecMask = 0;
    s.localCodecKnown = false;
    s.peerCodecMask = null;
    s.peerCodecFeedback = false;
    s.visualRevision = 0;
    s.visualExhausted = false;
    s.manualVideo = false;
    s.manualPending = false;
    s.manualRequest = 0;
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
    s.proposed = false;
    s.earlyVideo = null;
  }

  void _frames(_RtcSession s) {
    s.hot = s.enhanced = true;
    _core.state.call = {...?_core.state.call, 'frameTransport': true};
  }

  bool _switchable(_RtcSession s) =>
      !s.ready.isCompleted || (s.hot && _canResume(s));

  void _propose(_RtcSession s) {
    if (s.caller || !identical(s, _session) || !s.capable || !_switchable(s) ||
        s.reserve || s.proposed || s.accept == null ||
        _core.state.call?.id != s.id || _core.state.call?.status == 'ended' ||
        s.profile != _core.state.settings.profile ||
        s.identity != _core.contactOf(s.peer)?.ik || !active(s.peer)) {
      return;
    }
    // A validated network can disappear while ICE is gathering. Do not
    // consume an attempt until the authenticated signaling path is back.
    if (!available(s.peer)) {
      s.deadline?.cancel();
      s.deadline = Timer(const Duration(seconds: 1), () => _propose(s));
      return;
    }
    if (!_eligible(s)) return;
    if (s.enhanced && s.torTest) _warmLokinet(s);
    s.proposed = true;
    final attempt = ++s.attempt;
    s.deadline?.cancel();
    s.deadline = Timer(Duration(seconds: attempt == 1 ? 4 : 9), () {
      if (!identical(s, _session) || s.reserve || attempt != s.attempt) return;
      s.proposed = false;
      if (!s.connected || (s.hot && _canResume(s))) _propose(s);
    });
    fire(_post(s.peer, {
      ...s.accept!,
      'k': 'reserve192',
      if (s.torTest) 'torOnly200': 1,
      if (s.enhanced) 'enhanced193': 1,
      if (s.enhanced) 'media242': _core.onlineTransportPolicy.mediaCapabilities,
      // A Tor-only caller receives reserve192 rather than the ordinary
      // ICE accept, so advertise negotiated recovery on this path as well.
      if (s.resumable) 'resume': 1,
      if (s.enhanced) 'manualVideo228': 1,
      if (s.enhanced && _core.calls.camera is AndroidCallCamera) 'codec239': 1,
      'voice': true, 'attempt': attempt,
    }, needed: () => _eligible(s) && _switchable(s) && !s.reserve && s.proposed && attempt == s.attempt));
  }

  bool _rescue(_RtcSession s) {
    if (!s.capable || !_eligible(s) || !_switchable(s) || s.reserve) return false;
    if (s.rescueClock.isRunning && s.rescueClock.elapsedMilliseconds < 3500) {
      return true;
    }
    s.rescueClock..reset()..start();
    if (s.caller) {
      fire(_requestReserve(s));
    } else {
      _propose(s);
    }
    return true;
  }

  Future<void> _requestReserve(_RtcSession s) async {
    final revision = s.revision;
    final silentLink = s.connected;
    bool needed() => _eligible(s) && _switchable(s) && !s.reserve &&
        (silentLink || !s.connected) && s.revision == revision;
    for (var i = 0; i < 7 && needed(); i++) {
      if (available(s.peer) && await _post(s.peer,
          {'id': s.id, 'k': 'retry192'}, needed: needed)) {
        return;
      }
      if (i < 6) await Future<void>.delayed(const Duration(milliseconds: 500));
    }
  }

  void _detachIce(_RtcSession s) {
    s.retry?.cancel();
    s.deadline?.cancel();
    s.reserve = true;
    s.connected = false;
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
    if (!_eligible(s) || !s.reserve || !_switchable(s)) return;
    s.deadline?.cancel();
    s.connected = true;
    s.generation = _core.internet.generation;
    if (s.overlayEpoch != s.generation) s.overlayAttempted = false;
    s.metrics.setup.stop();
    s.metrics.setupMs = s.metrics.setup.elapsedMilliseconds;
    s.metrics.connections++;
    s.metrics.opened = true;
    s.metrics.clock.start();
    _routeLabel(s, label);
    if (s.enhanced) _enableExtras(s);
    if (!s.ready.isCompleted) {
      s.ready.complete(true);
    } else {
      s.reopened = Stopwatch()..start();
      _core.calls.transportReady(s.peer, s.id);
    }
    if (_overlayCurrent(s) && s.caller) fire(_offerOverlay(s));
  }

  void _lostReserve(_RtcSession s) {
    if (!identical(_session, s) || !s.reserve || !s.connected) return;
    s.connected = false;
    s.metrics.audioDrops++;
    _releaseReserve(s);
    _core.calls.repairingControl(s.peer, s.id);
  }

  void _packet(_RtcSession s, Uint8List data) {
    final audio = s.onion;
    bool current() => audio != null && identical(audio, s.onion) && s.reserve && s.connected && _eligible(s);
    if (!current() || data.isEmpty || data.length > 60030) return;
    fire(_core.calls.onMedia(data, null, relayPeer: s.peer, active: current));
  }

  Future<void> _announce(_RtcSession s, Map<String, Object?> data) async {
    final audio = s.onion;
    bool valid() => audio != null && identical(audio, s.onion) && s.reserve && _eligible(s) && !s.connected && _switchable(s);
    // A failed local enqueue must not strand the already published onion.
    // Retry the same endpoint only while this accepted attempt is current.
    for (var i = 0; i < 4 && valid(); i++) {
      if (available(s.peer)) {
        s.audioOfferAttempts = min(1024, s.audioOfferAttempts + 1);
        if (await _post(s.peer,
            {...data, 'id': s.id, 'k': 'path192', 'attempt': s.attempt},
            needed: valid)) {
          return;
        }
      }
      if (i < 3) await Future<void>.delayed(const Duration(milliseconds: 350));
    }
  }

  void _warmLokinet(_RtcSession s, {bool outgoingRinging = false}) {
    final provider = _core.overlayCallProvider;
    if (provider is! LocalCallWarmup || s.cancelWarmup != null ||
        !_core.privateOnlineCalls || !_eligible(s)) { return; }
    final epoch = _core.internet.generation;
    bool valid() => epoch == _core.internet.generation && _eligible(s) &&
        _core.privateOnlineCalls && !_core.state.settings.maximum &&
        _lokinetHistory.mayPrepare(epoch: epoch,
          profile: _core.onlineTransportPolicy.commonMedia(s.remoteMedia),
          acceptedHere: s.acceptedHere,
          lowPower: _core.mobile._lowPower, outgoingRinging: outgoingRinging && !s.reserve);
    if (!valid()) return;
    s.cancelWarmup = (provider as LocalCallWarmup).warm(s.id, s.peer, valid);
  }

  void _voice(_RtcSession s) {
    if (!_eligible(s) || !s.reserve || !_switchable(s) || s.onion != null) return;
    if (s.enhanced) _warmLokinet(s);
    s.window.reset();
    s.metrics.setup..reset()..start();
    late final OnionAudio channel;
    channel = s.onion = OnionAudio(audioControl ?? NativeAudioControl(),
        () => identical(s.onion, channel) && _eligible(s) && s.reserve,
        () => _openedReserve(s, 'Tor · Onion Audio'),
        (data) => s.enhanced ? _onionPacket(s, data, false) : _packet(s, data),
        () { if (identical(s.onion, channel)) _lostReserve(s); }, feedback: s.enhanced);
    // During an established private call, a failed replacement host/dial
    // must not strand the session in reserve=true/connected=false. The
    // original call manager still owns the total recovery deadline.
    if (s.ready.isCompleted && s.torTest && s.resumable) {
      final attempt = s.attempt;
      s.deadline?.cancel();
      s.deadline = Timer(const Duration(seconds: 15), () {
        // Retiring a stalled private transport is safe even if Tor or the
        // network is temporarily unavailable; do not require eligibility
        // to close it. The next retry must revalidate the route.
        if (!identical(_session, s) || _core.state.call?.id != s.id ||
            !s.reserve || s.connected || !identical(s.onion, channel) ||
            s.attempt != attempt) {
          return;
        }
        _releaseReserve(s);
        _core.calls.repairingControl(s.peer, s.id);
      });
    }
    if (!s.caller) {
      fire(channel.host((id, key) => _announce(s, {'onion': id, 'token': key})));
    }
  }

  void _ackReserve(_RtcSession s, int attempt) {
    fire(_post(s.peer, {
      'id': s.id, 'k': 'ack192', 'voice': true, 'attempt': attempt,
      if (s.manualVideo) 'manualVideo228': 1,
      if (s.codec239) 'codec239': 1,
    },
        needed: () => s.reserve && s.attempt == attempt && _eligible(s)));
  }

  void _reserveSignal(_RtcSession s, Map<String, dynamic> msg) {
    if (!s.capable || !_eligible(s) || !_switchable(s)) return;
    switch (msg['k']) {
      case 'retry192':
        // ICE can report a loss on just one side of an otherwise active call.
        _propose(s);
      case 'reserve192':
        if (!s.caller || (s.reserve && s.connected)) return;
        final peerRequiresTor = msg['torOnly200'] == 1;
        if ((s.torTest || peerRequiresTor) &&
            (!peerRequiresTor || msg['enhanced193'] != 1 ||
                msg['hotOnion'] != 1)) { return; }
        final attempt = msg['attempt'] ?? 1;
        if (attempt is! int || attempt <= s.attempt) return;
        if (s.reserve && ((msg['enhanced193'] == 1) != s.enhanced ||
            (msg['hotOnion'] == 1) != s.hot)) {
          return;
        }
        // The authenticated recipient can require a strictly private route
        // even when the caller uses Performance. Pin that restriction for
        // the entire session, including network recovery and video probes.
        if (peerRequiresTor) {
          s.torTest = true;
          _core.state.call = {...?_core.state.call, 'torTest': true};
        }
        // The authenticated reserve proposal is the accept message in
        // Tor-only setup. Never lose the bilateral resume capability.
        if (msg['resume'] == 1) s.resumable = true;
        if (s.reserve) {
          // The previous ACK may have been lost. A newer authenticated
          // proposal can only refresh the ACK, never restart media or ICE.
          s.attempt = attempt;
          _ackReserve(s, attempt);
          return;
        }
        s.attempt = attempt;
        _detachIce(s);
        s.remoteMedia = msg['media242'];
        s.enhanced = msg['enhanced193'] == 1;
        s.manualVideo = s.enhanced && msg['manualVideo228'] == 1;
        s.codec239 = s.enhanced && msg['codec239'] == 1 &&
            _core.calls.camera is AndroidCallCamera;
        if (msg['hotOnion'] == 1) _frames(s);
        if (_core.state.call?.status == 'ringing') {
          fire(_core.calls.onSignal(s.peer, {...msg, 'k': 'accept'}, viaRelay: true));
        }
        _ackReserve(s, attempt);
        _voice(s);
      case 'ack192':
        if (s.caller || s.reserve || !s.proposed ||
            (msg['attempt'] ?? 1) != s.attempt) {
          return;
        }
        _detachIce(s);
        s.manualVideo = s.enhanced && msg['manualVideo228'] == 1;
        s.codec239 = s.enhanced && msg['codec239'] == 1 &&
            _core.calls.camera is AndroidCallCamera;
        _voice(s);
      case 'path192':
        if (!s.reserve || (msg['attempt'] ?? 1) != s.attempt) return;
        if (s.caller && msg['onion'] != null) {
          _voice(s);
          final onion = s.onion;
          if (onion != null) fire(onion.dial(msg['onion'], msg['token']));
        }
    }
  }
}
