part of 'messenger_core.dart';

extension _ReserveVideo on SimplexCalls {
  bool _usingReserve(_RtcSession s) =>
      s.reserve && s.connected && s.enhanced && _eligible(s);

  void _enableExtras(_RtcSession s) {
    s.feedback = CallFeedback();
    s.resumable = true;
    _core.state.call = {...?_core.state.call, 'frameTransport': true};
    s.trialGeneration = s.generation;
    s.trialClock.start();
    if (!s.torTest && !s.caller) {
      s.retryDirect?.cancel();
      s.retryDirect = Timer.periodic(const Duration(seconds: 45), (timer) {
        if (!_usingReserve(s) || s.torTest) return;
        // A network change has its own immediate trial in _recover.
        if (_core.mobile._lowPower && timer.tick.isOdd &&
            s.trialGeneration == _core.internet.generation) {
          return;
        }
        _tryDirect(s);
      });
    }
    if (s.onion == null) return;
    late final OnionAudio channel;
    bool current() => identical(s.visual, channel) && _usingReserve(s);
    void ready() {
      if (!current()) return;
      s.visualReady = true;
      s.videoDeadline?.cancel();
      _routeLabel(s, 'Tor · Onion Video');
    }
    void lost() {
      if (!current()) return;
      s.visualReady = false;
      s.visual?.close();
      _routeLabel(s, 'Tor · Onion Audio');
      _core.calls.video?.stop(problem: 'callVideoNetwork');
    }
    channel = s.visual = OnionAudio(audioControl ?? NativeAudioControl(),
        current, ready, (data) => _onionPacket(s, data, true),
        lost, video: true, feedback: true);
    s.videoDeadline = Timer(const Duration(seconds: 45), lost);
    if (!s.caller) {
      fire(channel.host((id, key) async {
        if (!current()) return;
        await _post(s.peer, {'id': s.id, 'k': 'video193', 'onion': id, 'token': key},
            needed: current);
      }));
    } else {
      final early = s.earlyVideo;
      s.earlyVideo = null;
      if (early != null) fire(channel.dial(early['onion'], early['token']));
    }
  }

  Future<bool> _onionSend(_RtcSession s, Uint8List data) async {
    final audio = s.onion!;
    if (data.first != videoTag) {
      s.feedback?.sent(data);
      final ok = await audio.send(data);
      if (!identical(audio, s.onion)) return false;
      if (ok) s.metrics.txAudio += data.length;
      if (!ok) {
        s.window.congested(audio: true);
        s.feedback?.refused(data);
      }
      return ok;
    }
    final channel = s.visual;
    if (!s.visualReady || channel == null || !audio.writable ||
        !channel.writable || !s.window.admit(data)) {
      return false;
    }
    final ok = await channel.send(data);
    if (!identical(channel, s.visual)) return false;
    if (ok) s.metrics.txVideo += data.length;
    if (!ok) s.window.discard(data);
    return ok;
  }

  void _onionPacket(_RtcSession s, Uint8List bytes, bool video) {
    // A reconnect can replace both channels without replacing the call.
    final source = video ? s.visual : s.onion;
    bool current() => source != null && identical(source, video ? s.visual : s.onion) &&
        _usingReserve(s) && (!video || s.visualReady);
    if (!current()) return;
    if (bytes.first == CallFeedback.receiptTag) {
      if (video) {
        s.window.receipt(bytes);
      } else {
        final sample = s.feedback?.receive(bytes);
        if (sample != null) s.window.audioSample(sample);
        s.metrics.peakRtt = max(s.metrics.peakRtt, s.feedback?.rttMs ?? 0);
      }
      return;
    }
    void ack() {
      if (!current()) return;
      if (video) {
        s.metrics.rxVideo += bytes.length;
        final reply = Uint8List(17)..first = CallFeedback.receiptTag;
        reply.setRange(1, 17, bytes, bytes.length - 16);
        final visual = s.visual;
        if (visual != null) fire(visual.send(reply));
      } else {
        s.metrics.rxAudio += bytes.length;
        final reply = s.feedback?.reply(bytes);
        if (reply != null) fire(s.onion!.send(reply));
      }
    }
    fire(_core.calls.onMedia(bytes, null, relayPeer: s.peer, active: current,
        onAudio: ack, onVideo: ack));
  }

  void _enhancedSignal(_RtcSession s, Map<String, dynamic> msg) {
    if (!s.enhanced || !s.reserve || !_eligible(s)) return;
    final kind = msg['k'];
    if (kind == 'video193') {
      if (!s.caller || s.onion == null || s.visualReady) return;
      final visual = s.visual;
      if (visual == null) {
        s.earlyVideo ??= msg;
      } else {
        fire(visual.dial(msg['onion'], msg['token']));
      }
      return;
    }
    final id = msg['trial'], sdp = msg['sdp'];
    if (id is! String || !RegExp(r'^[a-f0-9]{24}$').hasMatch(id) ||
        sdp is! String || !_validSdp(s.peer, sdp) || !_usingReserve(s)) {
      return;
    }
    if (kind == 'direct193' && s.caller) {
      _tryDirect(s, id: id, offer: sdp);
    } else if (kind == 'reply193' && !s.caller && s.trialId == id) {
      final link = s.trial;
      if (link != null) {
        fire(link.answer(sdp).catchError((Object _) {
          if (identical(s.trial, link)) _discardTrial(s);
        }));
      }
    }
  }

  void _discardTrial(_RtcSession s) {
    s.trialTimeout?.cancel();
    final link = s.trial;
    s.trial = null;
    s.trialId = null;
    if (link != null) fire(link.close());
  }

  // Never tear down a working reserve channel to test a new route.
  void _tryDirect(_RtcSession s, {String? id, String? offer}) {
    if (s.torTest || !_usingReserve(s) || !available(s.peer) || s.trial != null ||
        _core.state.call?.status != 'active' || s.caller != (offer != null) ||
        s.trialClock.elapsedMilliseconds - s.lastTrial <
            (s.trialGeneration == _core.internet.generation ? 15000 : 4000)) {
      return;
    }
    s.lastTrial = s.trialClock.elapsedMilliseconds;
    s.trialGeneration = _core.internet.generation;
    final trial = s.trialId = id ?? hex(random(12));
    final link = s.trial = _create!();
    // Never cut over from working Tor media using candidates gathered
    // on a previous network. A later trial will use the new generation.
    final generation = s.trialGeneration;
    bool pending() => identical(s.trial, link) && _usingReserve(s) &&
        generation == _core.internet.generation && available(s.peer);
    bool activeLink() => identical(s.link, link) && _eligible(s) && s.connected;
    void drop() {
      if (identical(s.trial, link)) _discardTrial(s);
    }
    s.trialTimeout = Timer(const Duration(seconds: 16), drop);
    final meter = CallFeedback();
    void packet(Uint8List data) {
      if (!activeLink() || data.isEmpty || data.length > 60030) return;
      if (data.first == CallFeedback.receiptTag) {
        meter.receive(data);
        return;
      }
      void ack() {
        final reply = meter.reply(data);
        if (reply != null && activeLink()) fire(link.send(reply));
      }
      fire(_core.calls.onMedia(data, null, relayPeer: s.peer,
          active: activeLink, onAudio: ack, onVideo: ack));
    }
    void connection(bool open) {
      if (!open) {
        if (identical(s.link, link)) _failed(s, link);
        drop();
        return;
      }
      if (!pending()) {
        drop();
        return;
      }
      s.trial = null;
      s.metrics.directReturns++;
      _releaseReserve(s);
      s.link = link;
      s.feedback = meter;
      s.revision++;
      s.posted = s.answered = true;
      s.generation = _core.internet.generation;
      s.reopened = Stopwatch()..start();
      _core.state.call = {...?_core.state.call, 'reserveRoute': null};
      _core.calls.transportReady(s.peer, s.id);
    }
    Future<void> negotiate() async {
      try {
        final sdp = await link.start(options(s.peer)!, offer, packet, connection);
        if (!pending() || !_validSdp(s.peer, sdp) ||
            !await _post(s.peer, {'id': s.id, 'trial': trial, 'sdp': sdp,
                'k': s.caller ? 'reply193' : 'direct193'}, needed: pending)) {
          drop();
        }
      } catch (_) { drop(); }
    }
    fire(negotiate());
  }
}
