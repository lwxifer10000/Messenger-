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
    // The existing media watchdog checks probe deadlines in _recover.
    s.probeAnchor = s.trialClock.elapsedMilliseconds;
    s.probeAttempts = 0;
    if (s.onion == null) return;
    _openVisual(s);
    final early = s.earlyVideo;
    s.earlyVideo = null;
    if (early != null) _enhancedSignal(s, early);
  }

  // Only the original recipient publishes a replacement. A revision is
  // scoped to this audio connection and never restarts the camera or ICE.
  static const _videoBackoff = [1, 4];

  void _clearDeferredVideo(_RtcSession s) {
    s.deferredExpiry?.cancel();
    s.deferredExpiry = null;
    s.deferredVideo = null;
  }

  // The other end can exhaust all its announcements before we see EOF.
  // Retain one authenticated intent for this live channel. Retransmissions
  // cannot extend its lifetime. Never close a socket on this signal alone.
  void _deferVideo(_RtcSession s, Map<String, dynamic> msg) {
    if (!s.manualVideo || !s.visualReady || s.visual == null ||
        s.visualRevision < _videoBackoff.length || !_usingReserve(s) ||
        s.deferredVideo != null) {
      return;
    }
    final stamp = msg['ts'];
    if (stamp is! int) return;
    final ttl = min(35000, 40000 - (now() - stamp).abs());
    if (ttl <= 0) return;
    s.deferredVideo = {
      'k': 'video193', 'attempt': s.attempt, 'ts': stamp,
      if (s.caller) ...{
        'videoRev': msg['videoRev'], 'onion': msg['onion'], 'token': msg['token'],
      } else ...{
        'videoRetry': msg['videoRetry'], 'videoRequest228': msg['videoRequest228'],
      },
    };
    s.deferredExpiry = Timer(Duration(milliseconds: ttl), () => _clearDeferredVideo(s));
  }

  void _detachVisual(_RtcSession s) {
    _clearDeferredVideo(s);
    s.videoDeadline?.cancel();
    s.visualResend?.cancel();
    s.visualResend = null;
    s.visual?.close();
    s.visual = null;
    s.visualReady = false;
    s.peerCodecMask = null;
    s.peerCodecFeedback = false;
    s.localCodecKnown = false;
    s.localCodecMask = 0;
    s.visualReceive = Future<void>.value();
    s.visualPackets = s.visualBytes = 0;
    s.window.reset(preserveAudio: true);
    _routeLabel(s, 'Tor · Onion Audio');
    final video = _core.calls.video;
    video?.directRemoteOff();
    video?.stop(problem: 'callTorVideoLost');
  }

  bool _canRetryVisual(_RtcSession s) =>
      s.manualVideo && s.visualExhausted && s.visual == null &&
      s.onion != null && _usingReserve(s) &&
      _core.state.call?.status == 'active' &&
      _core.state.call?['reconnecting'] != true;

  void _exhaustVisual(_RtcSession s) {
    s.visualResend?.cancel();
    s.visualResend = null;
    s.visualExhausted = true;
    s.manualPending = false;
    _core.calls.video?.stop(problem: 'callTorVideoLost');
    _core.state.touch();
  }

  void _retryVisual(_RtcSession s) {
    s.visualExhausted = false;
    s.manualPending = true;
    s.metrics.videoManual++;
    if (s.caller) {
      _requestVisual(s, manual: true);
    } else {
      // Manual retries use fresh revisions and never reset the automatic
      // budget, even if an earlier offer failed to reach this phone.
      s.visualRevision = max(s.visualRevision, _videoBackoff.length) + 1;
      _openVisual(s);
    }
    _core.state.touch();
  }

  // EOF often reaches the two phones at different times. Repeat only the
  // same manual request or offer, never create another channel, reset the
  // budget or tear down a working socket because the other end lost video.
  Future<void> _announceManualVideo(
    _RtcSession s,
    Map<String, Object?> message,
    bool Function() current,
    void Function() failed, {
    int index = 0,
    bool submitted = false,
  }) async {
    bool needed() => current() && s.manualPending && !s.visualReady;
    if (!needed()) return;
    final posted = await _post(s.peer, message, needed: needed);
    if (!needed()) return;
    if (index >= _videoBackoff.length) {
      if (!submitted && !posted) failed();
      return;
    }
    s.visualResend?.cancel();
    s.visualResend = Timer(Duration(seconds: _videoBackoff[index]), () {
      fire(_announceManualVideo(s, message, current, failed,
          index: index + 1, submitted: submitted || posted));
    });
  }

  Future<void> _announceVisual(
    _RtcSession s, Map<String, Object?> data, bool Function() current,
  ) async {
    for (var i = 0; i < 4 && current(); i++) {
      if (available(s.peer)) {
        s.visualSignalAttempts = min(1024, s.visualSignalAttempts + 1);
        if (await _post(s.peer, data, needed: current)) return;
      }
      if (i < 3) await Future<void>.delayed(const Duration(milliseconds: 350));
    }
  }

  void _requestVisual(_RtcSession s, {bool manual = false}) {
    final audio = s.onion;
    final revision = s.visualRevision;
    final request = manual ? ++s.manualRequest : s.manualRequest;
    bool waiting() => audio != null && identical(audio, s.onion) &&
        s.visual == null && s.visualRevision == revision &&
        request == s.manualRequest && !s.visualExhausted && _usingReserve(s);
    s.videoDeadline?.cancel();
    s.videoDeadline = Timer(const Duration(seconds: 45), () {
      if (waiting()) _exhaustVisual(s);
    });
    final requestData = {
      'id': s.id, 'k': 'video193', 'attempt': s.attempt,
      'videoRetry': revision,
      if (manual) 'videoRequest228': request,
    };
    if (manual) {
      fire(_announceManualVideo(s, requestData, waiting, () {
        s.videoDeadline?.cancel();
        _exhaustVisual(s);
      }));
    } else {
      fire(_announceVisual(s, requestData, waiting));
    }
  }

  void _lostVisual(_RtcSession s) {
    if (!_usingReserve(s) || s.visual == null) return;
    if (s.visualReady) s.metrics.videoDrops++;
    final pending = s.deferredVideo;
    _detachVisual(s);
    final revision = s.visualRevision;
    if (revision >= _videoBackoff.length) {
      _exhaustVisual(s);
      // Recheck the audio attempt, eligibility and age even if Android
      // suspended this process before it could run the expiry timer.
      if (pending != null && _canRetryVisual(s) &&
          (now() - (pending['ts'] as int)).abs() < 40000) {
        _enhancedSignal(s, pending);
      }
      return;
    }
    if (s.caller) {
      // The host may not have noticed the broken stream yet. If it did,
      // this request is already stale and cannot tear down the new stream.
      _requestVisual(s);
    } else {
      final audio = s.onion;
      s.visualRevision++;
      s.videoDeadline = Timer(Duration(seconds: _videoBackoff[revision]), () {
        if (identical(audio, s.onion)) _openVisual(s);
      });
    }
  }

  void _openVisual(_RtcSession s) {
    if (!_usingReserve(s) || s.onion == null || s.visual != null) return;
    s.videoDeadline?.cancel();
    s.visualResend?.cancel();
    s.visualResend = null;
    s.visualExhausted = false;
    late final OnionAudio channel;
    bool current() => identical(s.visual, channel) && _usingReserve(s);
    void ready() {
      if (!current()) return;
      if (s.visualRevision > 0) s.metrics.videoRestores++;
      s.visualReady = true;
      s.manualPending = false;
      s.videoDeadline?.cancel();
      s.visualResend?.cancel();
      s.visualResend = null;
      _routeLabel(s, 'Tor · Onion Video');
      if (s.codec239) fire(_announceCodecs(s, current));
    }
    void lost() {
      if (current()) _lostVisual(s);
    }
    s.visualReceive = Future<void>.value();
    s.visualPackets = s.visualBytes = 0;
    channel = s.visual = OnionAudio(audioControl ?? NativeAudioControl(),
        current, ready, (data) => _onionPacket(s, data, true),
        lost, video: true, feedback: true, receiptLimit: s.codec239 ? 12 : 4);
    s.videoDeadline = Timer(const Duration(seconds: 45), lost);
    if (!s.caller) {
      fire(channel.host((id, key) async {
        if (!current()) return;
        final offer = {
          'id': s.id, 'k': 'video193', 'onion': id, 'token': key,
          'attempt': s.attempt, 'videoRev': s.visualRevision,
        };
        if (s.manualPending) {
          await _announceManualVideo(s, offer, current, lost);
        } else {
          await _announceVisual(s, offer, () => current() && !s.visualReady);
        }
      }));
    }
  }

  // Advertise only bounded codec bits, never the hardware model, using
  // the existing accepted, authenticated video193 signaling envelope.
  Future<void> _announceCodecs(_RtcSession s, bool Function() current) async {
    final attempt = s.attempt, revision = s.visualRevision;
    final mask = await AndroidCallCamera.codecCapabilities();
    if (!current() || s.attempt != attempt || s.visualRevision != revision) return;
    s.localCodecMask = mask;
    s.localCodecKnown = true;
    for (var i = 0; i < 3 && current(); i++) {
      if (s.visualRevision != revision || s.attempt != attempt) return;
      await _post(s.peer, {
        'id': s.id, 'k': 'video193', 'attempt': attempt,
        'videoRev': revision, 'codecCaps239': mask, 'codecPressure240': 1,
      }, needed: current);
      if (i < 2) await Future<void>.delayed(const Duration(milliseconds: 650));
    }
  }

  Future<bool> _onionSend(_RtcSession s, Uint8List data) async {
    final audio = s.onion!;
    final overlay = s.overlay?.media;
    final candidate = _overlayCurrent(s) && overlay?.ready == true;
    if (data.first != videoTag) {
      s.feedback?.sent(data);
      if (overlay != null && candidate && await overlay.send(OverlayMediaPacketKind.audio, data)) {
        if (!identical(audio, s.onion) || !_eligible(s)) return false;
        s.overlayTxAudio += data.length;
        return true;
      }
      if (!identical(audio, s.onion) || !_eligible(s)) return false;
      final ok = await audio.send(data);
      if (!identical(audio, s.onion)) return false;
      if (ok && candidate) s.torFallback..reset()..start();
      if (ok) s.metrics.txAudio += data.length;
      if (!ok) {
        s.window.congested(audio: true);
        s.feedback?.refused(data);
      }
      return ok;
    }
    final channel = s.visual;
    s.window.codecMode = s.negotiatedCodecs != 0 &&
        (_core.calls.video?.sendingCodec ?? 0) != 0;
    if (!s.visualReady || channel == null ||
        (!candidate && (!audio.writable || !channel.writable)) ||
        !s.window.admit(data)) { return false; }
    if (overlay != null && candidate && await overlay.send(OverlayMediaPacketKind.video, data)) {
      if (!identical(channel, s.visual) || !_eligible(s)) return false;
      s.overlayTxVideo += data.length;
      return true;
    }
    if (!identical(channel, s.visual) || !_eligible(s)) return false;
    if (!audio.writable || !channel.writable) {
      s.window.discard(data);
      return false;
    }
    final ok = await channel.send(data);
    if (!identical(channel, s.visual)) return false;
    if (ok && candidate) s.torFallback..reset()..start();
    if (ok) s.metrics.txVideo += data.length;
    if (!ok) s.window.discard(data);
    return ok;
  }

  void _overlayPacket(_RtcSession s, OverlayCallNegotiation candidate,
      OverlayMediaPacketKind kind, Uint8List bytes) {
    final media = candidate.media;
    bool current() => media != null && identical(s.overlay, candidate) &&
        identical(candidate.media, media) && _overlayCurrent(s) && media.canReceive;
    if (!current() || bytes.isEmpty) return;
    if (kind == OverlayMediaPacketKind.control) {
      // The proof protocol has already separated its own control records.
      if (bytes.length != 18 || bytes.first > 1 || bytes[1] != CallFeedback.receiptTag) return;
      final receipt = Uint8List.sublistView(bytes, 1);
      if (bytes.first == 1) {
        s.window.receipt(receipt);
      } else {
        final sample = s.feedback?.receive(receipt);
        if (sample != null) {
          s.window.audioSample(sample);
          s.metrics.peakRtt = max(s.metrics.peakRtt, s.feedback?.rttMs ?? 0);
        }
      }
      return;
    }
    final video = kind == OverlayMediaPacketKind.video;
    if (video ? (!s.visualReady || bytes.first != videoTag || bytes.length < 30)
        : (bytes.first != frameTag || bytes.length < 29)) { return; }
    Future<void> reply(Uint8List receipt) async {
      final control = Uint8List.fromList([video ? 1 : 0, ...receipt]);
      if (current() && await media!.send(OverlayMediaPacketKind.control, control)) return;
      // Preserve the established authenticated feedback path on congestion
      // or loss; never fall back to a public or direct Internet socket.
      if (!_usingReserve(s)) return;
      final tor = video ? s.visual : s.onion;
      if (tor != null) await tor.send(receipt);
    }
    void ack() {
      if (!current()) return;
      s.privateTraffic..reset()..start();
      if (video) {
        s.overlayRxVideo += bytes.length;
        final receipt = Uint8List(17)..first = CallFeedback.receiptTag;
        receipt.setRange(1, 17, bytes, bytes.length - 16);
        fire(reply(receipt));
      } else {
        s.overlayRxAudio += bytes.length;
        final receipt = s.feedback?.reply(bytes);
        if (receipt != null) fire(reply(receipt));
      }
    }
    Future<void> deliver() => _core.calls.onMedia(bytes, null,
        relayPeer: s.peer, active: current, onAudio: ack, onVideo: ack);
    if (!video || !s.codec239) {
      fire(deliver());
    } else {
      if (s.overlayVideoPackets >= 12 || s.overlayVideoBytes + bytes.length > 180000) return;
      s.overlayVideoPackets++;
      s.overlayVideoBytes += bytes.length;
      s.overlayVideoReceive = s.overlayVideoReceive.then((_) async {
        if (current()) await deliver();
      }).catchError((Object _) {}).whenComplete(() {
        if (identical(s.overlay, candidate)) {
          s.overlayVideoPackets--;
          s.overlayVideoBytes -= bytes.length;
        }
      });
      fire(s.overlayVideoReceive);
    }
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
    Future<void> deliver() => _core.calls.onMedia(bytes, null,
        relayPeer: s.peer, active: current, onAudio: ack, onVideo: ack);
    if (!video || !s.codec239) {
      fire(deliver());
    } else {
      // TCP is ordered but asynchronous decryption need not be. Predictive
      // frames need order; cap both queued packets and memory. A gap causes
      // the decoder to wait for a fresh keyframe, never replay stale video.
      if (s.visualPackets >= 12 || s.visualBytes + bytes.length > 180000) return;
      s.visualPackets++;
      s.visualBytes += bytes.length;
      s.visualReceive = s.visualReceive.then((_) async {
        if (current()) await deliver();
      }).catchError((Object _) {}).whenComplete(() {
        if (identical(s.visual, source)) {
          s.visualPackets--;
          s.visualBytes -= bytes.length;
        }
      });
      fire(s.visualReceive);
    }
  }

  void _enhancedSignal(_RtcSession s, Map<String, dynamic> msg) {
    if (!s.enhanced || !s.reserve || !_eligible(s)) return;
    final kind = msg['k'];
    if (kind == 'video193') {
      if (s.onion == null) return;
      if (msg.containsKey('codecCaps239')) {
        final mask = msg['codecCaps239'];
        if (s.codec239 && s.visual != null && msg['attempt'] == s.attempt &&
            msg['videoRev'] == s.visualRevision && mask is int &&
            mask >= 0 && mask <= 7 && s.peerCodecMask == null) {
          s.peerCodecMask = mask;
          s.peerCodecFeedback = msg['codecPressure240'] == 1;
        }
        return;
      }
      final attempt = msg['attempt'];
      if (attempt != null && (attempt is! int || attempt != s.attempt)) return;
      if (!s.caller) {
        final retry = msg['videoRetry'];
        if (attempt == null || retry is! int || retry < 0 ||
            retry > s.visualRevision) {
          return;
        }
        final request = msg['videoRequest228'];
        if (request != null) {
          // A lost offer can leave the caller one or more revisions behind.
          // Only a new explicit request can advance an exhausted host.
          if (request is int && request > s.manualRequest) {
            if (_canRetryVisual(s)) {
              s.manualRequest = request;
              _retryVisual(s);
            } else if (retry == s.visualRevision) {
              _deferVideo(s, msg);
            }
          }
        } else if (retry == s.visualRevision && retry < _videoBackoff.length) {
          _lostVisual(s);
        }
        return;
      }
      // An older peer can still announce its original, unversioned route.
      final revision = msg['videoRev'] ?? 0;
      if (revision is! int || revision < s.visualRevision ||
          (revision != 0 && attempt == null) ||
          !OnionAudio.validOffer(msg['onion'], msg['token'])) {
        return;
      }
      if (revision > _videoBackoff.length) {
        if (!s.manualVideo || revision == s.visualRevision || !_usingReserve(s)) return;
        if (s.visual != null || (!s.visualExhausted && !s.manualPending)) {
          _deferVideo(s, msg);
          return;
        }
      }
      if (!s.connected) {
        if (revision >= (s.earlyVideo?['videoRev'] ?? 0)) s.earlyVideo = msg;
        return;
      }
      if (revision > s.visualRevision) {
        // A fresh offer may arrive before the previous socket reports EOF.
        if (s.visual != null) _detachVisual(s);
        if (revision > _videoBackoff.length && !s.manualPending) {
          s.metrics.videoManual++;
          s.manualPending = true;
        }
        s.visualRevision = revision;
        _openVisual(s);
      }
      final visual = s.visual;
      if (s.visualReady || visual == null) return;
      fire(visual.dial(msg['onion'], msg['token']));
      return;
    }
    if (s.torTest || _core.privateOnlineCalls) return;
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
    if (s.torTest || _core.privateOnlineCalls || !_usingReserve(s) || !available(s.peer) || s.trial != null ||
        _core.state.call?.status != 'active' || s.caller != (offer != null) ||
        s.trialClock.elapsedMilliseconds - s.lastTrial <
            (s.trialGeneration == _core.internet.generation ? 15000 : 4000)) {
      return;
    }
    s.lastTrial = s.trialClock.elapsedMilliseconds;
    s.probeAnchor = s.lastTrial;
    s.probeAttempts = s.trialGeneration == _core.internet.generation
        ? min(2, s.probeAttempts + 1) : 0;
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
