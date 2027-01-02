part of 'messenger_core.dart';

// A negotiated warm onion route needs less time than a cold startup.
int reserveDelayMs({required bool mobile, required bool hot}) =>
    hot ? (mobile ? 1250 : 2500) : (mobile ? 3000 : 5000);

// While Tor audio is healthy, space out failed direct probes on the same
// network. A route change bypasses this schedule, subject to the ICE guard.
int reserveProbeDelayMs({required int attempts, required bool lowPower}) =>
    min(180000, (lowPower ? 90000 : 45000) << attempts.clamp(0, 2));

class _RtcSession {
  _RtcSession(this.peer, this.id, this.caller);
  final String peer, id;
  final bool caller;
  RtcLink? link, failedLink;
  CallFeedback? feedback;
  bool connected = false, answered = false;
  bool resumable = false, moving = false, retrySetup = false;
  int? offerLane;
  (int, int)? replyPath;
  bool posted = false, acceptedHere = false;
  bool incremental = false;
  bool capable = false, proposed = false, reserve = false, video = false;
  Object? profile, identity;
  Map<String, Object?>? accept;
  Timer? deadline;
  bool torTest = false;
  final metrics = _TorMetrics();
  bool hot = false;
  int attempt = 0;
  final rescueClock = Stopwatch();
  OnionAudio? onion, visual;
  bool enhanced = false, visualReady = false;
  bool codec239 = false;
  int localCodecMask = 0;
  bool localCodecKnown = false, peerCodecFeedback = false;
  int? peerCodecMask;
  int get negotiatedCodecs => codec239 && visualReady
      ? localCodecMask & (peerCodecMask ?? 0) : 0;
  Future<void> visualReceive = Future<void>.value();
  int visualPackets = 0, visualBytes = 0;
  int visualRevision = 0;
  bool visualExhausted = false, manualVideo = false, manualPending = false;
  int manualRequest = 0;
  Map<String, dynamic>? earlyVideo;
  Map<String, dynamic>? deferredVideo;
  Timer? deferredExpiry;
  final window = VideoWindow();
  Timer? trialTimeout, videoDeadline, visualResend;
  RtcLink? trial;
  String? trialId;
  int trialGeneration = -1;
  final trialClock = Stopwatch();
  int lastTrial = -60000;
  int probeAnchor = 0, probeAttempts = 0;
  String? pendingIce;
  Timer? retry;
  int revision = 0, generation = -1, setupRequests = 0, setupWaits = 0;
  Stopwatch? lastAttempt, reopened;
  int quickRepairs = 0;
  bool requestedRepair = false, waitingForRoute = false;

  // Local, bounded counters; no SDP, endpoints or contact identifiers.
  int answerReceiptAttempts = 0, rtcStartAttempts = 0, rtcRegathers = 0;
  bool answerReceiptSubmitted = false, answerReceiptStarted = false;
  int? rtcStartMs, rtcSignalMs;
  int audioOfferAttempts = 0, visualSignalAttempts = 0;
  String? rtcFailureStage;

  OverlayCallNegotiation? overlay;
  Timer? overlayGuard;
  void Function()? cancelWarmup;
  int? overlayEpoch, recoveredLokinetEpoch;
  Object? remoteMedia;
  String? privateGeneration;
  final remoteRefresh = Stopwatch();
  final privateTraffic = Stopwatch();
  final torFallback = Stopwatch();
  Map<String, Object>? overlayAnswer;
  bool overlayReplyPending = false, overlayAttempted = false;
  int overlayTxAudio = 0, overlayTxVideo = 0, overlayRxAudio = 0, overlayRxVideo = 0;
  int overlayVideoPackets = 0, overlayVideoBytes = 0;
  Future<void> overlayVideoReceive = Future<void>.value();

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
  String get _chatRoot => 'directChat/${_core.me.id}';
  bool chatAllowed(String peer) => false;
  Future<void> setChatAllowed(String peer, bool enabled) async {
    if (enabled) throw StateError('Use SimpleX over Tor');
    await _core.db.del('kv', '$_chatRoot/$peer');
  }

  RtcOptions? _fileOptions(String peer) => null;

  Future<bool> _approve(List<String> peers) async {
    // Protected profiles do not ask for direct-IP consent: it is forbidden
    // for their Internet sessions. The existing call acceptance still applies.
    if (_core.privateOnlineCalls) return _anonymousCapable;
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
  final _endClock = Stopwatch()..start();
  final _ended = <String, int>{};
  _RtcSession? _session;
  final _lokinetHistory = LokinetWarmupHistory();
  bool _testArmed = false;
  bool get testArmed => _testArmed;
  void armTorTest(bool value) {
    if (value && (_session != null || _core.groupCalls.busy ||
        (_core.state.call != null && _core.state.call?.status != 'ended'))) { return; }
    _testArmed = value;
    _core.state.touch();
  }
  bool _consumeTest() {
    final armed = _testArmed;
    _testArmed = false;
    if (armed) _core.state.touch();
    return armed;
  }

  Map<String, Object>? _lastReport;
  void _routingReport(String id, String stage) {
    if (_session != null) return;
    _lastReport = {
      ..._TorMetrics().snapshot(forced: _testArmed, connected: false,
          reserve: false, video: false, rtt: 0, gaps: 0),
      'stage': stage, 'torReady': _core.mobile.torReady,
      'retries': _core.calls.retries,
      ..._routeFacts(id),
    };
    _core.state.touch();
  }

  Map<String, Object> _routeFacts(String id) => {
    'network': _core.internet.path.name,
    'validated': _core.internet.validated,
    'route': _core.mobile.contactStatus(id),
    'paired': _core.mobile.paired(id),
    'subscribed': _core.mobile.hasSubscription(id),
    'rtcEnabled': options(id) != null,
    'syncError': _core.mobile._syncError,
  };
  // Only authenticated, recently exchanged media counts as a live route.
  // Never reuse a previous call's report for the current contact.
  ({String name, int? rttMs})? activeMediaFor(String peer) {
    final s = _session;
    if (s == null || s.peer != peer || !_overlayCurrent(s) ||
        !s.privateTraffic.isRunning || s.privateTraffic.elapsedMilliseconds >= 4000) {
      return null;
    }
    final media = s.overlay?.media;
    final name = switch (media?.transport) {
      PrivateTransport.lokinet => 'Lokinet',
      PrivateTransport.veilid => 'Veilid',
      _ => null,
    };
    if (name == null) return null;
    final mixed = s.torFallback.isRunning && s.torFallback.elapsedMilliseconds < 2000;
    final audioRtt = s.feedback?.rttMs ?? 0;
    return (name: mixed ? '$name + Tor' : name,
        rttMs: media?.roundTripMs ?? (audioRtt > 0 ? audioRtt : null));
  }

  Map<String, Object>? get torReport {
    final s = _session;
    return s == null ? _lastReport : _snapshot(s);
  }

  Map<String, Object> _snapshot(_RtcSession s) {
    final missed = _core.state.call?.stats?['missed'];
    final stage = _core.calls.lastStage;
    return {
      ..._routeFacts(s.peer),
      'remoteReceived': _core.state.call?['remoteReceived'] == true,
      'remotePresented': _core.state.call?['remotePresented'] == true,
      'remoteBlocked': _core.state.call?['remoteBlocked'] == true,
      'stage': const {'routing', 'noRoute', 'engine', 'turn', 'sdp', 'gather',
        'sending', 'submitted', 'received',
        'presented', 'negotiating', 'media', 'lost', 'declined', 'busy',
        'microphone', 'sendFailed', 'alertBlocked', 'signal', 'ice', 'peer',
      }.contains(stage) ? stage : 'other',
      'torReady': _core.mobile.torReady,
      'retries': _core.calls.retries,
      'setupWaits': s.setupWaits,
      'setupRequests': s.setupRequests,
      'quickRepairsCurrent': s.quickRepairs,
      'waitingForRoute': s.waitingForRoute,
      'routeRevision': s.revision,
      if (s.overlay?.media?.transport case final PrivateTransport route)
        'verifiedOverlayMedia': route.name,
      if (s.overlayAttempted) ...{
        'overlayTxAudio': s.overlayTxAudio, 'overlayTxVideo': s.overlayTxVideo,
        'overlayRxAudio': s.overlayRxAudio, 'overlayRxVideo': s.overlayRxVideo,
      },
      'answerReceiptAttempts': s.answerReceiptAttempts,
      'answerReceiptSubmitted': s.answerReceiptSubmitted,
      'rtcStartAttempts': s.rtcStartAttempts,
      'rtcRegathers': s.rtcRegathers,
      'audioOfferAttempts': s.audioOfferAttempts,
      'visualSignalAttempts': s.visualSignalAttempts,
      if (s.rtcStartMs case final int ms) 'rtcStartMs': ms,
      if (s.rtcSignalMs case final int ms) 'rtcSignalMs': ms,
      if (s.rtcFailureStage case final String stage) 'rtcFailureStage': stage,
      if (_core.state.call?['cameraStage'] case final String stage)
        'cameraStage': stage,
      if (_core.state.call?['cameraFirstFrameMs'] case final int ms)
        'cameraFirstFrameMs': ms,
      if (s.reserve) ...s.window.diagnostics,
      if (s.reserve && s.visual != null) ...s.visual!.receiptDiagnostics,
      if (s.reserve) ...{
        if ((_core.state.call?['videoStats'] as Map?)?['height'] case final int h)
          'torVideoActualHeight': h,
        if ((_core.state.call?['videoStats'] as Map?)?['jpegQuality'] case final int q)
          'torVideoJpegQuality': q,
        if ((_core.state.call?['videoStats'] as Map?)?['targetBytes'] case final int bytes)
          'torVideoTargetBytes': bytes,
      },
      'torVideoExhausted': s.visualExhausted,
      'torVideoRetrying': s.manualPending,
      'torVideoDeferred': s.deferredVideo != null,
      'torVideoManualSupported': s.manualVideo,
      if (_core.state.call?['firstVoiceFrameMs'] case final int ms)
        'firstVoiceFrameMs': ms,
      if (s.feedback?.variationMs case final int variation)
        'rttVariationMs': variation,
      if (_core.state.call?.stats?['voiceJitterMs'] case final int jitter)
        'voiceJitterMs': jitter,
      if (_core.state.call?.stats?['concealed'] case final int concealed)
        'concealedFrames': concealed,
      if (_core.state.call?.stats?['playoutDrops'] case final int dropped)
        'playoutDrops': dropped,
      if (_core.state.call?.stats?['lossPercent'] case final int loss)
        'lossPercent': loss,
      ...s.metrics.snapshot(
      forced: s.torTest, connected: s.connected, reserve: s.reserve,
      video: s.visualReady, rtt: s.feedback?.rttMs ?? 0,
      gaps: missed is int ? missed : 0,
      ),
    };
  }

  bool get canRetryTorVideo {
    final s = _session;
    return s != null && !_core.state.lockedCall && _canRetryVisual(s);
  }

  // This requests a data channel only. Local camera capture still requires
  // a separate user action after the channel is available.
  bool retryTorVideo(String callId) {
    final s = _session;
    if (s == null || s.id != callId || !canRetryTorVideo) return false;
    _retryVisual(s);
    return true;
  }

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
    if (value?.direct != true) return null;
    return value;
  }

  bool get _anonymousCapable =>
      _core.torGateway is AndroidTor || audioControl != null;

  // Maximum does not require consent to expose an IP address.
  bool _privacyRoute(String id) {
    final route = options(id);
    return route != null && (_core.privateOnlineCalls
        ? _anonymousCapable
        : (route.direct ? approveDirectCall != null : !route.plainTurn));
  }

  bool allowed(String id) =>
      options(id) != null &&
      !_core._delivery.closed &&
      !_core.internet.radioOnly &&
      _core.mobile._known(id) &&
      _core.canCall(_core.contactOf(id));
  bool _privateSignal(String id, [PrivateRoute? via]) => false;

  bool available(String id) =>
      allowed(id) &&
      _core.mobile.torReady && _core.mobile.available(id) &&
      !_core.mobile.blockedFor(id);
  // Local eligibility only. No ICE, microphone or consent prompt in diagnostics.
  bool directReady(String id) =>
      !_core.privateOnlineCalls && available(id) &&
      options(id)?.direct == true && approveDirectCall != null;
  bool reserveReady(String id) => available(id) &&
      options(id)?.direct == true && _anonymousCapable &&
      (_core.privateOnlineCalls || approveDirectCall != null) &&
      _core.mobile.torReady;

  bool owns(String peer) => _session?.peer == peer;
  bool active(String peer) => owns(peer) && allowed(peer);
  bool get connected => _session?.connected == true;
  bool _carriesMedia(String peer) => owns(peer) && !_session!.moving;

  bool _allowsWifi(String peer) =>
      !_core.privateOnlineCalls &&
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
    _testArmed = false;
    _lastReport = null;
    // A later build may support the transport. Retire restored device
    // state even if the native engine is unavailable on this launch.
    if (!supported && !reset) return;
    for (final k in await _core.db.keysByPrefix('kv', _chatRoot)) {
      await _core.db.del('kv', k);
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
        // Restore only the exact old explicit direct format on an in-place
        // upgrade. Never infer consent from legacy TURN or malformed records.
        if (row['mode'] == 'direct' && row.length == 2 &&
            _core.state.settings['relayOnly'] != true) {
          _options.remove(peer);
        } else if (_core.legacyRouteAdapters) {
          _options[peer] = RtcOptions.fromStored(row);
        }
      } catch (_) {
        // Never downgrade an unreadable relay-only setting to direct.
      }
    }
  }

  Future<void> _forget(String peer) async {
    _cancel(peer);
    await _core.db.del('kv', '$_root/$peer');
    await _core.db.del('kv', '$_chatRoot/$peer');
    _options.remove(peer);
  }

  RipploState get connectionState => _core.state;

  bool canEnable(String id) =>
      supported && !_core.state.insecureStorage && _core.mobile._known(id) &&
      _core.state.settings['relayOnly'] != true && _options.containsKey(id) &&
      _options[id] == null &&
      !_core._suspendTraffic && !_core._delivery.closed && !owns(id);

  String connectionHint(String id) {
    final mobile = _core.mobile;
    if (!mobile._known(id)) return mobile.contactStatus(id);
    if (mobile.offline || _core.internet.radioOnly) return 'rtcOffline';
    if (_core.state.settings['relayOnly'] == true && options(id) == null) {
      return 'rtcLocked';
    }
    return mobile.monitorRoute(id) == 'pair212'
        ? mobile.monitorHint(id) : mobile.contactStatus(id);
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
    _core.state.touch();
    repair(id);
  }

  Future<void> configure(String peer, RtcOptions? value) async {
    if (value == null) {
      _cancel(peer);
      _options[peer] = null;
      await _core.db.put('kv', '$_root/$peer', {'v': 1, 'mode': 'off'});
    } else {
      if (!value.direct) {
        throw const FormatException('TURN');
      }
      // Direct consent is represented by removing the opt-out. Never
      // serialize a direct route through the retired TURN record format.
      return enableDirect(peer);
    }
    _core.state.touch();
  }

  void _cancel([String? peer]) {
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
    _lastReport = _snapshot(s);
    _session = null;
    _releaseReserve(s);
    _remember(peer, id);
    if (!s.ready.isCompleted) s.ready.complete(false);
    final link = s.link;
    if (link != null) fire(link.close());
  }

  void _remember(String peer, String id) {
    final at = _endClock.elapsedMilliseconds;
    _ended.removeWhere((_, ts) => at - ts > 120000);
    final key = '$peer/$id';
    // Duplicate terminal signals from paired lanes must not evict other calls.
    if (_ended.containsKey(key)) return;
    if (_ended.length >= 128) _ended.remove(_ended.keys.first);
    _ended[key] = at;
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
    if (_core.privateOnlineCalls && !s.reserve) return false;
    if (s.reserve) {
      if (!_eligible(s)) return false;
      final onion = s.onion;
      if (onion != null && s.enhanced) return _onionSend(s, packet);
      if (onion != null) return onion.send(packet);
      return false;
    }
    final feedback = s.feedback;
    feedback?.sent(packet);
    final ok = await s.link!.send(packet);
    if (!ok) feedback?.refused(packet);
    return ok;
  }

  Future<bool> _post(
    String peer,
    Map<String, Object?> msg, {
    bool Function()? needed,
  }) async {
    if (!available(peer)) return false;
    final frame = {...msg, 't': 'rtcCall', 'v': 1, 'ts': msg['ts'] ?? now()};
    try {
      var submitted = false;
      final call = _session;
      final offer = call != null && call.peer == peer && call.id == msg['id'] &&
          const {'offer', 'torOffer200'}.contains(msg['k']);
      final reply = call?.replyPath;
      int? alternate;
      if (reply != null && call?.peer == peer && call?.id == msg['id'] &&
          reply.$1 == _core.mobile._epoch && _core.mobile._healthy(reply.$2) &&
          _core.mobile._lanes[peer]?.contains(reply.$2) == true) {
        alternate = reply.$2;
      }
      if (offer && _core.calls.retries > 0) {
        // Keep the call ID and the existing retry budget. A native enqueue
        // does not imply the remote side saw the first offer.
        final relay = _core.mobile;
        alternate = relay._routes(peer).where((n) =>
            n != call.offerLane && relay._healthy(n)).firstOrNull;
        if (_core.calls.retries == 2) relay._stalled209(peer);
      }
      await _core.mobile._post(
        peer,
        frame,
        needed: needed,
        lane: alternate,
        submitted: (lane, _) {
          submitted = true;
          if (offer) call.offerLane = lane;
        },
      );
      // A revoked route or a cancelled session can short-circuit _post
      // while Signal is sealing. Only count an actual native enqueue.
      return submitted;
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
  // Only release a wait caused by a missing route. Do not replay an offer
  // or shorten the normal retry budget for an already submitted request.
  void _routeAvailable() {
    final s = _session;
    if (s == null || !s.waitingForRoute || !_settingUp(s) ||
        s.revision != 0 || !available(s.peer)) {
      return;
    }
    _retrySetup(s);
  }

  void _retrySetup(_RtcSession s) {
    if (!_settingUp(s) || s.revision != 0) return;
    s.retry?.cancel();
    _core.state.call = {...?_core.state.call, 'retryingIce': true};
    // Wi-Fi loss during acceptance may temporarily leave Android with no
    // validated default route. The call's original setup deadline still applies.
    s.waitingForRoute = !available(s.peer);
    if (s.waitingForRoute) {
      final delay = s.setupWaits++ < 2 ? 300 : 900;
      s.retry = Timer(Duration(milliseconds: delay), () => _retrySetup(s));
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
    if (!identical(_session, s) || !identical(link, s.link) ||
        identical(link, s.failedLink)) {
      return;
    }
    s.failedLink = link;
    if (s.connected) s.metrics.directDrops++;
    s.connected = false;
    s.rtcFailureStage = stage;
    if ((stage != 'signal' || !available(s.peer)) && _rescue(s)) {
      // Keep the link identity as a tombstone until the reserve handshake.
      // Native failures are terminal; another callback or duplicate accept
      // must not reopen that negotiation while the fallback is in flight.
      fire(link.close());
      return;
    }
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
    s.metrics.longestSilence = max(s.metrics.longestSilence, silenceMs);
    if (s.reserve && !s.connected) return true;
    // Keep working Tor audio through handover. Never recycle a private
    // endpoint across networks, even if the previous session still polls.
    if (_usingReserve(s) && s.generation != _core.internet.generation &&
        _core.privateOnlineCalls && !_core.state.settings.maximum &&
        _core.mobile.torReady && silenceMs < 1200) {
      _retireOverlay(s);
      s.generation = _core.internet.generation;
      s.overlayAttempted = false;
      final previous = s.privateGeneration;
      if (s.caller) {
        fire(_offerOverlay(s));
      } else if (previous != null) {
        final activeSession = s;
        fire(_post(s.peer, {'id': s.id, 'k': 'overlayRefresh242', 'previous': previous},
            needed: () => _overlayCurrent(activeSession) &&
                activeSession.privateGeneration == previous));
      }
    }
    if (s.reserve && s.connected && s.enhanced &&
        silenceMs < (s.generation != _core.internet.generation ? 3500 : 6000)) {
      if (s.trialGeneration != _core.internet.generation && s.trial != null) {
        _discardTrial(s);
      }
      if (!s.caller && !s.torTest && s.trial == null) {
        final newRoute = s.trialGeneration != _core.internet.generation;
        final elapsed = s.trialClock.elapsedMilliseconds - s.probeAnchor;
        final delay = reserveProbeDelayMs(
          attempts: s.probeAttempts, lowPower: _core.mobile._lowPower,
        );
        if (newRoute || (silenceMs < 2000 && elapsed >= delay)) {
          _tryDirect(s);
        }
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
    // A mobile handover can leave a half-open TCP tunnel on one phone.
    // Retire that stale private route only after the media silence grace
    // period. Recovery must publish a fresh onion, never probe direct ICE.
    if (s.torTest && s.hot && s.resumable && s.reserve && s.connected &&
        silenceMs >= (changed ? 3500 : 6000)) {
      _lostReserve(s);
    }
    if (!s.reserve && s.hot && _rescue(s)) return true;
    if (s.torTest) return true;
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
    if (s.torTest || s.caller || !_canResume(s) || !available(s.peer)) return;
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
    if (s.reserve || s.proposed) return;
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
    if (s.torTest || _core.privateOnlineCalls) return false;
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
    s.failedLink = null;
    s.rtcStartAttempts++;
    final setupClock = Stopwatch()..start();
    final feedback = s.feedback = CallFeedback();
    bool awaitingDescription = true, terminal = false;
    String? earlyFailure;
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
        !terminal && !identical(s.failedLink, link) &&
        identical(s, _session) && identical(s.link, link) &&
        active(s.peer);
    void failCurrent(String stage) {
      if (!current()) return;
      terminal = true;
      _failed(s, link, stage);
    }
    bool stale() =>
        s.generation != _core.internet.generation || !available(s.peer);
    Future<bool> refresh() async {
      // Only replace unsignalled SDP. After submission use the negotiated
      // resume protocol so peers never receive competing initial offers.
      terminal = true;
      s.rtcRegathers++;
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
          if (!open) {
            final stage = link is AndroidRtcLink ? link.failureStage : null;
            final failure = stage ?? (s.posted ? 'ice' : 'engine');
            // Native failed completes the SDP future and calls this callback.
            // Classify once, after checking whether the network changed.
            if (awaitingDescription) {
              earlyFailure ??= failure;
            } else {
              failCurrent(failure);
            }
            return;
          }
          if (earlyFailure != null) return;
          s.connected = true;
          if (s.moving) {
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
            // Once a reserve offer is in flight, its peer may already have
            // detached ICE. Let its acknowledgement finish the handover.
            if (!s.proposed) s.deadline?.cancel();
            if (!s.ready.isCompleted) s.ready.complete(true);
          }
        },
      );
      awaitingDescription = false;
      setupClock.stop();
      if (current()) s.rtcStartMs = setupClock.elapsedMilliseconds;
      if (current() && stale() && regather > 0) return await refresh();
      if (earlyFailure case final String stage) {
        failCurrent(stage);
        return false;
      }
      if (current() && _validSdp(s.peer, sdp)) {
        final signalClock = Stopwatch()..start();
        final description = {...msg, 'sdp': sdp};
        bool needed() => current() && !stale() && s.revision == revision &&
            !s.reserve && _core.state.call?.id == s.id;
        var posted = await _post(s.peer, description, needed: needed);
        // Retry one failed enqueue on the same link. A different network
        // requires fresh candidates, never a delayed copy of stale SDP.
        if (!posted && needed() && !s.proposed && !s.connected) {
          await Future<void>.delayed(const Duration(milliseconds: 350));
          if (needed() && !s.proposed && !s.connected) {
            posted = await _post(s.peer, description, needed: needed);
          }
        }
        if (current()) s.rtcSignalMs = signalClock.elapsedMilliseconds;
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
        failCurrent('signal');
        return false;
      }
    } catch (_) {
      // Keep local SDP, ICE server details and credentials out of diagnostics.
    }
    awaitingDescription = false;
    if (current()) s.rtcStartMs = setupClock.elapsedMilliseconds;
    if (current() && stale() && regather > 0) return await refresh();
    failCurrent(earlyFailure ?? (link is AndroidRtcLink ? link.failureStage : null) ?? 'engine');
    return false;
  }

  Future<void> _answerReceipt(_RtcSession s) async {
    if (s.answerReceiptStarted) return;
    s.answerReceiptStarted = true;
    // Do not resend a successfully enqueued receipt or extend the ringing
    // window. Retry failures only, while this exact acceptance is pending.
    bool needed() => identical(s, _session) && s.acceptedHere &&
        active(s.peer) && !s.connected && !s.ready.isCompleted &&
        !s.answerReceiptSubmitted && _core.state.call?.id == s.id &&
        s.profile == _core.state.settings.profile &&
        s.identity == _core.contactOf(s.peer)?.ik;
    const delays = [0, 250, 500, 1000, 2000, 3000];
    for (final delay in delays) {
      if (delay > 0) await Future<void>.delayed(Duration(milliseconds: delay));
      if (!needed()) return;
      if (!available(s.peer)) continue;
      s.answerReceiptAttempts++;
      if (await _post(s.peer, {'id': s.id, 'k': 'answering216'}, needed: needed)) {
        if (identical(s, _session)) s.answerReceiptSubmitted = true;
        return;
      }
    }
  }

  Future<bool> _signal(String peer, Map<String, Object?> msg) async {
    final id = msg['id'] as String;
    if (msg['k'] == 'offer' && _session == null) {
      if (!available(peer)) return false;
      _routingReport(peer, 'sending');
      if (!await _approve([peer]) ||
          _session != null ||
          !available(peer) ||
          _core.state.call?.id != id ||
          _core.state.call?.status != 'ringing') {
        _routingReport(peer, available(peer) ? 'consent' : 'noRoute');
        return false;
      }
      final outgoing = _RtcSession(peer, id, true)
        ..torTest = msg['torTest'] == true || _core.privateOnlineCalls
        ..video = msg['wantVideo'] == 1;
      _session = outgoing;
      _consent(outgoing);
      outgoing.capable = _eligible(outgoing);
      if (outgoing.torTest && !outgoing.capable) {
        _finish(peer, id);
        return false;
      }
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
      if (s.capable && s.torTest) _warmLokinet(s, outgoingRinging: true);
      final sent = await _post(peer, {
        ...msg,
        if (s.torTest) 'k': 'torOffer200',
        if (s.capable) 'reserve192': 1,
        if (s.capable) 'enhanced193': 1,
        if (s.capable) 'media242': _core.onlineTransportPolicy.mediaCapabilities,
        if (s.capable) 'hotOnion': 1,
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
      // Receipt is independent of ICE and never starts the microphone.
      fire(_answerReceipt(s));
      if (s.capable && _eligible(s)) {
        if (s.hot) _frames(s);
        s.accept = {...msg, if (s.hot) 'hotOnion': 1};
        if (s.torTest) {
          if (!s.hot) return false;
          _propose(s);
          return s.proposed;
        }
        s.deadline?.cancel();
        s.deadline = Timer(
          Duration(milliseconds: reserveDelayMs(
              mobile: _core.internet.path == InternetPath.mobile, hot: s.hot)),
          // _propose owns the offline retry and revalidates identity and consent.
          () => _propose(s),
        );
      }
      return _negotiate(s, null, {
        ...msg,
        if (s.capable && _eligible(s)) 'reserve192': 1,
        if (s.hot && _eligible(s)) 'hotOnion': 1,
        if (s.resumable) 'resume': 1,
        if (s.retrySetup) 'iceRetry': 1,
        if (s.incremental) 'incremental': 1,
      });
    }
    return _post(peer, msg);
  }

  // A candidate is negotiated only on the already accepted, connected Tor
  // call. The native peer binding must pass AEAD round-trip proof before
  // the existing encrypted call frames can use it; never start ICE.
  bool _overlayCurrent(_RtcSession s) => _core.overlayCallProvider != null &&
      _core.privateOnlineCalls && !_core.state.settings.maximum &&
      _core.onlineTransportPolicy.commonMedia(s.remoteMedia) != TransportProfile.maximum &&
      _usingReserve(s) && s.generation == _core.internet.generation;

  void _retireOverlay(_RtcSession s) {
    s.cancelWarmup?.call();
    s.cancelWarmup = null;
    s.privateTraffic.stop();
    s.torFallback.stop();
    s.overlayGuard?.cancel();
    s.overlayGuard = null;
    s.overlay?.close();
    s.overlay = null;
    s.overlayAnswer = null;
    s.overlayReplyPending = false;
    s.overlayVideoReceive = Future<void>.value();
    s.overlayVideoPackets = s.overlayVideoBytes = 0;
  }

  OverlayCallNegotiation? _newOverlay(_RtcSession s) {
    if (!_overlayCurrent(s) || s.overlay != null || s.overlayAttempted) return null;
    s.overlayAttempted = true;
    s.overlayEpoch = _core.internet.generation;
    final epoch = s.overlayEpoch;
    final candidate = OverlayCallNegotiation(
      provider: _core.overlayCallProvider!, profileOnly: s.remoteMedia != null,
      timeout: _core.overlayCallProvider is PendingCallProvider
          ? OverlayCallNegotiation.nativeReservation : const Duration(seconds: 8),
      profile: _core.onlineTransportPolicy.commonMedia(s.remoteMedia),
      callId: s.id, peer: s.peer, caller: s.caller,
      current: () => _overlayCurrent(s) && epoch == _core.internet.generation,
    );
    s.overlay = candidate;
    final maxTicks = candidate.provider is PendingCallProvider
        ? OverlayCallNegotiation.negotiationBudget(caller: true).inSeconds + 1
        : 35;
    final replacing = s.privateGeneration != null;
    var ticks = 0;
    s.overlayGuard = Timer.periodic(const Duration(seconds: 1), (_) {
      // Once the media owner starts the proof, its own bounded challenge
      // watchdog owns liveness. Maintain the Tor reserve in either case.
      if (!identical(s.overlay, candidate)) return;
      ticks++;
      if (!_overlayCurrent(s) || epoch != _core.internet.generation ||
          candidate.setupExpired(ticks, maxTicks)) {
        _retireOverlay(s);
        return;
      }
      if (!candidate.retired) return;
      final recover = s.connected && candidate.canRecoverLokinet(
          active: s.privateGeneration, epoch: _core.internet.generation,
          recoveredEpoch: s.recoveredLokinetEpoch, lowPower: _core.mobile._lowPower);
      // A replacement may have just consumed the peer's refresh cooldown.
      // Keep observing the call so hangup and network changes cancel this wait.
      if (recover && replacing && ticks < 10) return;
      _retireOverlay(s);
      if (recover && _overlayCurrent(s)) {
        s.recoveredLokinetEpoch = _core.internet.generation;
        s.overlayAttempted = false;
        fire(_offerOverlay(s));
      }
    });
    return candidate;
  }

  Future<void> _offerOverlay(_RtcSession s) async {
    if (!s.caller || !_overlayCurrent(s)) return;
    final candidate = _newOverlay(s);
    if (candidate == null) return;
    bool needed() => identical(s.overlay, candidate) && _overlayCurrent(s);
    final previous = s.privateGeneration;
    final generation = hex(random(16));
    s.privateGeneration = generation;
    if (candidate.provider is PendingCallProvider) {
      fire(_post(s.peer, {'id': s.id, 'k': 'overlayPrepare241',
        'previous': ?previous, 'generation': generation}, needed: needed));
    }
    final offer = await candidate.offer(generation);
    if (offer == null || !needed()) return;
    for (var i = 0; i < 3 && needed(); i++) {
      if (candidate.boundTransport != null) return;
      await _post(s.peer, {'id': s.id, 'k': 'overlayOffer241',
        'previous': ?previous,
        if (candidate.provider is PendingCallProvider) 'parallelBind': true, ...offer}, needed: needed);
      if (i < 2) await Future<void>.delayed(const Duration(seconds: 2));
    }
  }

  Future<void> _overlaySignal(_RtcSession s, Map<String, dynamic> msg) async {
    if (!_overlayCurrent(s)) return;
    if (msg['k'] == 'overlayBind241') {
      if (s.caller) s.overlay?.prepareBind(msg);
      return;
    }
    if (msg['k'] == 'overlayAnswer241') {
      final candidate = s.overlay;
      if (s.caller && candidate != null && await candidate.accept(msg)) {
        fire(_startOverlayMedia(s, candidate));
      }
      return;
    }
    if (s.caller || s.overlayReplyPending) return;
    if (s.privateGeneration != null && msg['generation'] != s.privateGeneration) return;
    final cached = s.overlayAnswer;
    if (cached != null) {
      if (cached['generation'] == msg['generation']) {
        await _post(s.peer, {'id': s.id, 'k': 'overlayAnswer241', ...cached},
            needed: () => _overlayCurrent(s) && identical(cached, s.overlayAnswer));
      }
      return;
    }
    final candidate = s.overlay ?? _newOverlay(s);
    if (candidate == null || candidate.retired) return;
    s.overlayReplyPending = true;
    bool needed() => identical(s.overlay, candidate) && _overlayCurrent(s);
    try {
      final answer = await candidate.answer(msg, binding: (hint) {
        if (needed()) {
          fire(_post(s.peer, {'id': s.id, 'k': 'overlayBind241', ...hint}, needed: needed));
        }
      });
      if (answer == null || !needed()) return;
      s.privateGeneration = answer['generation'] as String;
      s.overlayAnswer = answer;
      await _post(s.peer, {'id': s.id, 'k': 'overlayAnswer241', ...answer}, needed: needed);
      if (needed()) fire(_startOverlayMedia(s, candidate));
    } finally {
      if (identical(s.overlay, candidate)) s.overlayReplyPending = false;
    }
  }

  Future<void> _startOverlayMedia(_RtcSession s, OverlayCallNegotiation candidate) async {
    bool current() => identical(s.overlay, candidate) && _overlayCurrent(s) && !candidate.retired;
    // The Tor ready callback can precede the call manager's live transition.
    for (var i = 0; i < 12 && current() && !candidate.mediaStarted; i++) {
      if (await _core.calls.openPrivateMedia(s.peer, s.id, candidate,
          packet: (kind, data) {
            if (current()) _overlayPacket(s, candidate, kind, data);
          }, changed: (ready) {
            if (identical(s.overlay, candidate)) {
              if (ready && current() && candidate.profile == TransportProfile.balanced) {
                _lokinetHistory.verified(_core.internet.generation);
              }
              s.window.routeChanged();
              s.privateTraffic.stop();
              s.torFallback.stop();
              _core.state.touch();
            }
          })) { return; }
      if (i < 11) await Future<void>.delayed(const Duration(milliseconds: 150));
    }
  }

  // Called exclusively after Signal decryption and contact identity checks.
  Future<void> _receive(String peer, Map<String, dynamic> msg, {int? lane}) async {
    // Reply through the working SMP conversation for this call only. The
    // normal lane list remains authoritative after a network transition.
    final reply = lane == null ? null : (_core.mobile._epoch, lane);
    final forced = msg['k'] == 'torOffer200';
    if (forced) {
      if (msg['reserve192'] != 1 || msg['enhanced193'] != 1 ||
          msg['hotOnion'] != 1) { return; }
      msg = {...msg, 'k': 'offer'};
    }
    final id = msg['id'], stamp = msg['ts'], kind = msg['k'];
    // Signal has already authenticated and consumed this frame. Losing the
    // socket while opening it must not discard an end/decline or strand
    // an accepted call. Keep consent and the paired identity mandatory.
    if (!allowed(peer) ||
        !_core.mobile.paired(peer) ||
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
          'received198', 'presented198', 'answering216',
          'accept',
          'answer',
          'iceFinal',
          'video193', 'direct193', 'reply193',
          'reserve192', 'ack192', 'retry192', 'path192',
          'overlayRefresh242', 'overlayPrepare241', 'overlayOffer241', 'overlayAnswer241', 'overlayBind241',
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
      if (_core.state.settings.maximum || _core.privateOnlineCalls) return;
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
      // A regular offer from Performance is accepted only if it can negotiate
      // the authenticated onion reserve. Reject unsupported peers rather than
      // gather direct ICE candidates on a protected profile.
      final private = forced || _core.privateOnlineCalls;
      if (private && (!_anonymousCapable || msg['reserve192'] != 1 ||
          msg['enhanced193'] != 1 || msg['hotOnion'] != 1)) {
        fire(_post(peer, {'k': 'decline', 'id': id, 'r': 'route'}));
        return;
      }
      if (_ended.containsKey('$peer/$id')) return;
      if (s != null ||
          (_core.state.call != null && _core.state.call?.status != 'ended')) {
        if (s != null && !s.caller && s.peer == peer && s.id == id) {
          if (reply != null) s.replyPath = reply;
          _core.calls.repeatProgress(peer, id);
          return;
        }
        if (s?.peer != peer || s?.id != id) {
          fire(_post(peer, {'k': 'decline', 'id': id, 'r': 'busy'}));
        }
        return;
      }
      _session = _RtcSession(peer, id, false)
        ..replyPath = reply
        ..torTest = private
        ..remoteMedia = msg['media242']
        ..capable = msg['reserve192'] == 1
        ..hot = msg['hotOnion'] == 1 && msg['enhanced193'] == 1
        ..enhanced = msg['enhanced193'] == 1
        ..video = msg['wantVideo'] == 1
        ..incremental = msg['incremental'] == 1
        ..resumable = msg['resume'] == 1
        ..retrySetup = msg['iceRetry'] == 1;
      await _core.calls.onSignal(peer, msg, viaRelay: true);
      if (_core.state.call?.id != id || _core.state.call?.status != 'ringing') {
        _finish(peer, id);
      } else {
        _core.state.call = {...?_core.state.call, 'simplexCall': true, if (private) 'torTest': true};
      }
      return;
    }
    if (s == null || s.peer != peer || s.id != id) return;
    // A one-sided handover must also retire the other phone's endpoint.
    // Accept a refresh only for the exact current call and generation.
    if (kind == 'overlayRefresh242' || kind == 'overlayPrepare241' ||
        kind == 'overlayOffer241') {
      final request = kind == 'overlayRefresh242';
      final previous = s.privateGeneration;
      if (_overlayCurrent(s) && _core.overlayCallProvider is PendingCallProvider &&
          OverlayCallNegotiation.mayRefresh(caller: s.caller, request: request,
            active: previous, previous: msg['previous'], next: msg['generation'],
            elapsedMs: s.remoteRefresh.isRunning ? s.remoteRefresh.elapsedMilliseconds : null)) {
        s.remoteRefresh..reset()..start();
        _retireOverlay(s);
        s.overlayAttempted = false;
        if (request) {
          fire(_offerOverlay(s));
        } else {
          s.privateGeneration = msg['generation'] as String;
        }
      }
      if (request) return;
    }
    if (kind == 'overlayPrepare241') {
      if (!s.caller && _overlayCurrent(s) && !s.overlayAttempted &&
          _core.overlayCallProvider is PendingCallProvider &&
          OverlayCallNegotiation.validGeneration(msg['generation'])) {
        if (s.privateGeneration != null && s.privateGeneration != msg['generation']) return;
        s.privateGeneration = msg['generation'] as String;
        _newOverlay(s)?.prepareLokinet(msg['generation']);
      }
      return;
    }
    if (kind == 'overlayOffer241' || kind == 'overlayAnswer241' || kind == 'overlayBind241') {
      if (_core.overlayCallProvider is PendingCallProvider) {
        fire(_overlaySignal(s, msg));
      } else {
        await _overlaySignal(s, msg);
      }
      return;
    }
    if (kind == 'answering216') {
      final current = _core.state.call;
      if (s.caller && !s.connected && current != null && current.id == id &&
          current.peer == peer && current.status == 'ringing' &&
          current.dir == 'out' && current['simplexCall'] == true &&
          current['remoteAnswer216'] != true) {
        _core.calls.remoteAnswering(peer, s.id);
        _core.mobile._confirm209(peer);
      }
      return;
    }
    if (reply != null && const {'received198', 'presented198', 'accept',
        'answer', 'resumeOffer', 'resumeAnswer', 'reserve192', 'ack192'}.contains(kind)) {
      s.replyPath = reply;
    }
    if (s.caller &&
        const {'received198', 'presented198', 'accept'}.contains(kind)) {
      _core.mobile._confirm209(peer);
    }
    if (kind == 'video193' || kind == 'direct193' || kind == 'reply193') {
      _enhancedSignal(s, msg);
      return;
    }
    if (const {'reserve192','ack192','retry192','path192'}.contains(kind)) {
      _reserveSignal(s, msg);
      return;
    }
    if (s.torTest && const {'accept','answer','iceFinal','resumeRequest',
        'resumeOffer','resumeAnswer'}.contains(kind)) { return; }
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
      if (s.capable && msg['hotOnion'] == 1 && _eligible(s)) _frames(s);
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

// Session-scoped measurements. No endpoint, SDP, contact, wall clock or keys.
class _TorMetrics {
  final clock = Stopwatch();
  int txAudio = 0, rxAudio = 0, txVideo = 0, rxVideo = 0;
  bool opened = false;
  int peakRtt = 0;
  final setup = Stopwatch();
  int connections = 0, directReturns = 0, setupMs = 0;
  int directDrops = 0, longestSilence = 0;
  int audioDrops = 0, videoDrops = 0, videoRestores = 0, videoManual = 0;

  Map<String, Object> snapshot({
    required bool forced, required bool connected, required bool reserve,
    required bool video, required int rtt, required int gaps,
  }) {
    final ms = clock.elapsedMilliseconds;
    final path = !connected ? 'offline' : !reserve ? 'P2P' :
        video ? 'Tor AV' : 'Tor audio';
    return {
      'mode': forced ? 'Tor only' : 'auto',
      'path': path,
      'onionOpened': opened,
      'torConnections': connections,
      'p2pDrops': directDrops,
      'maxMediaSilenceMs': longestSilence,
      'torAudioDrops': audioDrops,
      'torVideoDrops': videoDrops,
      'torVideoRestores': videoRestores,
      'torVideoManual': videoManual,
      'automaticFallback': !forced && opened,
      'p2pReturns': directReturns,
      'torSetupMs': setupMs,
      'torActiveMs': ms,
      'torAudioTx': txAudio, 'torAudioRx': rxAudio,
      'torVideoTx': txVideo, 'torVideoRx': rxVideo,
      'torTxKbps': ms == 0 ? 0 : (txAudio + txVideo) * 8 ~/ ms,
      'torRxKbps': ms == 0 ? 0 : (rxAudio + rxVideo) * 8 ~/ ms,
      'rttMs': rtt, 'torPeakRttMs': peakRtt, 'audioGaps': gaps,
    };
  }
}
