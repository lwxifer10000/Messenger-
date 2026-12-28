part of 'messenger_core.dart';

class _RtcSession {
  _RtcSession(this.peer, this.id, this.caller);
  final String peer, id;
  final bool caller;
  RtcLink? link;
  CallFeedback? feedback;
  bool connected = false, answered = false;
  bool resumable = false, moving = false, retrySetup = false;
  bool posted = false, acceptedHere = false, preferBus = false;
  bool incremental = false;
  bool capable = false, proposed = false, reserve = false, video = false;
  Object? profile, identity;
  Map<String, Object?>? accept;
  Timer? deadline, quicLimit;
  IrohSession? quic;
  OnionAudio? onion, visual;
  bool enhanced = false, visualReady = false;
  Map<String, dynamic>? earlyVideo;
  final window = VideoWindow();
  Timer? retryDirect, trialTimeout, videoDeadline;
  RtcLink? trial;
  String? trialId;
  int trialGeneration = -1;
  final trialClock = Stopwatch();
  int lastTrial = -60000;
  String? pendingIce;
  Timer? retry;
  int revision = 0, generation = -1, setupRequests = 0;
  Stopwatch? lastAttempt, reopened;
  int quickRepairs = 0;
  bool requestedRepair = false;

  final ready = Completer<bool>();
}

// SMP carries only call control inside the authenticated Messenger envelope.
// Negotiate a single unordered WebRTC data channel after explicit acceptance.
// The call manager still owns the audio/video keys, permissions and replay checks.
class SimplexCalls {
  SimplexCalls._(this._core, this._create);
  AudioOnionControl? audioControl;
  final _Base _core;
  final RtcLink Function()? _create;
  Future<bool> Function(List<String>)? approveDirectCall;
  final _chatKeys = <String, String>{};
  String get _chatRoot => 'directChat/${_core.me.id}';
  bool chatAllowed(String peer) =>
      _chatKeys[peer] != null && _chatKeys[peer] == _core.contactOf(peer)?.ik;
  Future<void> setChatAllowed(String peer, bool enabled) async {
    final c = _core.contactOf(peer);
    if (enabled &&
        (c == null ||
            c.ik == null ||
            !c.identityVerified ||
            !_core._activeContact(peer) ||
            _core.state.settings.relayOnly ||
            _core.state.insecureStorage)) {
      throw StateError('contact verification required');
    }
    if (!enabled) {
      _chatKeys.remove(peer);
      _core._directChat.close(peer);
      _core.documents.cancelInternet(peer);
      await _core.db.del('kv', '$_chatRoot/$peer');
    } else {
      final key = c!.ik!;
      await _core.db.put('kv', '$_chatRoot/$peer', key);
      if (identical(c, _core.contactOf(peer)) && key == c.ik) {
        _chatKeys[peer] = key;
      }
    }
    _core.state.touch();
  }

  bool _canChat(String peer) =>
      chatAllowed(peer) &&
      !_core.state.settings.relayOnly &&
      !_core._suspendTraffic &&
      !_core.state.insecureStorage &&
      _core._activeContact(peer) &&
      _core.contactOf(peer)?.identityVerified == true &&
      _core.mobile.paired(peer) &&
      options(peer)?.direct == true;
  RtcOptions? _fileOptions(String peer) {
    final value = options(peer);
    if (_core.state.settings.maximum || _core._suspendTraffic) return null;
    return value?.direct == true && !_canChat(peer) ? null : value;
  }

  Future<bool> _approve(List<String> peers) async {
    final direct = peers.where((id) => options(id)?.direct == true).toList();
    if (direct.isEmpty) return true;
    final identity = {for (final id in direct) id: _core.contactOf(id)?.ik};
    final profile = _core.state.settings.profile;
    final prompt = approveDirectCall;
    if (prompt == null || _core._suspendTraffic || _core._delivery.closed) {
      return false;
    }
    try {
      return await prompt(List.unmodifiable(direct)) &&
          profile == _core.state.settings.profile &&
          !_core._suspendTraffic &&
          !_core._delivery.closed &&
          direct.every(
            (id) =>
                identity[id] != null &&
                _core.contactOf(id)?.ik == identity[id] &&
                allowed(id) &&
                options(id)?.direct == true,
          );
    } catch (_) {
      return false;
    }
  }

  bool _validSdp(String peer, Object? sdp) =>
      validRtcSdp(sdp, adaptive: true, direct: options(peer)?.direct == true);

  final _options = <String, RtcOptions?>{};
  final _ended = <String, int>{};
  _RtcSession? _session;

  bool get requireRelay => _core.state.settings.relayOnly;
  bool get supported => _create != null && _core.mobile.supported;
  RtcOptions? options(String id) {
    if (!supported || _core.state.insecureStorage) return null;
    // Never override a previous opt-out, invalid credentials or an explicit relay lock.
    if (!_options.containsKey(id) &&
        _core.mobile._known(id) &&
        _core.state.settings['relayOnly'] != true) {
      return const RtcOptions.direct();
    }
    final value = _options[id];
    if (requireRelay && value?.plainTurn == true) return null;
    return value;
  }

  // Maximum keeps signaling on Tor. A configured TLS relay never
  // silently turns into a direct connection when the relay fails.
  bool _privacyRoute(String id) {
    final route = options(id);
    return route != null &&
        (route.direct ? approveDirectCall != null : !route.plainTurn);
  }

  bool allowed(String id) =>
      options(id) != null &&
      !_core._delivery.closed &&
      !_core.internet.radioOnly &&
      _core.mobile._known(id) &&
      _core.canCall(_core.contactOf(id));
  // Only an already authenticated, authorized private link can replace
  // SMP signaling. Never initiate discovery or change the media policy.
  bool _privateSignal(String id, [PrivateRoute? via]) {
    final mobile = _core.mobile;
    if (_core.state.settings.maximum || mobile._tor || !mobile._allowed ||
        _core._suspendTraffic || !mobile._known(id) ||
        !mobile._configuredPrivate(id)) {
      return false;
    }
    bool usable(PrivateRoute route) =>
        (via == null || route == via) && route != PrivateRoute.session &&
        mobile._routeReady(id, route) && mobile.eligible(id,
            route == PrivateRoute.nostr ? DeliveryPath.nostr : DeliveryPath.briar);
    return mobile._private[id]!.link.routes.any(usable);
  }

  Future<bool> _postPrivate(String id, Map<String, Object?> frame,
      bool Function()? needed) async {
    final mobile = _core.mobile;
    final epoch = mobile._epoch;
    final peer = _core.contactOf(id);
    final link = mobile._private[id]?.link;
    if (peer == null || link == null) return false;
    bool valid() => epoch == mobile._epoch && identical(peer, _core.contactOf(id)) &&
        identical(link, mobile._private[id]?.link) && allowed(id) &&
        _privateSignal(id) && (needed == null || needed());
    if (!valid()) return false;
    final packet = await _core.buildPacket(peer, frame, true);
    for (final route in link.routes) {
      bool current() => valid() && _privateSignal(id, route);
      if (!current()) continue;
      if (await link.submit(decodePacket(packet).payload, current, reply: route) != null) {
        return true;
      }
    }
    return false;
  }

  bool available(String id) =>
      allowed(id) &&
      (!_core.state.settings.maximum || _core.mobile.torReady) &&
      (_core.mobile.available(id) || _privateSignal(id) || _core.callRelayReady(id));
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

  // keysByPrefix inserts the slash on Android and in the in-memory store.
  String get _root => 'rtcCalls/${_core.me.id}';
  Future<void> _restore(bool reset) async {
    // A later build may support the transport. Retire restored device
    // state even if the native engine is unavailable on this launch.
    if (!supported && !reset) return;
    for (final k in await _core.db.keysByPrefix('kv', _chatRoot)) {
      final id = k.substring(_chatRoot.length + 1);
      final key = await _core.db.get('kv', k);
      if (!reset && key is String && key == _core.contactOf(id)?.ik) {
        _chatKeys[id] = key;
      } else {
        await _core.db.del('kv', k);
      }
    }
    for (final k in await _core.db.keysByPrefix('kv', _root)) {
      final peer = k.substring(_root.length + 1);
      if (_core.contactOf(peer) == null) {
        await _core.db.del('kv', k);
        continue;
      }
      _options[peer] = null;
      if (reset) {
        await _core.db.put('kv', k, {'v': 1, 'mode': 'off'});
        continue;
      }
      try {
        final row = await _core.db.get('kv', k);
        if (row is! Map || row['v'] != 1 || row['mode'] == 'off') continue;
        _options[peer] = RtcOptions.fromStored(row);
      } catch (_) {
        // Never downgrade an unreadable relay-only setting to direct.
      }
    }
  }

  Future<void> _forget(String peer) async {
    _cancel(peer);
    await _core.db.del('kv', '$_root/$peer');
    _checks.remove(peer);
    _chatKeys.remove(peer);
    _core._directChat.close(peer);
    await _core.db.del('kv', '$_chatRoot/$peer');
    _options.remove(peer);
  }

  final _checks = <String, (int, Stopwatch)>{};
  int get networkRevision => _core.internet.generation;
  void rememberRelay(String peer, int revision) {
    if (revision == networkRevision && options(peer) != null) {
      _checks[peer] = (revision, Stopwatch()..start());
    }
  }

  bool checkedRecently(String peer) {
    final check = _checks[peer];
    return check != null &&
        check.$1 == networkRevision &&
        check.$2.elapsed < const Duration(minutes: 5) &&
        options(peer) != null;
  }

  RipploState get connectionState => _core.state;

  bool canEnable(String id) =>
      supported && !_core.state.insecureStorage && _core.mobile._known(id) &&
      _core.state.settings['relayOnly'] != true && _options[id] == null &&
      !_core._suspendTraffic && !_core._delivery.closed && !owns(id);

  String connectionHint(String id) {
    final mobile = _core.mobile;
    if (!mobile._known(id)) return 'smpGuide';
    if (mobile.offline || _core.internet.radioOnly) return 'rtcOffline';
    if (_core.state.settings['relayOnly'] == true && options(id) == null) {
      return 'rtcLocked';
    }
    if (_core.state.settings.maximum && !mobile.torReady) return 'torHint';
    if (!mobile.paired(id)) {
      return mobile.canBootstrap(id)
          ? 'rtcPairing' : 'rtcInvite';
    }
    return mobile.available(id) ? 'mobileReady' : 'mobileReconnect';
  }

  void repair(String id) => _core.mobile.repair(id);

  bool needsPairing(String id) =>
      _core.mobile._known(id) && !_core.mobile.paired(id);

  Future<String> invitation(String id) {
    if (!needsPairing(id)) throw RipploError('invite_network');
    return _core.mobile._createInvite(target: id);
  }

  Future<void> acceptInvitation(String id, String text) async {
    if (!needsPairing(id) || text.length > 16384) throw RipploError('bad_link');
    final invite = parseRemoteInvite(text.trim());
    if (invite == null || invite.id != id ||
        b64(invite.ik) != _core.contactOf(id)?.ik) {
      throw RipploError('bad_link');
    }
    await _core.mobile._joinInvite(invite, repair: true);
  }

  Future<void> enableDirect(String id) async {
    if (!canEnable(id)) throw StateError('unavailable');
    final peer = _core.contactOf(id);
    await _core.db.del('kv', '$_root/$id');
    if (!canEnable(id) || !identical(peer, _core.contactOf(id))) return;
    _options.remove(id);
    _checks.remove(id);
    _core.state.touch();
    repair(id);
  }

  Future<void> configure(String peer, RtcOptions? value) async {
    _checks.remove(peer);
    if (value == null) {
      _cancel(peer);
      _options[peer] = null;
      await _core.db.put('kv', '$_root/$peer', {'v': 1, 'mode': 'off'});
    } else {
      if (requireRelay && value.plainTurn) {
        throw const FormatException('TURN');
      }
      if (!supported ||
          !_core.mobile._known(peer) ||
          _core.state.insecureStorage ||
          owns(peer)) {
        throw StateError('unavailable');
      }
      await _core.db.put('kv', '$_root/$peer', value.toStored());
      _core.documents.cancelInternet(peer);
      _options[peer] = value;
    }
    _core.state.touch();
  }

  void _cancel([String? peer]) {
    _core._directChat.close(peer);
    _core.documents.cancelInternet(peer);
    final s = _session;
    if (s == null || (peer != null && peer != s.peer)) return;
    if (!s.moving) _core.calls.hangup();
    _finish(s.peer, s.id);
  }

  void _finish(String peer, String id) {
    final s = _session;
    if (s == null || s.peer != peer || s.id != id) return;
    s.retry?.cancel();
    _session = null;
    _releaseReserve(s);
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
      Duration(seconds: s.capable && _eligible(s) ? 78 : s.retrySetup ? 42 : 27),
      onTimeout: () {
        if (identical(s, _session)) {
          _diagnose(s, s.posted && (s.caller || s.answered) ? 'ice' : 'signal');
        }
        return false;
      },
    );
    return ok && identical(s, _session) && active(peer);
  }

  Future<bool> _send(String peer, Uint8List packet) async {
    final s = _session;
    if (s == null || !s.connected || !active(peer)) return false;
    if (s.reserve) {
      if (!_eligible(s)) return false;
      final onion = s.onion;
      if (onion != null && s.enhanced) return _onionSend(s, packet);
      if (onion != null) return onion.send(packet);
      final quic = s.quic?.link;
      return quic != null && await quic.send(packet);
    }
    final feedback = s.feedback;
    feedback?.sent(packet);
    final ok = await s.link!.send(packet);
    if (!ok) feedback?.refused(packet);
    return ok;
  }

  Future<bool> _postBus(String id, Map<String, Object?> frame,
      bool Function()? needed) async {
    final peer = _core.contactOf(id);
    final epoch = _core._callEpoch;
    bool valid() => epoch == _core._callEpoch && identical(_core.contactOf(id), peer) &&
        _core.callRelayReady(id) && allowed(id) && (needed == null || needed());
    if (peer == null || !valid()) return false;
    final packet = await _core.buildPacket(peer, frame, true);
    if (!valid()) return false;
    final bytes = decodePacket(packet).payload;
    final links = [for (final bus in _core._callBuses)
        if (bus.peers[id] case final RelayPeer link) link];
    if (links.isEmpty) return false;
    for (var i = 0; i < links.length && valid(); i++) {
      final link = links[(i + _core.calls.retries) % links.length];
      if (link.connected && await link.send(bytes)) return true;
    }
    return false;
  }

  Future<bool> _post(
    String peer,
    Map<String, Object?> msg, {
    bool Function()? needed,
  }) async {
    if (!available(peer)) return false;
    final frame = {...msg, 't': 'rtcCall', 'v': 1, 'ts': msg['ts'] ?? now()};
    final useBus = _core.callRelayReady(peer) &&
        (!_core.mobile.available(peer) || _session?.preferBus == true ||
            (msg['k'] == 'offer' && _core.calls.retries == 1));
    try {
      if (useBus && await _postBus(peer, frame, needed)) return true;
      if (!_core.mobile.available(peer)) {
        return await _postPrivate(peer, frame, needed);
      }
      var submitted = false;
      await _core.mobile._post(
        peer,
        frame,
        needed: needed,
        submitted: (_, _) => submitted = true,
      );
      // A revoked route or a cancelled session can short-circuit _post
      // while Signal is sealing. Only count an actual native enqueue.
      if (submitted) return true;
    } catch (_) {
      // Only a separately authorized transport may carry a failed control frame.
    }
    try {
      return !useBus && await _postBus(peer, frame, needed);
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

  // These coarse stages are local UI state. Never expose SDP, credentials
  // or addresses in logs or in the end-of-call notification.
  void _diagnose(_RtcSession s, String stage) {
    final call = _core.state.call;
    if (!identical(_session, s) ||
        call?.id != s.id ||
        call?.status == 'active') {
      return;
    }
    _core.calls.lastStage = stage;
    _core.state.call = {...?call, 'rtcFailure': stage};
  }

  bool _settingUp(_RtcSession s) {
    final call = _core.state.call;
    return s.retrySetup &&
        s.resumable &&
        !s.ready.isCompleted &&
        identical(s, _session) &&
        active(s.peer) &&
        call?.id == s.id &&
        call?.status == 'connecting';
  }

  // Exactly one fresh ICE exchange after acceptance, even if both phones
  // observe failure at once. Only the original recipient can create an offer.
  void _retrySetup(_RtcSession s) {
    if (!_settingUp(s) || s.revision != 0) return;
    s.retry?.cancel();
    _core.state.call = {...?_core.state.call, 'retryingIce': true};
    // Wi-Fi loss during acceptance may temporarily leave Android with no
    // validated default route. The call's original setup deadline still applies.
    if (!available(s.peer)) {
      s.retry = Timer(const Duration(milliseconds: 350), () => _retrySetup(s));
      return;
    }
    if (s.caller) {
      // The request can be submitted to a route that dies immediately.
      // Retry the same revision, never the invitation or the media session.
      if (s.setupRequests >= 3) return;
      s.setupRequests++;
      fire(_post(s.peer, {'id': s.id, 'k': 'resumeRequest', 'rev': 0}));
      if (s.setupRequests < 3) {
        s.retry = Timer(
          Duration(seconds: 2 * s.setupRequests),
          () => _retrySetup(s),
        );
      }
    } else {
      _replaceLink(s, 1, null);
    }
  }

  void _failed(_RtcSession s, RtcLink link, [String stage = 'engine']) {
    if (!identical(_session, s) || !identical(link, s.link)) return;
    s.connected = false;
    if (!_canResume(s)) {
      if (_settingUp(s) &&
          s.revision == 0 &&
          s.posted &&
          (stage == 'ice' || s.generation != _core.internet.generation)) {
        s.link = null;
        s.feedback = null;
        fire(link.close());
        _retrySetup(s);
        return;
      }
      if (stage != 'signal' && _rescue(s)) return;
      _diagnose(s, stage);
      _core.calls.transportFailed(s.peer, s.id);
      return;
    }
    s.link = null;
    s.feedback = null;
    fire(link.close());
    _core.calls.repairingControl(s.peer, s.id);
  }

  // Invoked by the existing call timer. Android can change network
  // generations without losing audio. Do not disturb a flowing stream.
  bool _recover(String peer, String id, int silenceMs) {
    var s = _session;
    if (s == null) {
      if (_core.state.settings.maximum) return false;
      final role = _core.calls.wifiRole(peer, id);
      if (role == null) return false;
      // Android can report cellular service before the LAN neighbor expires.
      // Keep Wi-Fi Direct or Bluetooth while media still arrives.
      final mobile = _core.internet.path == InternetPath.mobile;
      // A stale local neighbor may survive a Wi-Fi to Wi-Fi move or
      // Bluetooth loss. Authenticated frames, not discovery, prove liveness.
      if (_core._direct(peer) && silenceMs < (mobile ? 1250 : 3000)) {
        return false;
      }
      // Coalesce short LAN flaps, but cut over promptly once Android has
      // validated cellular data. Never require either party to answer again.
      if (silenceMs < (mobile ? 650 : 1800) || !available(peer)) return true;
      s = _attach(peer, id, role);
    }
    if (s.peer != peer || s.id != id || !_canResume(s)) return false;
    if (s.reserve && s.connected && s.enhanced && silenceMs < 6000) {
      if (!s.caller && s.trialGeneration != _core.internet.generation) {
        _tryDirect(s);
      }
      return false;
    }
    if (s.moving &&
        s.revision == 0 &&
        silenceMs < 1250 &&
        _core._direct(peer)) {
      return false;
    }
    // The last received frame may predate the entire ICE exchange.
    // Give the new route time to receive media without resetting the
    // overall call deadline on each attempted repair.
    if (s.connected && (s.reopened?.elapsedMilliseconds ?? 2000) < 2000) {
      return false;
    }
    final changed = _core.internet.generation != s.generation;
    if (s.connected && silenceMs < (changed ? 850 : 3000)) return false;
    // The remote device may have moved even if this phone did not.
    // Request recovery on the first missed heartbeat window on either side.
    if (!available(peer)) return true;
    if (s.caller) {
      // Only the original recipient generates SDP offers. This avoids
      // competing offers if both radios switch at the same time.
      final retired =
          s.revision > 0 &&
          !s.connected &&
          (s.link == null || (s.posted && changed));
      final interval = retired && !s.requestedRepair ? 1500 : 3000;
      if ((s.lastAttempt?.elapsedMilliseconds ?? 4000) >= interval) {
        s.requestedRepair = true;
        s.lastAttempt = Stopwatch()..start();
        fire(
          _post(peer, {
            'id': id,
            'k': 'resumeRequest',
            'rev': s.revision,
            if (retired) 'retired': true,
          }),
        );
      }
    } else {
      _offerResume(s);
    }
    return true;
  }

  void _offerResume(_RtcSession s, {bool peerRetired = false}) {
    if (s.caller || !_canResume(s) || !available(s.peer)) return;
    // Give a viable negotiation its full ICE + SMP round trip. A failed
    // link or an offer tied to a retired network need not consume 12 of
    // the 30 seconds available for media recovery. Coalesce route bursts
    // and cap early replacements until authenticated media returns.
    final elapsed = s.lastAttempt?.elapsedMilliseconds;
    if (elapsed != null && elapsed < 12000) {
      final obsolete =
          peerRetired ||
          s.link == null ||
          (s.posted && s.generation != _core.internet.generation);
      if (s.connected || !obsolete || elapsed < 1500 || s.quickRepairs >= 2) {
        return;
      }
      s.quickRepairs++;
    }
    _replaceLink(s, s.revision + 1, null);
  }

  void _replaceLink(_RtcSession s, int revision, String? offer) {
    if (s.reserve) {
      _releaseReserve(s);
      _core.state.call = {...?_core.state.call, 'reserveRoute': null};
    }
    final old = s.link;
    s.retry?.cancel();
    s.posted = false;
    s.link = null;
    s.connected = s.answered = false;
    s.revision = revision;
    s.requestedRepair = false;
    s.lastAttempt = Stopwatch()..start();
    _core.calls.repairingControl(s.peer, s.id);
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
    if (rev is! int || rev < 0 || rev > 0x7fffffff) return;
    if (_settingUp(s)) {
      if (msg['k'] == 'resumeRequest') {
        if (!s.caller && rev == 0 && s.revision == 0 && s.posted) {
          _retrySetup(s);
        }
        return;
      }
      if (rev != 1) return;
    } else if (!_canResume(s)) {
      return;
    }
    switch (msg['k']) {
      case 'resumeRequest':
        if (rev == s.revision) {
          _offerResume(s, peerRetired: rev > 0 && msg['retired'] == true);
        }
      case 'resumeOffer':
        if (!s.caller || rev <= s.revision || !_validSdp(s.peer, msg['sdp'])) {
          return;
        }
        _replaceLink(s, rev, msg['sdp']);
      case 'resumeAnswer':
        if (s.caller ||
            rev == 0 ||
            rev != s.revision ||
            s.answered ||
            s.link == null ||
            !_validSdp(s.peer, msg['sdp'])) {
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
      if (identical(_session, s) &&
          identical(link, s.link) &&
          _settingUp(s) &&
          s.revision == 0) {
        s.retry?.cancel();
        s.retry = Timer(const Duration(seconds: 9), () => _retrySetup(s));
      }
    } catch (_) {
      _failed(s, link);
    }
  }

  // The receiving phone makes the SDP offer only when its user answers.
  Future<bool> _negotiate(
    _RtcSession s,
    String? offer,
    Map<String, Object?> msg, {
    int regather = 1,
  }) async {
    if (_core.state.settings.maximum &&
        options(s.peer)?.direct == true &&
        !s.acceptedHere) {
      return false;
    }
    final revision = s.revision;
    bool wanted() =>
        identical(_session, s) &&
        s.revision == revision &&
        s.link == null && !s.reserve &&
        active(s.peer) &&
        _core.state.call?.id == s.id;
    // The user can answer while Android has no default route. The call
    // manager owns the original deadline. Do not ring again or start media.
    if (revision == 0 || _canResume(s)) {
      final waiting = Stopwatch()..start();
      while (wanted() &&
          !available(s.peer) &&
          waiting.elapsedMilliseconds < (revision == 0 ? 12000 : 3500)) {
        await Future<void>.delayed(const Duration(milliseconds: 200));
      }
    }
    if (!wanted() || !available(s.peer)) return false;
    final link = s.link = _create!();
    final feedback = s.feedback = CallFeedback();
    void acknowledge(Uint8List bytes) {
      if (!identical(_session, s) || !identical(link, s.link) || !s.connected) {
        return;
      }
      s.quickRepairs = 0;
      final reply = feedback.reply(bytes);
      if (reply != null) fire(link.send(reply));
    }

    s.generation = _core.internet.generation;
    bool current() =>
        identical(s, _session) && identical(s.link, link) && active(s.peer);
    bool stale() =>
        s.generation != _core.internet.generation || !available(s.peer);
    Future<bool> refresh() async {
      // Only replace unsignalled SDP. After submission use the negotiated
      // resume protocol so peers never receive competing initial offers.
      s.link = null;
      s.feedback = null;
      s.posted = false;
      await link.close();
      if (!wanted()) return false;
      return _negotiate(s, offer, msg, regather: regather - 1);
    }

    String? pendingLocal;
    bool sendable() =>
        current() &&
        !stale() &&
        !s.connected &&
        s.revision == 0 &&
        _core.state.call?.id == s.id;
    void finishIce(String extra) {
      if (!sendable()) return;
      if (!s.posted) {
        pendingLocal = extra;
        return;
      }
      fire(
        _post(s.peer, {
          'id': s.id,
          'k': 'iceFinal',
          'sdp': extra,
        }, needed: sendable),
      );
    }

    if (revision == 0 && s.incremental && link is AndroidRtcLink) {
      link.onFinalIce = finishIce;
    }
    try {
      final sdp = await link.start(
        options(s.peer)!,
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
          if (open) {
            s.retry?.cancel();
            s.lastAttempt = null;
            s.generation = _core.internet.generation;
            if (s.revision > 0) {
              s.reopened = Stopwatch()..start();
              _core.calls.transportReady(s.peer, s.id);
            }
            s.deadline?.cancel();
            if (!s.ready.isCompleted) s.ready.complete(true);
          } else {
            final stage = link is AndroidRtcLink ? link.failureStage : null;
            _failed(s, link, stage ?? (s.posted ? 'ice' : 'engine'));
          }
        },
      );
      if (current() && stale() && regather > 0) return await refresh();
      if (current() && _validSdp(s.peer, sdp)) {
        final posted = await _post(s.peer, {
          ...msg,
          'sdp': sdp,
        }, needed: () => current() && !stale());
        if (posted) {
          if (current()) {
            s.posted = true;
            if (pendingLocal != null) finishIce(pendingLocal!);
            final pending = s.pendingIce;
            s.pendingIce = null;
            if (pending != null && link is AndroidRtcLink) {
              fire(link.addFinalIce(pending));
            }
          }
          return true;
        }
        if (current() && stale() && regather > 0) return await refresh();
        if (current()) _failed(s, link, 'signal');
        return false;
      }
    } catch (_) {
      // Keep local SDP, ICE server details and credentials out of diagnostics.
    }
    if (current() && stale() && regather > 0) return await refresh();
    if (current()) _failed(s, link);
    return false;
  }

  Future<bool> _signal(String peer, Map<String, Object?> msg) async {
    final id = msg['id'] as String;
    if (msg['k'] == 'offer' && _session == null) {
      if (!available(peer)) return false;
      if (!await _approve([peer]) ||
          _session != null ||
          !available(peer) ||
          _core.state.call?.id != id ||
          _core.state.call?.status != 'ringing') {
        return false;
      }
      final outgoing = _RtcSession(peer, id, true)..video = msg['wantVideo'] == 1;
      _session = outgoing;
      _consent(outgoing);
      outgoing.capable = _eligible(outgoing);
      _core.state.call = {...?_core.state.call, 'simplexCall': true};
    }
    final s = _session;
    if (s == null || s.peer != peer || s.id != id) return false;
    if (msg['k'] == 'offer') {
      if (!s.caller || _core.state.call?.status != 'ringing' ||
          s.profile != _core.state.settings.profile ||
          s.identity != _core.contactOf(peer)?.ik) {
        return false;
      }
      final sent = await _post(peer, {
        ...msg,
        if (s.capable) 'reserve192': 1,
        if (s.capable) 'enhanced193': 1,
        'resume': 1,
        'iceRetry': 1,
        'incremental': 1,
      }, needed: () => identical(s, _session) && active(peer) &&
          _core.state.call?.status == 'ringing' &&
          _core.state.call?['remoteReceived'] != true);
      if (!sent && _core.state.call?['remoteReceived'] != true) {
        _diagnose(s, 'signal');
      }
      return sent;
    }
    if (msg['k'] == 'accept') {
      if (options(peer)?.direct == true && !s.acceptedHere) return false;
      if (s.capable && _eligible(s)) {
        s.accept = msg;
        s.deadline = Timer(const Duration(seconds: 17), () => _propose(s));
      }
      return _negotiate(s, null, {
        ...msg,
        if (s.capable && _eligible(s)) 'reserve192': 1,
        if (s.resumable) 'resume': 1,
        if (s.retrySetup) 'iceRetry': 1,
        if (s.incremental) 'incremental': 1,
      });
    }
    return _post(peer, msg);
  }

  // Called exclusively after Signal decryption and contact identity checks.
  Future<void> _receive(String peer, Map<String, dynamic> msg,
      {bool fromBus = false}) async {
    final id = msg['id'], stamp = msg['ts'], kind = msg['k'];
    // Signal has already authenticated and consumed this frame. Losing the
    // socket while opening it must not discard an end/decline or strand
    // an accepted call. Keep consent and the paired identity mandatory.
    if (!allowed(peer) ||
        (fromBus ? !_core.callRelayReady(peer) :
            (!_core.mobile.paired(peer) && !_privateSignal(peer))) ||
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
      }
      return;
    }
    if (id.length > 16 ||
        !const {
          'offer',
          'received198', 'presented198',
          'accept',
          'answer',
          'iceFinal',
          'video193', 'direct193', 'reply193',
          'reserve192', 'ack192', 'retry192', 'path192',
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
    // Different SMP lanes can deliver cancellation before invitation.
    // Remember it even if no live session or local handover exists yet.
    if (kind == 'end' || kind == 'decline') _remember(peer, id);
    var s = _session;
    if (s == null &&
        (kind == 'resumeRequest' || kind == 'resumeOffer' || kind == 'end')) {
      if (_core.state.settings.maximum) return;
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
          !_validSdp(peer, msg['sdp'])) {
        return;
      }
      s = _attach(peer, id, role);
    }
    if (kind == 'offer') {
      if (_ended.containsKey('$peer/$id')) return;
      if (s != null ||
          (_core.state.call != null && _core.state.call?.status != 'ended')) {
        if (s != null && !s.caller && s.peer == peer && s.id == id) {
          if (fromBus) s.preferBus = true;
          _core.calls.repeatProgress(peer, id);
          return;
        }
        if (s?.peer != peer || s?.id != id) {
          fire(_post(peer, {'k': 'decline', 'id': id, 'r': 'busy'}));
        }
        return;
      }
      _session = _RtcSession(peer, id, false)
        ..preferBus = fromBus
        ..capable = msg['reserve192'] == 1
        ..enhanced = msg['enhanced193'] == 1
        ..video = msg['wantVideo'] == 1
        ..incremental = msg['incremental'] == 1
        ..resumable = msg['resume'] == 1
        ..retrySetup = msg['iceRetry'] == 1;
      await _core.calls.onSignal(peer, msg, viaRelay: true);
      if (_core.state.call?.id != id || _core.state.call?.status != 'ringing') {
        _finish(peer, id);
      } else {
        _core.state.call = {...?_core.state.call, 'simplexCall': true};
      }
      return;
    }
    if (s == null || s.peer != peer || s.id != id) return;
    if (fromBus) s.preferBus = true;
    if (kind == 'video193' || kind == 'direct193' || kind == 'reply193') {
      _enhancedSignal(s, msg);
      return;
    }
    if (const {'reserve192','ack192','retry192','path192'}.contains(kind)) {
      _reserveSignal(s, msg);
      return;
    }
    if (s.reserve && !s.connected && kind != 'end' && kind != 'decline') return;
    if (kind == 'iceFinal') {
      final extra = msg['sdp'];
      if (s.revision != 0 ||
          s.connected ||
          extra is! String ||
          !_validSdp(peer, extra) ||
          _core.state.call?.id != id) {
        return;
      }
      final current = s.link;
      if (!s.posted) {
        // Signals from different lanes can arrive out of order.
        s.pendingIce ??= extra;
      } else if (s.incremental && current is AndroidRtcLink) {
        fire(current.addFinalIce(extra));
      }
      return;
    }
    if (kind == 'resumeRequest' ||
        kind == 'resumeOffer' ||
        kind == 'resumeAnswer') {
      _resumeSignal(s, msg);
      return;
    }
    if (kind == 'end' && msg['r'] == 'transport') _diagnose(s, 'peer');
    if (kind == 'accept') {
      if (!s.caller ||
          s.revision != 0 ||
          s.ready.isCompleted ||
          s.link != null ||
          !_validSdp(peer, msg['sdp'])) {
        return;
      }
      s.capable = s.capable && msg['reserve192'] == 1;
      s.incremental = msg['incremental'] == 1;
      s.resumable = msg['resume'] == 1;
      s.retrySetup = msg['iceRetry'] == 1;
      fire(_negotiate(s, msg['sdp'], {'id': id, 'k': 'answer'}));
      fire(_core.calls.onSignal(peer, msg, viaRelay: true));
    } else if (kind == 'answer') {
      if (s.caller ||
          s.revision != 0 ||
          s.link == null ||
          s.answered ||
          !_validSdp(peer, msg['sdp'])) {
        return;
      }
      await _applyAnswer(s, msg['sdp']);
    } else {
      await _core.calls.onSignal(peer, msg, viaRelay: true);
    }
  }
}

// Call consent is independent of chat pairing.
enum SimplexCallStatus {
  unsupported,
  unpaired,
  disabled,
  validating,
  connecting,
  failed,
  ready,
}

class CallAccess {
  const CallAccess(this.simplex, {this.local = false, this.privateReady = false, this.recover, this.hint});
  final void Function()? recover;
  final String? hint;
  final SimplexCallStatus simplex;
  final bool local, privateReady;
  bool get ready => local || privateReady || simplex == SimplexCallStatus.ready;
}
