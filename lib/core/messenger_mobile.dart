part of 'messenger_core.dart';

class _HistoryCoolingDown implements Exception {
  const _HistoryCoolingDown();
}

typedef _HeldEnvelope = ({
  String? source,
  String ik,
  int arrival,
  Uint8List data,
  bool packed,
});

/// Native Briar chat and sealed Messenger fallback use distinct BSP groups.
class MobileFallback {
  MobileFallback._(this._core, this._open)
      : _overlayRouting = OverlaySdkRouting(provider: _core.overlaySmpProvider);
  final OverlaySdkRouting _overlayRouting;
  int _nextTorAudit = 0;
  // Report only a configured, currently verified route, never a preference.
  PrivateTransport? get actualSmpTransport {
    if (!enabled || _client?.running != true || !torReady) return null;
    final overlay = _overlayRouting.activeOverlay;
    // The health check can revoke a stale lease. Never label that instant
    // Tor before a fresh SDK stop, readback and startup have completed.
    return _overlayRouting.usable ? overlay ?? PrivateTransport.tor : null;
  }
  final _Base _core;
  final Future<SimplexChat> Function()? _open;
  SimplexChat? _client;
  Future<SimplexChat>? _opening;
  final _loaded = <String>{};
  final _slots = <String, int>{};
  final _ready = <String, int>{};
  final _invites = <int, Map<String, dynamic>>{};
  final _retryJoin = <int, int>{};
  final _joinDelay = <int, int>{};
  final _retryReply = <int, int>{};
  final _accepting = <int>{};
  final _busy = <String>{};
  final _lastProbe = <String, int>{};
  final _upgradePeers = <String, String>{};
  final _probeDelay = <String, int>{};
  final _missingRoute = <String>{};
  static const _repairLane = '@repair';
  final _readyReply = <String, int>{};
  Timer? _timer;
  int _interval = 0;
  int _nextTick = 0;
  int _timerWakes = 0, _nativeWakes = 0;
  int _handoverUntil = 0;
  int? _routeStarted;
  int? lastRouteReadyMs;
  final _routeRecovery = RouteRecoveryDiagnostics();
  int get receiptDeferrals => _capacityWaits;
  int get recoveredReceipts => _recoveredReceipts;
  Map<String, int> get delayedMessages => _delayReasons();

  int? get oldestWaitingSeconds {
    int? first;
    for (final m in _core.state.visibleOutbox) {
      if (_automatic(m) && m.ts > 0) first = min(first ?? m.ts, m.ts);
    }
    return first == null ? null : max(0, (now() - first) ~/ 1000);
  }
  bool get _negotiating => const {'ringing', 'connecting'}.contains(_core.state.call?.status);
  bool get _changingNetwork => _retryClock.elapsedMilliseconds < _handoverUntil;
  StreamSubscription<void>? _receiver;
  bool _notified = false;
  int _receiverRetryAt = 0, _receiverFailures = 0, _receiverGeneration = 0;
  final _observedAt = <(int, int), int>{};
  final _sampler = SubscriptionSampler();
  final _recentChecks = <String, int>{};
  bool _automatic(Msg m) =>
      !_core._heldForTor(m) &&
      !m.retryPaused &&
      m['manualRetryOnly'] != true &&
      !m.unsent &&
      !m.attachmentMissing;
  // Keep the normal sweep for new sends and pending uploads. A verified
  // upload waiting for its next proof need not poll the contact list at 2s.
  // Only extend the safety sweep for healthy, event-driven sessions.
  // Pending receipts and uploads keep their original deadlines.
  static int idleSweep(int tick, int quiet, {required bool busy}) {
    if (busy || quiet < 8) return 4 * tick;
    return max(4 * tick, min(16000, 8 * tick));
  }

  bool _lowPower = false;
  int _idleSweeps = 0;
  // Do not defer an outstanding receipt, active transfer or call.
  static int quietSweep(int tick, int quiet, {required bool lowPower, required bool busy}) =>
      idleSweep(tick, lowPower && !busy ? max(quiet, 8) : quiet, busy: busy);

  bool get _pendingTraffic =>
      _hasWork || _receipts.isNotEmpty || _interactive;

  // Receipt and upload deadlines are calculated separately in
  // _nextBackground. A distant deadline alone need not reset quiet time.
  bool get _interactive =>
      _busy.isNotEmpty || _retryReply.isNotEmpty ||
      _invites.isNotEmpty ||
      _core.state.call != null ||
      _core.groupCalls.busy ||
      _core.documents.busy ||
      _core.xftp._active.isNotEmpty ||
      _profile == SecurityProfile.performance;

  static bool receiptWindow(int at, int time) =>
      time >= at && time - at < 3600000;

  bool get _hasWork => _core.state.outbox.values.any(_automatic);

  // Absence of evidence is not evidence of suspension. Require a recent
  // negative observation for every configured connection, including spares.
  bool _suspended(String id) {
    final live = _liveSlots[id];
    if (live == null || live.isEmpty) return false;
    final clock = _retryClock.elapsedMilliseconds;
    return live.every(
      (slot) => _subscriptions.keys.any(
        (k) =>
            k.$2 == slot &&
            _lanes[id]?.contains(k.$1) == true &&
            _subscriptions[k] == false &&
            _observedAt[k] != null &&
            clock - _observedAt[k]! <= 2 * _core.tm('smpHealth') + 2000,
      ),
    );
  }

  bool _enabled = false, _polling = false, _closed = false;
  bool failed = false;
  int _lastSync = 0, _lastProbeScan = 0;
  int? _lastSuccessfulPoll;
  int? get syncAgeSeconds {
    final at = _lastSuccessfulPoll;
    return at == null ? null : max(0, _retryClock.elapsedMilliseconds - at) ~/ 1000;
  }
  bool _background = false;
  bool _all = true;
  final _exceptions = <String>{};

  bool _loadingRoutes = false;
  Map<SecurityProfile, Set<DeliveryPath>> _profiles = {};
  bool _nostrConsent = false, _brambleConsent = false, _autoChanging = false;
  bool get _autoConsent => _nostrConsent || _brambleConsent;
  Set<String> _excludedSlots = {};
  String get _onionPeers => '$_setting/pairedOnions';
  final _private = <String, _PrivateBinding>{};
  String privateIssues(String id) => _private[id]?.issues ?? '';
  String? privateRoutes(String id) =>
      _private[id]?.link.routes.map((r) => r.name).join(' · ');
  final _briarWindows = <String, BriarWindow>{};
  void clearPrivateRoutes([String? id]) {
    _nextScan = 0;
    _briarScan.invalidate(id);
    for (final key in id == null ? _briarWindows.keys.toList() : [id]) {
      final window = _briarWindows.remove(key);
      if (window != null) fire(window.close());
    }
    for (final key in id == null ? _private.keys.toList() : [id]) {
      _private.remove(key)?.link.close();
    }
  }

  bool get privateTorRequired => _tor;
  // The optional peer-to-peer listener is separate from required Tor routing.
  bool get briarTor => _tor || (_brambleConsent && _core.torGateway != null);

  Future<void> _releaseOptionalTor() async {
    if (_tor || _brambleConsent || !_requestedTor || _warmingBriar) return;
    _requestedTor = false;
    _verifiedTorEpoch = -1;
    _nextTorCheck = _warmAfter = 0;
    _bootstrap = TorBootstrap();
    await _core.torGateway?.stop();
  }

  bool _warmingBriar = false;
  int _warmAfter = 0;
  Future<void> _warmBriar() async {
    if (_tor ||
        !briarTor ||
        !_privateAllowed ||
        offline ||
        _warmingBriar ||
        _elapsed < _warmAfter ||
        !_core.state.contacts.keys.any(
          (id) => _briarLocal(id) && !autoExcluded(id),
        )) {
      return;
    }
    _warmingBriar = true;
    final epoch = _epoch;
    final ready = privateTorReady;
    _warmAfter = _elapsed + 5000;
    try {
      // Only Bramble uses this gateway. Never install a proxy on the SMP client here.
      await _checkTor(optional: true);
      if (epoch != _epoch || !privateTorReady || _tor) return;
      _warmAfter = _nextTorCheck;
      if (!ready) {
        fire(_syncBriar());
        _core.state.touch();
      }
    } catch (_) {
      // Bootstrap retries are independent of direct SMP and Nostr.
    } finally {
      _warmingBriar = false;
      if (epoch == _epoch &&
          !_tor &&
          !privateTorReady &&
          _briarWindows.isNotEmpty) {
        fire(_syncBriar());
      }
      await _releaseOptionalTor();
    }
  }

  String _verifiedSlot(String id, {bool tor = false}) {
    if (!_eligiblePrivate(id, tor: tor)) throw StateError('unavailable');
    return _contactSlot(id);
  }

  String _contactSlot(String id) {
    final peer = _core.contactOf(id)!;
    return c.sha256
        .convert(utf8(jsonEncode(['nostr-v1', _core.me.id, id, peer.ik])))
        .toString();
  }

  bool _briarLocal(String id) =>
      !_closed &&
      !_core._changingProfile &&
      briarTor &&
      _brambleConsent &&
      _privateKnown(id) &&
      !_core.state.insecureStorage &&
      !_core.mesh.devCrypto &&
      _core.chatOf(id)?.vaultHidden != true &&
      _core.contactOf(id)?.identityVerified == true;

  BriarWindow _makeBriar(String id, String slot) {
    _briarScan.invalidate(id);
    final window = BriarWindow(
      slot,
      () => _briarLocal(id) && _contactSlot(id) == slot,
      () async => await _core.db.get('kv', 'briar-chat-v1/$slot') as Map? ?? {},
      (value) => _core.db.put('kv', 'briar-chat-v1/$slot', value),
    )..network = () => _eligiblePrivate(id, tor: true);
    window.checkingTor = () => _warmingBriar && _maintain && !offline && !_tor;
    window.pairedWindows = () => {
      for (final entry in _briarWindows.entries)
        if (!entry.value.closed && entry.value.current())
          entry.value: _core.contactOf(entry.key)?.name ?? entry.key,
    };
    window.onRelayReady = () {
      if (identical(_briarWindows[id], window)) _core.resendFor(id);
    };
    window.onEnvelope = (bytes) => _receiveBriar(id, window, bytes);
    window.onClose = () {
      if (identical(_briarWindows[id], window)) {
        _briarWindows.remove(id);
      }
    };
    _briarWindows[id] = window;
    return window;
  }

  final _recovering = <String, Future<BriarWindow?>>{};
  Future<BriarWindow?> recoverBriar(String id) => _recovering.putIfAbsent(
    id,
    () => _recoverBriar(id).whenComplete(() {
      _recovering.remove(id);
    }),
  );

  Future<BriarWindow?> _recoverBriar(String id) async {
    if (!_briarLocal(id)) return null;
    final slot = _contactSlot(id);
    if (_briarWindows.containsKey(id)) return _briarWindows[id];
    if (!await _core.db.has('kv', 'briar-chat-v1/$slot') ||
        !_briarLocal(id) ||
        slot != _contactSlot(id)) {
      return null;
    }
    if (_briarWindows.containsKey(id)) return _briarWindows[id];
    final window = _makeBriar(id, slot);
    try {
      await window.restore();
      return window;
    } catch (_) {
      await window.close();
      rethrow;
    }
  }

  final _briarScan = BriarScanCache();
  int _nextScan = 0;
  bool _scanning = false;
  Future<void> _syncBriar() async {
    if (!_core.legacyRouteAdapters) return;
    for (final entry in _briarWindows.entries.toList()) {
      final window = entry.value;
      final id = entry.key;
      fire(
        window.tick().then<void>((_) async {
          if (identical(_briarWindows[id], window) &&
              window.authorScope.isNotEmpty) {
            await window.syncRooms(_briarWindows.values.toList());
          }
          if (!identical(window, _nativeBriar(id)) || window.retries.isEmpty) {
            return;
          }
          final clock = _retryClock.elapsedMilliseconds;
          for (final mid in window.retries.keys.toList()) {
            final m = _core.state.outbox[mid];
            if (m == null || !(m.undelivered?.contains(id) ?? false)) {
              window.retries.remove(mid);
            } else if (m.waiting &&
                _automatic(m) &&
                !pending(m, id) &&
                window.retries[mid]!.at <= clock) {
              _core.resendFor(id);
              break;
            }
          }
        }),
      );
    }
    if (_scanning ||
        !briarTor ||
        !privateTorReady ||
        !_brambleConsent ||
        offline ||
        _retryClock.elapsedMilliseconds < _nextScan) {
      return;
    }
    _scanning = true;
    _nextScan = _retryClock.elapsedMilliseconds + 60000;
    try {
      for (final id in _core.state.contacts.keys.toList()) {
        if (_closed || !_brambleConsent || !privateTorReady) break;
        if (_briarWindows.containsKey(id) || !_briarLocal(id)) continue;
        final slot = _contactSlot(id);
        if (!_briarScan.shouldRead(id, slot, _retryClock.elapsedMilliseconds)) {
          continue;
        }
        try {
          final window = await recoverBriar(id);
          if (window != null) {
            fire(window.tick());
          } else if (_briarLocal(id) &&
              !_briarWindows.containsKey(id) &&
              slot == _contactSlot(id)) {
            _briarScan.missing(id, slot, _retryClock.elapsedMilliseconds);
          }
        } catch (error) {
          diagLog('Briar restore failed ${error.runtimeType}');
        }
      }
    } finally {
      _scanning = false;
    }
  }

  Map<BriarWindow, String> briarInvitees(BriarWindow current) => {
    for (final e in _briarWindows.entries)
      if (e.value != current &&
          current.authorScope.isNotEmpty &&
          current.authorScope == e.value.authorScope &&
          e.value.current() &&
          !e.value.closed &&
          e.value.author.isNotEmpty &&
          e.value.canQueueGroups &&
          (e.value.ready || e.value.automatic))
        e.value: _core.contactOf(e.key)?.name ?? e.key,
  };

  Future<BriarWindow> startBriar(
    String id,
    String own,
    String peer,
    bool listen, {
    bool sharedAuthor = false,
  }) async {
    final old = await recoverBriar(id);
    if (old != null) {
      if (old.automatic || old.connected) throw StateError('busy');
      await old.close();
    }
    final slot = _verifiedSlot(id, tor: true);
    if (_briarWindows.containsKey(id)) throw StateError('busy');
    final window = _makeBriar(id, slot);
    try {
      final scope = sharedAuthor
          ? c.sha256
                .convert(utf8(jsonEncode(['briar-shared-v1', _core.me.id])))
                .toString()
          : '';
      await window.start(own, peer, listen, scope: scope);
      return window;
    } catch (_) {
      await window.close();
      rethrow;
    }
  }

  Future<String> briarProbe(String id, {String? own, String? peer, bool listen = false}) async => throw StateError('disabled');
  Future<String> nostrPublicKey(String id) async => throw StateError('disabled');

  // Device-local consent. The slot includes both identities and the peer IK.
  // Never persist the private key or the native handle in Messenger storage.
  static const _reservePrefix = 'nostr-reserve-v1';
  final _openingReserves = <String>{};
  bool pendingReserve(String id) => false;

  Future<void> _forgetReserve(String id) async {
    if (_core.contactOf(id)?.ik == null) return;
    final key = '$_reservePrefix/${_contactSlot(id)}';
    await _core.db.del('kv', key);
    _core.state.touch();
  }

  Future<void> connectNostr(
    String id,
    String own,
    String relay,
    String peer,
    bool auth,
    bool Function() visible, {
    bool automatic = false,
  }) async {
    throw StateError('disabled');
  }

  Future<void> disconnectRoute(String id, PrivateRoute route) async {
    if (_core.contactOf(id)?.ik != null) {
      await _saveAutomatic(_nostrConsent, _brambleConsent, {
        ..._excludedSlots,
        _contactSlot(id),
      });
    }
    if (route == PrivateRoute.nostr) await _forgetReserve(id);
    if (_private[id]?.link.routes.contains(route) == true) setPrivateRoutes(id,null);
  }

  void _validateRoute(String id, PrivateRoutes link) {
    if (link.routes.any((r) => !_permitted(r)) ||
        !_eligiblePrivate(id, tor:false)) {
      throw StateError('unavailable');
    }
    if (_private.entries.any(
      (e) => e.key != id && e.value.link.sameMailbox(link),
    )) {
      throw const FormatException('duplicate');
    }
  }

  bool nostrGroups(String id) =>
      _private[id]?.groups == true &&
      _private[id]!.link.routes.contains(PrivateRoute.nostr);

  bool nostrMedia(String id) =>
      _private[id]?.media == true &&
      _private[id]!.link.routes.contains(PrivateRoute.nostr);
  Future<void> setNostrMedia(String id, bool enabled) =>
      _setReservePermission(id, 'media', enabled);
  Future<void> setNostrGroups(String id, bool enabled) =>
      _setReservePermission(id, 'groups', enabled);
  Future<void> _setReservePermission(
    String id,
    String field,
    bool enabled,
  ) async {
    final binding = _private[id];
    // Turning a reserve off is a local action, even in airplane mode.
    final slot = enabled ? _verifiedSlot(id, tor: _tor) : _contactSlot(id);
    final key = '$_reservePrefix/$slot';
    bool valid() =>
        !_closed &&
        identical(binding, _private[id]) &&
        binding != null &&
        binding.ik == _core.contactOf(id)?.ik &&
        binding.link.routes.contains(PrivateRoute.nostr) &&
        _contactSlot(id) == slot;
    if (binding == null ||
        !binding.link.routes.contains(PrivateRoute.nostr) ||
        !_openingReserves.add(key)) {
      throw StateError('unavailable');
    }
    try {
      final row = await _core.db.get('kv', key);
      if (row is! Map || !valid() || (enabled && !_configuredPrivate(id))) {
        throw StateError('changed');
      }
      await _core.db.put('kv', key, {
        ...row.cast<String, Object?>(),
        field: enabled,
      });
      if (!valid()) throw StateError('changed');
      if (field == 'media') {
        binding.media = enabled;
      } else {
        binding.groups = enabled;
      }
      if (enabled) {
        binding.link.wakeNostr();
        _readPrivate();
      }
      _core.resendFor(id);
      _core.state.touch();
    } finally {
      _openingReserves.remove(key);
    }
  }

  void setPrivateRoutes(
    String id,
    PrivateRoutes? link, {
    bool groups = false,
    bool media = false,
  }) {
    if (link != null) _validateRoute(id, link);
    final previous = _private.remove(id);
    if (!identical(previous?.link, link)) previous?.link.close();
    if (link != null) {
      _private[id] = _PrivateBinding(
        _core.contactOf(id)!.ik!,
        link,
        groups,
        media,
      );
      _readPrivate();
      _core.resendFor(id);
    }
    _core.state.touch();
  }

  bool selected(String id) => enabled && (_all != _exceptions.contains(id));

  Future<void> _saveSelection(bool all, Set<String> exceptions) async {
    await _core.db.put('kv', _setting, {
      'all': all,
      'exceptions': exceptions.toList(),
    });
    _all = all;
    _exceptions
      ..clear()
      ..addAll(exceptions);
  }

  Future<void> select(String id, bool use) async {
    if (!enabled || _closed || _core.contactOf(id) == null) {
      throw StateError('unavailable');
    }
    final next = {..._exceptions};
    if (use == _all) {
      next.remove(id);
    } else {
      next.add(id);
    }
    if (!_all && next.isEmpty) {
      await disable();
      return;
    }
    await _saveSelection(_all, next);
    _proof209.remove(id);
    _probeTimes.remove(id);
    _checking209.remove(id);
    _pairProofDue.remove(id);
    _resetHealth();
    _ready.remove(id);
    _lastProbe.remove(id);
    _probeDelay.remove(id);
    _readyReply.remove(id);
    _lastSync = _lastProbeScan = 0;
    _core.state.touch();
    if (!use) {
      _upgradePeers.remove(id);
      _volatileInbox.removeWhere((k, _) => k.$1 == id);
      clearPrivateRoutes(id);
      await _forgetReserve(id);
      for (final entry in _invites.entries.toList()) {
        if (entry.value['peer'] == id) await _discardInvite(entry.key);
      }
      _core.rtc._cancel(id);
      _localChecks.removeWhere((k, _) => k.$1 == id);
      _askedReceipt.removeWhere((k, _) => k.$1 == id);
      _savedCursor.remove(id);
      _lateCursor.remove(id);
      _piggybackAfter.remove(id);
      _renewedAfter.remove(id);
      _capacityUntil.remove(id);
      await _dropReceipts(id);
    }
    if (use) {
      _loaded.remove(id);
      _resumeInbox();
      await sync();
    }
  }

  // Checkpoints are local to the encrypted device database. A connection
  // number alone is never sufficient: match the pinned identity AND the
  // native contact, and never replace an existing or pending invitation.
  // A stale primary must never overwrite or hide a different, pinned
  // native binding. Keep its cursor and use a separate recovery lane.
  static const _checkpointLane = '@checkpoint214';
  final _nextIndexRead = <String, int>{};
  final _pairProofDue = <String, int>{};
  final _recoverable = <String, Map>{};
  String _checkpoint(String id) => '${_key(id)}/route207';

  final _savedRoutes = <String, (String, int, int, int)>{};

  Future<void> _saveRoute(String id, SxContact peer, int cursor) async {
    final ik = _core.contactOf(id)?.ik;
    if (ik == null || ik.isEmpty || !_verifiedForRepair(id) ||
        _core.state.hidesChat(id) || _slots[id] != peer.connection ||
        _invites.containsKey(peer.connection) || _joining(id)) {
      return;
    }
    final binding = (ik, peer.id, peer.connection, cursor);
    if (_savedRoutes[id] == binding) return;
    try {
      await _core.db.put('kv', _checkpoint(id), {
        'ik': ik, 'native': peer.id, 'conn': peer.connection, 'cursor': cursor,
      });
      if (_slots[id] == peer.connection && _core.contactOf(id)?.ik == ik) {
        _savedRoutes[id] = binding;
      }
    } catch (_) {
      // Retry at the next review without blocking ordinary delivery.
    }
  }

  Future<void> _recoverRemote(
    Map<int, SxContact> links, bool Function() current,
  ) async {
    for (final id in _recoverable.keys.toList()) {
      if (!current()) return;
      final data = _recoverable[id];
      if (data == null || !_verifiedForRepair(id) || _joining(id) ||
          _busy.contains(id) || _core.state.hidesChat(id)) {
        continue;
      }
      final peer = _core.contactOf(id)!;
      final slot = data['conn'], cursor = data['cursor'];
      if (slot is! int || slot <= 0 || cursor is! int || cursor < 0 ||
          peer.ik == null || peer.ik!.isEmpty || peer.ik != data['ik'] ||
          _invites.containsKey(slot) ||
          _connections(id).contains(slot)) {
        _recoverable.remove(id);
        continue;
      }
      final live = links[slot];
      if (live == null || live.id != data['native'] ||
          _slots.containsValue(slot) ||
          _spares.values.any((lanes) => lanes.containsValue(slot))) {
        continue;
      }
      final primary = _slots[id];
      if (primary != null && (_connections(id).any(links.containsKey) ||
          _spares[id]?.containsKey(_checkpointLane) == true)) {
        continue;
      }
      if (!_busy.add(id)) continue;
      try {
        bool valid() => current() && identical(_core.contactOf(id), peer) &&
            peer.ik == data['ik'] && _verifiedForRepair(id) &&
            identical(_recoverable[id], data) && _slots[id] == primary &&
            !_slots.containsValue(slot) &&
            !_spares.values.any((lanes) => lanes.containsValue(slot)) &&
            !_joining(id) && !_invites.containsKey(slot) &&
            !_core.state.hidesChat(id);
        final key = _key(id);
        final prior = await _core.db.get('kv', key);
        if (!valid()) continue;
        if (primary != null) {
          if (prior is! Map || prior['conn'] != primary || prior['offer'] != null ||
              prior['replyPending'] == true || !_safe209(id)) {
            continue;
          }
          final existing = await _core.db.get('kv', '$key/$slot');
          if (!valid()) continue;
          if (existing == null) {
            await _core.db.put('kv', '$key/$slot', {
              'conn': slot, 'cursor': cursor, 'recoveredNative': live.id, 'ik': peer.ik,
            });
          } else if (existing is! Map || existing['conn'] != slot ||
              existing['recoveredNative'] != live.id || existing['ik'] != peer.ik) {
            continue;
          }
          if (!valid()) continue;
          final lanes = {...?_spares[id], _checkpointLane: slot};
          await _core.db.put('kv', '$key/spares', lanes);
          if (!valid()) {
            _loaded.remove(id);
            continue;
          }
          _spares[id] = lanes;
          _recoverable.remove(id);
          _resumeReceiptChecks(id);
          _pairProofDue[id] = slot;
          continue;
        }
        if (prior != null) continue;
        await _core.db.put('kv', key, {'conn': slot, 'cursor': cursor});
        if (!valid()) {
          _loaded.remove(id);
          continue;
        }
        _slots[id] = slot;
        _pairProofDue[id] = slot;
        _recoverable.remove(id);
      } catch (_) {
        // Leave the native binding intact. Retry on a subsequent load.
        _recoverable.remove(id);
        _loaded.remove(id);
      } finally {
        _busy.remove(id);
      }
    }
  }

  // Independent authenticated SMP connections, with a separate cursor for
  // each inbox. A second queue must exist before the first host goes down.
  final _lanes = <String, List<int>>{};
  final _liveSlots = <String, Set<int>>{};
  final _spares = <String, Map<String, int>>{};
  final _nextSpare = <String, int>{};
  final _provisioning = <String>{};
  final _penaltyUntil = <int, int>{};
  final _preferred = <String, int>{};
  final _speed = DeliverySpeed();
  int _hedgeReview = 0;
  final _attempts = <String, ({DeliveryPath path, bool fallback})>{};
  final _latency = <int, int>{};
  final _samples = <int, int>{};

  // Learn from real Messenger receipts. Very late delivery is often due to
  // an offline recipient. Do not rank the server by that waiting period.
  void _confirmed(String id, int via, int sentAt) {
    final elapsed = now() - sentAt;
    if (!_healthy(via) || elapsed < 0 || elapsed > 12000) return;
    final old = _latency[via];
    _latency[via] = old == null ? elapsed : (old * 3 + elapsed) ~/ 4;
    _samples[via] = (_samples[via] ?? 0) + 1;
    final paths = _routes(id).where(_healthy).toList();
    if (paths.isEmpty) return;
    final measured = paths.where(_latency.containsKey).toList()
      ..sort((a, b) => _latency[a]!.compareTo(_latency[b]!));
    if (measured.isEmpty) return;
    final best = measured.first;
    // Sample an unmeasured alternative with the next real text on a slow
    // path, without transmitting duplicate probes to every public server.
    final untried = paths.where((n) => !_latency.containsKey(n)).firstOrNull;
    if (untried != null &&
        (_latency[best]! > 1000 || (_samples[best] ?? 0) >= 3)) {
      _preferred[id] = untried;
    } else {
      final previous = _preferred[id];
      _preferred[id] =
          previous != null &&
              measured.contains(previous) &&
              _latency[previous]! <= _latency[best]! + 75
          ? previous
          : best;
    }
  }

  final _primaryHosts = <String, Set<String>>{};
  List<String>? _hosts;
  int _hostsRetry = 0;
  int _lastReview = 0;
  final _localChecks =
      <(String, String), ({int tries, int next, bool requested})>{};
  final _askedReceipt =
      <(String, String), ({int tries, int next, String? proof})>{};
  final _checking = <(String, String)>{};
  int _lastInbox = 0;
  int _drainAfter = 0, _drainFailures = 0, _wakeErrors = 0;

  // Native activity is a wakeup hint. A failed drain must not prevent
  // reading persisted chat items, checking subscriptions or sending receipts.
  Future<bool> _drainActivity(SimplexChat engine) async {
    if (_retryClock.elapsedMilliseconds < _drainAfter) return false;
    try {
      final changed = await engine.changed().timeout(
        Duration(milliseconds: _core.tm('smpSnapshot')),
      );
      _drainFailures = _drainAfter = 0;
      return changed;
    } catch (error) {
      _wakeErrors++;
      final delay = 1000 << min(_drainFailures, 5);
      if (_drainFailures < 5) _drainFailures++;
      _drainAfter =
          _retryClock.elapsedMilliseconds + delay + _jitter.nextInt(delay ~/ 4);
      diagLog('simplex activity unavailable ${error.runtimeType}');
      return false;
    }
  }

  int routeCount(String id) => selected(id) ? (_lanes[id]?.length ?? 0) : 0;
  final _suspendedUntil = <int, int>{};
  bool _healthy(int lane) => (_penaltyUntil[lane] ?? 0) <= now() &&
      (_suspendedUntil[lane] ?? -1) < _retryClock.elapsedMilliseconds;

  List<int> _routes(String id, {int? first}) {
    final current = _lanes[id] ?? const <int>[];
    final pref = first ?? _preferred[id];
    return [
      if (pref != null &&
          current.contains(pref) &&
          (_healthy(pref) || first != null))
        pref,
      for (final n in current)
        if (n != pref && _healthy(n)) n,
      for (final n in current)
        if (!_healthy(n) && n != first) n,
    ];
  }

  void _down(String id, int lane) {
    _penaltyUntil[lane] = now() + 120000;
    _preferred.remove(id);
    _latency.remove(lane);
    _samples.remove(lane);
    _nextSpare.remove(id);
    _lastSync = 0;
  }

  Future<void> _addLane(
    String id,
    String host,
    int conn, {
    String? offer,
    required bool Function() valid,
  }) async {
    if (!valid()) return;
    final db = _core.db;
    await db.put('kv', '${_key(id)}/$conn', {'conn': conn, 'offer': ?offer});
    if (!valid()) return;
    final spares = {...?_spares[id], host: conn};
    await db.put('kv', '${_key(id)}/spares', spares);
    if (!valid()) {
      _loaded.remove(id);
      return;
    }
    _spares[id] = spares;
    _lastSync = 0;
  }

  Future<void> _reserve(String id, int primary) async {
    if (!available(id) ||
        _core.me.id.compareTo(id) >= 0 ||
        (_nextSpare[id] ?? 0) > now() ||
        !_provisioning.add(id)) {
      return;
    }
    // Healthy redundant paths need no server queries. Retry unconfirmed
    // offers with bounded backoff instead of abandoning a remote peer.
    if ((_lanes[id] ?? const <int>[]).where(_healthy).length >= 2) {
      _provisioning.remove(id);
      return;
    }
    _nextSpare[id] = now() + 45000;
    try {
      final hosts = _hosts;
      if (hosts == null || hosts.length < 2) return;
      final client = _client!;
      final epoch = _epoch;
      final identity = _core.contactOf(id)?.ik;
      bool valid() => epoch == _epoch && identical(client, _client) &&
          _core.contactOf(id)?.ik == identity && _ready[id] == primary &&
          available(id) && !blockedFor(id);
      if (!valid()) return;
      final used = _primaryHosts[id] ?? await client.contactServers(primary);
      if (!valid()) return;
      _primaryHosts[id] = used;
      final extras = _spares[id] ?? {};
      if (!available(id)) return;
      final live = _lanes[id] ?? [];
      if (live.where(_healthy).length >= 2) return;
      final candidates = hosts
          .where((h) => !used.contains(h) && !extras.containsKey(h))
          .toList();
      String? target, link;
      for (final e in extras.entries.toList()) {
        if (e.key == _repairLane || e.key == _checkpointLane) continue;
        final row = await _core.db.get('kv', '${_key(id)}/${e.value}');
        if (!valid()) return;
        if (row is Map &&
            row['offer'] is String &&
            (row['attempts'] ?? 0) is int &&
            ((row['attempts'] ?? 0) < 3 ||
                (candidates.isEmpty &&
                 (row['retryAt'] is! int || row['retryAt'] <= now() ||
                  row['retryAt'] > now() + 3600000)))) {
          target = e.key;
          link = row['offer'] as String;
          await _core.db.put('kv', '${_key(id)}/${e.value}', {
            ...row,
            'attempts': min(10, ((row['attempts'] as int?) ?? 0) + 1),
            'retryAt': now() + 3600000,
          });
          break;
        }
      }
      if (target == null) {
        if (candidates.isEmpty) return;
        // Spread new queues across the entire eligible preset pool.
        candidates.shuffle(Random.secure());
        for (final candidate in candidates) {
          if (!valid()) return;
          try {
            final next = await client.invite(host: candidate);
            if (!valid()) return;
            target = candidate;
            link = next.link;
            await _addLane(id, target, next.connection, offer: link, valid: valid);
            break;
          } on SxException {
            continue;
          }
        }
      }
      if (target != null && link != null && valid()) {
        await _post(id, {
          't': 'smpStandby',
          'v': 1,
          'host': target,
          'offer': link,
        }, needed: valid);
      }
    } finally {
      _provisioning.remove(id);
    }
  }

  bool _matchesHost(String link, String host) {
    try {
      final args = Uri.parse(link).fragment;
      final query = Uri.splitQueryString(args.substring(args.indexOf('?') + 1));
      final smp = query['smp'];
      if (smp == null || !smp.startsWith('smp://')) return false;
      final server = smp.substring(6).split('/').first.split('@').last;
      return server.split(',').first.toLowerCase() == host;
    } on FormatException {
      return false;
    }
  }

  Future<void> _acceptReserve(String id, Map body) async {
    final host = body['host'], link = body['offer'];
    if (!available(id) ||
        _core.me.id.compareTo(id) <= 0 ||
        body['v'] != 1 ||
        host is! String ||
        !(_hosts?.contains(host) ?? false) ||
        link is! String ||
        !SimplexChat.validLink(link) ||
        !_matchesHost(link, host) ||
        (_spares[id]?.containsKey(host) ?? false) ||
        !_provisioning.add(id)) {
      return;
    }
    try {
      final epoch = _epoch;
      final client = _client!;
      final identity = _core.contactOf(id)?.ik;
      bool valid() => epoch == _epoch && identical(client, _client) &&
          _core.contactOf(id)?.ik == identity && available(id) &&
          !(_spares[id]?.containsKey(host) ?? false);
      final slot = await client.join(link, host: host);
      await _addLane(id, host, slot, valid: valid);
    } finally {
      _provisioning.remove(id);
    }
  }

  int _epoch = 0, _reported = -1, _lastReconnect = 0;
  Future<void>? _stopping;
  final _retryClock = Stopwatch()..start();
  final _jitter = Random.secure();
  int? _rebindAfter;
  bool _deferredRebind = false;
  int _syncFailures = 0, _retryAt = 0;
  // A pre-handover item can be stranded on the previous socket even with
  // just one lane. Give the engine a grace interval to upload the original.
  final _stranded = <(String, String), ({int item, int due})>{};

  void _trackUpload(String id, Msg m, int item) {
    if (item <= 0 ||
        !selected(id) ||
        m.unsent ||
        !(m.undelivered?.contains(id) ?? false)) {
      return;
    }
    final key = (id, m.id);
    // One accelerated retry per message and recipient. Callback bursts
    // must not postpone it or multiply native uploads.
    _stranded.putIfAbsent(
      key,
      () => (
        item: item,
        due: _retryClock.elapsedMilliseconds + _core.tm('smpHandoff'),
      ),
    );
  }

  bool get offline =>
      _core.internet.path == InternetPath.none || !_core.internet.validated;
  bool get reconnecting => _allowed && _reported != _epoch;
  bool paired(String id) => _ready.containsKey(id) && _known(id);
  String get _transport => switch (_core.internet.path) {
    InternetPath.mobile => 'cellular',
    InternetPath.wifi => 'wifi',
    InternetPath.none => 'none',
    _ => 'other',
  };

  // SimpleX can finish an already enqueued native upload after a process
  // restart. Keep its SOCKS binding until that upload is no longer pending.
  // This is distinct from a new dispatch: held messages still require Maximum.
  bool _drainingTorUploads = false;
  bool get _tor => _core.state.settings.torSmp || _drainingTorUploads;

  bool _pendingTorUpload(Msg m, String peer) =>
      m['torRequired'] == true &&
      !m.unsent &&
      (m.undelivered?.contains(peer) ?? false) &&
      (_value(m, 'smpItems', peer) ?? 0) > 0 &&
      m[_torMarker(peer, m, DeliveryPath.simplex)] != false;

  bool _mustDrainTor() => _core.state.outbox.values.any(
    (m) =>
        m['torRequired'] == true &&
        m.undelivered?.whereType<String>().any(
              (id) => _pendingTorUpload(m, id),
            ) ==
            true,
  );

  bool get _blocked => _tor && _core.torGateway == null;
  bool get enabled =>
      _enabled && simplexOn && !_core.profileIncomplete && !_blocked;
  bool get pausedByProfile => _enabled && _blocked;
  // A read failure for one SMP contact does not invalidate the Tor listener.
  // Keep the separate SimpleX failure indicator and per-lane backoff.
  // The validity of the local Tor circuit is separate from SMP health.
  int _verifiedTorEpoch = -1;
  bool get privateTorReady =>
      briarTor &&
      _maintain &&
      !offline &&
      _verifiedTorEpoch == _epoch &&
      _nextTorCheck > 0 &&
      _retryClock.elapsedMilliseconds < _nextTorCheck + 6000;

  bool get torReady => _syncFailures == 0 && _verifiedSmpRoute;

  // A prior snapshot timeout is not a failure of a freshly checked
  // circuit. Inbound scans must not discard the first page after recovery.
  bool get _verifiedSmpRoute => _overlayRouting.usable &&
      _verifiedTorEpoch == _epoch && torProxyReady(
    permitted: _tor && _maintain && !offline,
    running: enabled ? _client?.running == true : _privateAllowed && briarTor,
    port: _torPort == _verifiedGatewayPort ? _torPort : null,
    networkReported: _reported == _epoch,
    nowMs: _retryClock.elapsedMilliseconds,
    nextCheckMs: _nextTorCheck,
    syncFailures: 0,
  );
  String _webTunnel = '';
  String get webTunnel => _webTunnel;
  TorBootstrap _bootstrap = TorBootstrap();
  BridgeCycle _cycle = BridgeCycle();
  String? get activeBridge => torReady ? _cycle.active : null;
  bool get onionAvailable => torReady && _onion?.ready == true;
  LegacyLink? _onion;
  int _onionAttempts = 0, _onionConfirmed = 0, _onionFallbacks = 0;
  void _closeOnion() {
    _onion?.close();
    _onion = null;
  }

  Future<void> _listenOnion(TorExtensions gateway) async {
    if (_onion?.closed == true) _closeOnion();
    late final LegacyLink link;
    link = _onion ??= gateway.createLink((id, payload) async {
      final epoch = _epoch;
      bool current() =>
          epoch == _epoch &&
          identical(link, _onion) &&
          available(id) &&
          _known(id) &&
          _core.state.settings.torOnion;
      if (!current()) return null;
      String? saved;
      final ok = await _core._relayInput(
        id,
        payload,
        current,
        onionSaved: (mid) => saved = mid,
      );
      final peer = _core.contactOf(id);
      if (!ok || saved == null || peer == null || !current()) return null;
      final ack = await _core.buildPacket(peer, {
        't': 'smpReceipt',
        'id': saved,
      }, true);
      return current() ? decodePacket(ack).payload : null;
    });
    try {
      await link.start(gateway.publish);
    } on Exception catch (error) {
      diagLog('onion listener unavailable ${error.runtimeType}');
      if (identical(_onion, link)) _closeOnion();
    }
  }

  // _torPort anchors the running SDK to the verified Tor reserve, also
  // used by onion/Bramble and mixed-profile controls. An active overlay
  // has its own generation-owned authenticated proxy lease. Optional Bramble Tor must
  // track its own verified endpoint even when SMP is direct or disabled.
  int? _verifiedGatewayPort;
  int? _verifiedBinding;
  int? _torPort;
  bool _requestedTor = false;
  int _nextTorCheck = 0;
  Future<void>? _starting;
  Future<int?> _checkTor({bool optional = false}) async {
    if (optional ? _tor || !briarTor : !_tor) return null;
    final stamp = _retryClock.elapsedMilliseconds;
    if (_verifiedTorEpoch == _epoch &&
        _verifiedGatewayPort != null &&
        stamp < _nextTorCheck) {
      return _verifiedGatewayPort;
    }
    final epoch = _epoch;
    _requestedTor = true;
    final gateway = _core.torGateway!;
    int? port;
    try {
      if (unsupportedBridge) throw const SxException('unsupportedBridge');
      port = _core.state.settings.torBridges
          ? await _cycle.poll(
              gateway as TorExtensions,
              stamp,
              _webTunnel,
              network: _transport,
              snowflake: _core.state.settings.torSnowflake,
            )
          : await _bootstrap.poll(gateway, stamp, _transport);
    } catch (_) {
      if (epoch == _epoch) _verifiedTorEpoch = -1;
      rethrow;
    }
    // A previous route may finish polling after _network invalidated the
    // listener. Never publish or refresh the new route's cache from it.
    if (epoch != _epoch) return null;
    if (port == null || port <= 0 || port > 65535) {
      _verifiedTorEpoch = -1;
      throw Exception('Tor unavailable');
    }
    int? binding;
    if (gateway is TorBinding) {
      try {
        binding = await (gateway as TorBinding).bindingId(port);
        if (epoch != _epoch) return null;
        if (binding == null) throw Exception('Tor binding expired');
      } catch (_) {
        if (epoch == _epoch) _verifiedTorEpoch = -1;
        rethrow;
      }
    }
    final rebound =
        _verifiedGatewayPort != null &&
        (_verifiedGatewayPort != port || _verifiedBinding != binding);
    if (rebound) {
      // Ephemeral ADD_ONION services belong to the previous Tor process.
      // Keep authenticated pins in storage, but never advertise its addresses.
      _verifiedTorEpoch = -1;
      _torPort =
          null; // Require SMP to reconnect even if Android reused the port.
      _closeOnion();
      for (final window in _briarWindows.values.toList()) {
        window.networkChanged();
      }
      _nextScan = 0;
    }
    if (_allowed && _core.state.settings.torOnion && gateway is TorExtensions) {
      await _listenOnion(gateway);
      if (epoch != _epoch) return null;
    }
    _verifiedGatewayPort = port;
    _verifiedBinding = binding;
    _verifiedTorEpoch = epoch;
    _nextTorCheck = _retryClock.elapsedMilliseconds + 10000;
    if (briarTor && _autoConsent) {
      if (rebound) {
        fire(_syncBriar());
      }
      _readPrivate();
    }
    return port;
  }

  Future<void> _prepareAndStart(
    SimplexChat engine,
    int? port,
    bool Function() current,
  ) async {
    _syncStage = 'operators';
    final rules = await engine.prepare();
    if (await needsReview(rules) || engine.name == null) {
      throw const SxException('consent');
    }
    if (current()) await _startClient(engine, port, current);
  }

  Future<void> _startClient(
    SimplexChat engine,
    int? port,
    bool Function() current,
  ) async {
    if (!current() || _tor != (port != null)) return;
    if (port == null || _core.torGateway == null) throw StateError('Tor required');
    _syncStage = 'proxy';
    await _overlayRouting.start(engine, torPort: port,
        profile: _core.onlineTransportPolicy.profile, generation: _epoch,
        current: () => current() && _tor,
        starting: () => _syncStage = 'start');
    if (current() && engine.running && _overlayRouting.usable) _torPort = port;
  }

  Future<void> _pauseForPrivacy() async {
    _invalidateRoute();
    _timer?.cancel();
    _inboxTimer?.cancel();
    _inboxTimer = null;
    _resetHealth();
    await _stop();
  }

  void _resumeAfterPrivacy() {
    if ((!enabled && !_autoConsent) || _closed) return;
    _watch();
    _resumeInbox();
    _network();
  }

  bool get supported => _open != null;
  Future<String> createInvite() => _createInvite();

  bool invitationActive(String link) {
    try {
      final offer = parseRemoteInvite(link);
      return enabled && offer != null && offer.id == _core.me.id &&
          _unusedInvites.any((conn) => _invites[conn]?['ticket'] == offer.ticket);
    } catch (_) {
      return false;
    }
  }

  // Opening the add-contact QR or explicitly sharing starts one invitation.
  Future<String> contactInvitation() async {
    if (!_allowed || offline || _core.state.insecureStorage) {
      return shareInviteLink(_core.myInviteLink());
    }
    final epoch = _epoch;
    final profile = _core.state.settings.profile;
    final link = await _createInvite();
    if (_closed || !_allowed || epoch != _epoch ||
        profile != _core.state.settings.profile || (_tor && !torReady)) {
      final offer = parseRemoteInvite(link);
      if (offer != null) await _revokeInvites(offer.ticket);
      throw RipploError('invite_network');
    }
    return link;
  }
  int get pendingInvites => _unusedInvites.length;
  Future<void> revokeInvites({String? ticket}) => _revokeInvites(ticket);
  bool joining(String id) => enabled && _joining(id);
  int get count => _ready.keys.where(_known).length;
  final _subscriptions = <(int, int), bool>{};
  final _suspendedSince = <(int, int), int>{};
  int _nextHealth = 0, _repairAfter = 0, _repairs = 0;
  int _lastSaved = 0,
      _storageErrors = 0,
      _openErrors = 0,
      _pageErrors = 0,
      _rebinds = 0,
      _retryChecks = 0;
  int get subscribed => _subscriptions.values.where((v) => v).length;
  int get suspended => _subscriptions.length - subscribed;
  int get lanes => _lanes.entries
      .where((e) => _known(e.key))
      .fold(0, (sum, e) => sum + e.value.length);
  int get unpaired => _core.state.contacts.keys
      .where((id) => _known(id) && !_ready.containsKey(id))
      .length;

  // Allow-list only aggregate counters and predefined enums. Never include a
  // peer, host, relay URL, queue identifier, message or exception text.
  String _syncStage = 'idle', _syncError = 'none';
  String _lastSubmit = 'none';
  String get deliveryStage => _deliveryStage;

  int _lastProof = 0;
  bool get unsupportedBridge =>
      _core.state.settings.torBridges && _core.torGateway is! TorExtensions;

  String deliveryReport() => _deliveryReport();

  // An offer may be separated from its cancellation by a native page boundary.
  // The target is the snapshot at receipt, not a moving end of conversation.
  final _waitingOffers =
      <int, ({int until, List<Future<void> Function()> jobs})>{};
  final _laneRetry =
      <int, ({int failures, int next, int? blockedAt, int review})>{};
  void _resetHealth({bool keepOffers = false}) {
    _laneRetry.clear();
    _liveSlots.clear();
    if (!keepOffers) _waitingOffers.clear();
    _subscriptions.clear();
    _observedAt.clear();
    _recentChecks.clear();
    _suspendedSince.clear();
    _suspendedUntil.clear();
    _nextHealth = 0;
  }

  // Read a bounded rotating sample from the local native store. Don't send
  // pings or mistake missing API fields, silence or one pending sample for
  // a dead subscription. /reconnect is global, so bound it independently.
  Future<void> _health(
    SimplexChat engine,
    Map<int, SxContact> links,
    bool Function() current,
  ) async {
    final clock = _retryClock.elapsedMilliseconds;
    if (clock < _nextHealth || !current() || offline) return;
    final gap = _core.tm('smpHealth');
    _nextHealth = clock + gap;
    final paths = <(int, int)>{
      for (final id in {..._slots.keys, ..._spares.keys})
        if (_known(id))
          for (final conn in [if (_slots[id] case final int slot) slot, ...?_spares[id]?.values])
            if (links[conn] case final SxContact p) (p.id, conn),
    }.toList();
    final before = (subscribed, suspended);
    final known = paths.toSet();
    final lanes = paths.map((k) => k.$1).toSet();
    _latency.removeWhere((lane, _) => !lanes.contains(lane));
    _samples.removeWhere((lane, _) => !lanes.contains(lane));
    _penaltyUntil.removeWhere((_, until) => until <= now());
    _repairAfter209.removeWhere((_, until) => until <= clock);
    _answerAfter209.removeWhere((_, until) => until <= clock);
    _subscriptions.removeWhere((k, _) => !known.contains(k));
    _observedAt.removeWhere((k, _) => !known.contains(k));
    _suspendedSince.removeWhere((k, _) => !known.contains(k));
    _recentChecks.removeWhere((_, until) => clock >= until);
    final urgent = <String>{
      ..._recentChecks.keys,
      if (_core.state.call case final call?) call.peer,
      for (final entry in _receipts.keys) entry.$1,
      for (final m in _core.state.outbox.values)
        if (_automatic(m)) ...?m.undelivered?.whereType<String>(),
      for (final k in _pendingInbox.keys) k.$1,
    };
    // Slow down idle sampling only after every known subscription is healthy.
    if (_lowPower && urgent.isEmpty && !_changingNetwork && known.isNotEmpty && known.length <= 4 &&
        known.every((k) => _subscriptions[k] == true)) {
      _nextHealth = clock + gap + gap ~/ 2;
    }
    final slots = <int>{
      for (final id in urgent) ...[
        if (_slots[id] case final int slot) slot,
        ...?_spares[id]?.values,
      ],
    };
    final sample = _sampler.sample(
      paths,
      (k) => slots.contains(k.$2) || _subscriptions[k] == false,
    );
    var repair = false;
    for (final k in sample) {
      bool? active;
      try {
        active = await engine
            .subscription(k.$1, k.$2)
            .timeout(Duration(milliseconds: _core.tm('smpHandoff')));
      } catch (_) {
        // Unsupported or unavailable health query. Inbox reads still work.
        _pageErrors++;
      }
      if (!current() || offline) return;
      if (active == null) {
        _subscriptions.remove(k);
        _suspendedSince.remove(k);
        continue;
      }
      _subscriptions[k] = active;
      _observedAt[k] = _retryClock.elapsedMilliseconds;
      if (active) {
        _suspendedSince.remove(k);
      } else if (clock - (_suspendedSince[k] ??= clock) >=
          (slots.contains(k.$2)
              ? min(_changingNetwork || _negotiating ? 1500 : 3000, gap) : gap)) {
        repair = true;
      }
    }
    // Index once per health sweep, keeping route selection linear even
    // during a widespread outage. Unknown observations have no penalty.
    _suspendedUntil.clear();
    for (final key in _suspendedSince.keys) {
      final at = _observedAt[key];
      if (at == null) continue;
      _suspendedUntil[key.$1] = max(_suspendedUntil[key.$1] ?? 0, at + 2 * gap + 2000);
    }
    // During handover a failed subscription is more urgent than an idle
    // review. Keep the existing global reconnect budget and avoid ping traffic.
    if (urgent.isNotEmpty && (suspended > 0 || (_changingNetwork &&
        sample.any((k) => slots.contains(k.$2) && !_subscriptions.containsKey(k))))) {
      _nextHealth = min(_nextHealth, clock + (_changingNetwork || _negotiating ? 1500 : 3000));
    }
    if (before != (subscribed, suspended)) _core.state.touch();
    // A verified recovery ends the exponential penalty. Preserve the
    // minimum reconnect gap even if the network starts flapping again.
    if (_suspendedSince.isEmpty && subscribed > 0 &&
        _subscriptions.length == known.length && _repairs > 0) {
      _repairs = 0;
      _repairAfter = min(_repairAfter, clock + 60000);
    }
    if (repair) {
      for (final entry in _lanes.entries) {
        final id = entry.key;
        final primary = _ready[id];
        if (primary != null && entry.value.any(_healthy) &&
            entry.value.any((lane) => !_healthy(lane)) &&
            _verifiedForRepair(id) && _safe209(id) &&
            _core.me.id.compareTo(id) < 0 && (_nextSpare[id] ?? 0) <= now()) {
          fire(_reserve(id, primary));
          break;
        }
      }
    }
    if (!repair ||
        clock < _repairAfter ||
        clock < (_rebindAfter ?? 0) ||
        !current() ||
        offline) {
      return;
    }
    // Only attempt a parallel repair after repeated negative evidence.
    // One verified peer per reconnect, with its own cooldown and consent.
    for (final id in urgent) {
      if (_suspended(id) && canRefreshNearby(id) && _canSignal(id) &&
          !confirmedRecently(id) && clock >= (_repairAfter209[id] ?? 0)) {
        _stalled209(id);
        break;
      }
    }
    final backoff = 60000 << min(_repairs, 4);
    _repairAfter = clock + backoff + _jitter.nextInt(backoff ~/ 5);
    _repairs++;
    await engine.reconnect().timeout(
      Duration(milliseconds: _core.tm('smpSnapshot')),
    );
    if (!current()) return;
    _lastReconnect = now();
    _rebinds++;
    _rebindAfter = _retryClock.elapsedMilliseconds + _core.tm('smpRebindGap');
    _lastSync = 0;
    _notified = true;
    _core.state.touch();
  }

  // Private routes have their own opt-ins. Never let their maintenance
  // authorize a SimpleX engine start, invitation, or SMP mailbox operation.
  bool get _privateAllowed =>
      _autoConsent &&
      !_loadingRoutes &&
      !_blocked &&
      !_core.profileIncomplete &&
      !_core._changingProfile &&
      !_closed &&
      !_core.internet.radioOnly &&
      _core.internet.path != InternetPath.none;
  bool get _maintain => _allowed || _privateAllowed;

  bool _privateKnown(String id) =>
      (_privateAllowed || _allowed) &&
      !autoExcluded(id) &&
      (_all != _exceptions.contains(id)) &&
      _trustedPeer(id);

  bool get _allowed =>
      enabled &&
      !_core._changingProfile &&
      !_closed &&
      !_core.internet.radioOnly &&
      _core.internet.path != InternetPath.none;

  bool _known(String id) => selected(id) && _trustedPeer(id);
  bool _trustedPeer(String id) {
    final peer = _core.contactOf(id);
    return peer != null &&
        peer.ik != null &&
        !peer.conflict &&
        _core.consented(peer) &&
        id != _core.me.id;
  }

  bool available(String id) =>
      _allowed && _overlayRouting.usable &&
      (!_tor ||
          (_torPort != null &&
              _torPort == _verifiedGatewayPort &&
              privateTorReady)) &&
      _client?.running == true &&
      _reported == _epoch &&
      !offline &&
      paired(id);
  // A separate veto survives a failed write to the legacy selection key.
  String get _offKey => 'relayOff/${_core.me.id}';
  bool _reportedOffline = false;
  String get _setting => 'smpFallback/${_core.me.id}';
  String _key(String id) => '$_setting/$id';

  Future<SimplexChat> _engine() async {
    if (_open == null || _closed || _core.profileIncomplete || _blocked) {
      throw StateError('unavailable');
    }
    try {
      return _client ??= await (_opening ??= _open());
    } finally {
      _opening = null;
    }
  }

  // Operator acceptance is independent of the SDK's locally cached status.
  String get _termsKey => '$_setting/acceptedOperatorsV2';
  String _stamp(SxPolicy policy) => jsonEncode([
    policy.id, policy.providers, policy.text,
  ]);
  Future<bool> needsReview(SxPolicy policy) async =>
      policy.requiredIds.isNotEmpty ||
      (_client?.operatorTerms != null &&
       await _core.db.get('kv', _termsKey) != _stamp(policy));

  Future<SxPolicy> policy() async => (await _engine()).prepare();

  // Accept revised terms without replacing the existing contact selection.
  Future<void> renewTerms(SxPolicy policy) async {
    if (!enabled || _closed || _core.internet.radioOnly) {
      throw StateError('unavailable');
    }
    final intent = _intent;
    final engine = await _engine();
    if (intent != _intent || !enabled || _closed || _core.internet.radioOnly) {
      return;
    }
    await engine.accept(policy);
    if (engine.operatorTerms != null && intent == _intent && !_closed) {
      await _core.db.put('kv', _termsKey, _stamp(policy));
    }
    if (intent != _intent || !enabled || _closed) return;
    _hosts = null;
    _hostsRetry = 0;
    await sync();
  }

  // A contact-level opt-in must never enroll unrelated contacts.
  int _intent = 0;
  int _nextReceiptWake = 0;
  int _nextHandoverProbe = 0;
  int _lastRouteWake = -1000;
  int _fastRouteAfter = 0;
  Timer? _routeWake;
  Future<void>? _disabling;

  Future<void> enable(
    SxPolicy policy, {
    String? only,
    bool invitation = false,
  }) async {
    if (only != null && _core.contactOf(only) == null) {
      throw StateError('contact');
    }
    if (_closed || _core.internet.radioOnly || _blocked) {
      throw StateError('radio');
    }
    final intent = ++_intent;
    bool valid() =>
        intent == _intent && !_closed && !_blocked && !_core.internet.radioOnly;
    await _disabling;
    await _stopping?.timeout(Duration(milliseconds: _core.tm('smpSnapshot')));
    if (!valid()) return;
    final engine = await _engine();
    if (!valid()) return;
    if (engine.name == null) await engine.create('M${hex(random(8))}');
    if (!valid()) return;
    await engine.accept(policy);
    if (engine.operatorTerms != null && intent == _intent && !_closed) {
      await _core.db.put('kv', _termsKey, _stamp(policy));
    }
    if (!valid()) return;
    if (_closed || _blocked) throw StateError('disabled');
    await _saveSelection(only == null && !invitation, {?only});
    if (!valid()) return;
    if (await _core.db.has('kv', _offKey)) {
      if (!valid()) return;
      await _core.db.del('kv', _offKey);
      if (!valid()) return;
    }
    if (!simplexOn) await _updatePaths(_profile, {DeliveryPath.simplex: true});
    _core._stopRelays();
    _enabled = true;
    await _loadInbox();
    if (!valid() || !enabled) return;
    _invalidateRoute();
    _watch();
    await sync();
  }

  Future<void> _restore(bool restored) async {
    // A later build may support the transport. Retire restored device
    // state even if the native engine is unavailable on this launch.
    if (!supported && !restored) return;
    if (restored) {
      for (final key in await _core.db.keysByPrefix('kv', _reservePrefix)) {
        await _core.db.del('kv', key);
      }
      await _restoreReceipts(true);
      await _core.db.del('kv', _setting);
      for (final k in await _core.db.keysByPrefix('kv', _setting)) {
        await _core.db.del('kv', k);
      }
    } else {
      await _loadAutomatic();
      if (await _core.db.has('kv', _offKey)) {
        _loadingRoutes = false;
        await _loadInbox();
        _watch();
        fire(sync());
        return;
      }
      final config = await _core.db.get('kv', _setting);
      if (config is Map &&
          config['all'] is bool &&
          config['exceptions'] is List) {
        _all = config['all'] as bool;
        _exceptions.addAll((config['exceptions'] as List).whereType<String>());
        if (config.length > 2) await _saveSelection(_all, {..._exceptions});
      } else if (config != true) {
        _loadingRoutes = false;
        await _loadInbox();
        _watch();
        fire(sync());
        return;
      }
      _loadingRoutes = false;
      // Version 0.66.38 saved true for all contacts.
      _core._stopRelays();
      _enabled = true;
      await _restoreInvites();
      await _restoreReceipts(false);
      await _loadInbox();
      _watch();
      fire(sync());
    }
  }

  Future<void> _loadInbox() async {
    await _loadAutomatic();
    for (final key in await _core.db.keysByPrefix('kv', _setting)) {
      final parts = key.substring(_setting.length + 1).split('/');
      if (parts.length == 3 &&
          (parts[1] == 'inbox' ||
              parts[1] == 'overflow' ||
              parts[1] == 'recovery') &&
          _msgWireId(parts.last)) {
        _pendingInbox[(parts.first, parts.last)] ??= (attempt: 0, next: 0);
      }
    }
    _resumeInbox();
  }

  final _pendingInbox = <(String, String), ({int attempt, int next})>{};
  String _inboxKey(String id, String mid) => '${_key(id)}/inbox/$mid';
  String _overflowKey(String id, String mid) => '${_key(id)}/overflow/$mid';
  // The recovery record is in the same encrypted, device-only namespace.
  // Never send an acknowledgement for it until _commitInbox succeeds.
  String _recoveryKey(String id, String mid) => '${_key(id)}/recovery/$mid';
  Iterable<String> _copies(String id, String mid) => [
    _inboxKey(id, mid),
    _overflowKey(id, mid),
    _recoveryKey(id, mid),
  ];

  Future<void> _finishInbox(String id, String mid) async {
    _volatileInbox.remove((id, mid));
    for (final key in _copies(id, mid)) {
      if (await _core.db.has('kv', key)) await _core.db.del('kv', key);
    }
    _pendingInbox.remove((id, mid));
  }

  // Serialized with receipt and replay. A peer can also send to several
  // groups, so only discard envelopes addressed to the deleted conversation.
  Future<List<List<String>>> _snapshotInbox(String chat) async {
    final db = _core.db;
    final snapshot = <List<String>>[];
    final jobs = {..._pendingInbox.keys, ..._volatileInbox.keys};
    for (final key in await db.keysByPrefix('kv', _setting)) {
      final parts = key.substring(_setting.length + 1).split('/');
      if (parts.length == 3 && _copies(parts.first, parts.last).contains(key)) {
        jobs.add((parts.first, parts.last));
      }
    }
    for (final job in jobs) {
      final (id, mid) = job;
      bool matches(dynamic row) {
        if (row is! Map || row['data'] is! String) return false;
        try {
          final body = jsonDecode(unutf8(unb64(row['data'] as String)));
          return body is Map && body['id'] == mid && (body['g'] ?? id) == chat;
        } on FormatException {
          // Unclassifiable data must never be attributed to another chat.
          diagLog('invalid local inbox envelope isolated');
          return false;
        }
      }

      if (_volatileInbox[job] != null &&
          matches(_journalRow(_volatileInbox[job]!))) {
        snapshot.add([id, mid]);
        continue;
      }
      for (final key in _copies(id, mid)) {
        if (matches(await db.get('kv', key))) {
          snapshot.add([id, mid]);
          break;
        }
      }
    }
    return snapshot;
  }

  Future<void> _discardChatInbox(List jobs) async {
    for (final job in jobs.cast<List>()) {
      final id = job.first as String;
      final mid = job.last as String;
      for (final key in _copies(id, mid)) {
        if (!await _core.db.has('kv', key)) continue;
        try {
          await _core.db.del('kv', key);
        } catch (error) {
          diagLog('inbox delete deferred ${error.runtimeType}');
          await _core.db.put('kv', key, {'discarded': true});
        }
      }
      _volatileInbox.remove((id, mid));
      _pendingInbox.remove((id, mid));
    }
  }

  Future<bool> _journaled(String id, String mid) async =>
      await _core.db.has('kv', _inboxKey(id, mid)) ||
      await _core.db.has('kv', _overflowKey(id, mid)) ||
      await _core.db.has('kv', _recoveryKey(id, mid));
  // Same process only. Neither an acknowledgement nor durable storage.
  // Keep the original identity and arrival time even across contact changes.
  // Records avoid retaining a separate map and base64 string for every retry.
  final _volatileInbox = <(String, String), _HeldEnvelope>{};
  void _rememberWrite(String id, String mid, Map<String, Object?> row) {
    if (_inboxBlocked(reserve: true)) return;
    _volatileInbox.putIfAbsent((id, mid), () {
      final bytes = unb64(row['data'] as String);
      final identity = row['ik'] as String;
      final arrival = row['localArrivalMs'] as int;
      if (bytes.length >= 1024) {
        try {
          final packed = ZLibEncoder(level: 1).convert(bytes);
          if (packed.length + 64 < bytes.length) {
            return (
              source: row['source'] as String?,
              ik: identity,
              arrival: arrival,
              data: Uint8List.fromList(packed),
              packed: true,
            );
          }
        } on Exception catch (error) {
          diagLog('inbox compression unavailable ${error.runtimeType}');
        }
      }
      return (
        source: row['source'] as String?,
        ik: identity,
        arrival: arrival,
        data: bytes,
        packed: false,
      );
    });
  }

  Map<String, Object?> _journalRow(_HeldEnvelope memory) => {
    'source': ?memory.source,
    'ik': memory.ik,
    'localArrivalMs': memory.arrival,
    'data': b64(
      memory.packed
          ? Uint8List.fromList(zlib.decode(memory.data))
          : memory.data,
    ),
  };

  static const _burst = 128;
  bool get _inboxFull => _volatileInbox.length >= _burst;
  // Bound both the number of pending jobs and their retained bytes. Control
  // packets share the encrypted stream, so stop BEFORE opening a packet if
  // there is no space for another data record. No change to wire ordering.
  bool _inboxBlocked({bool reserve = false}) {
    // At most 16 additional compact data jobs or 64 KiB of estimated
    // storage. A size hint is never evidence of a packet's type or sender.
    if (_volatileInbox.length >= 4 * _burst + (reserve ? 16 : 0)) return true;
    var budget = _burst * 8192 + (reserve ? 192 : 128) * 1024;
    for (final held in _volatileInbox.values) {
      // Allow for IDs, the compact record, map entries and retry metadata.
      budget -= 1024 + held.data.length;
      if (budget <= 0) return true;
    }
    return false;
  }

  Timer? _inboxTimer;
  int _inboxDeadline = 0;
  bool _resumingInbox = false;

  void _stageRetry(String id, String mid) {
    final k = (id, mid);
    final tries = _pendingInbox[k]?.attempt ?? 0;
    final delay = 1000 << min(tries, 6);
    _pendingInbox[k] = (
      attempt: tries + 1,
      next:
          _retryClock.elapsedMilliseconds + delay + _jitter.nextInt(delay ~/ 4),
    );
    _resumeInbox(earlier: _pendingInbox[k]!.next);
  }

  // A backlog can contain hundreds of independently scheduled retries.
  // Cool down history writes only. Journal repair, live traffic and the
  // normal per-message retry schedule remain independent.
  int _failedCommits = 0, _commitAfter = 0;

  // Recovery of an already authenticated local journal must not require
  // an SMP subscription. Only the original paired route can attest its delivery.
  bool _inboxPeer(String id) =>
      _known(id) || (_autoConsent && _canUsePrivate(id));

  Future<bool> _saveCandidate(
    String id,
    String mid,
    String identity,
    dynamic row,
  ) async {
    if (row is! Map || row['ik'] != identity || row['data'] is! String) {
      return false;
    }
    late final Uint8List plain;
    late final dynamic body;
    try {
      plain = unb64(row['data'] as String);
      body = jsonDecode(unutf8(plain));
    } on FormatException {
      return false;
    }
    if (body is! Map<String, dynamic> ||
        body['id'] != mid ||
        body['t'] != 'msg' ||
        body['text'] is! String ||
        (body['text'] as String).length > maxText) {
      return false;
    }
    final chat = _core.routeChat(id, body);
    if (chat == null) return false;
    // Reject invalid references before attempting a commit. Storage errors
    // still propagate to retry, independently of malformed copies.
    if (body['reaction'] != null &&
        !_validReactionFields(
          body['reaction'],
          body['text'] as String,
          await _core._verifiedReply(chat, body['re'], reaction: true),
        )) {
      return false;
    }
    final local = '$id.$mid';
    if (_core.unsent.contains(local) || await _core._deletedText(local)) {
      return true;
    }
    final ik = unb64(identity);
    final ids = deriveIds(ik);
    if (ids.ripploId != id ||
        _closed ||
        !_inboxPeer(id) ||
        _core.contactOf(id)?.ik != identity) {
      throw StateError('inbox identity unavailable');
    }
    final source = PrivateRoute.values
        .where((r) => r.name == row['source'])
        .firstOrNull;
    bool validSource() =>
        source != null &&
        _permitted(source) &&
        _core.contactOf(id)?.ik == identity &&
        (chat == id || _groupAllowed(id, chat, source)) &&
        ((source == PrivateRoute.briar && _nativeBriar(id) != null) ||
            (_configuredPrivate(id) &&
                _private[id]!.link.routes.contains(source)));
    if (source == null ? !_known(id) : !validSource()) {
      throw StateError('inbox transport unavailable');
    }
    final stamp = row['localArrivalMs'];
    if (_retryClock.elapsedMilliseconds < _commitAfter) {
      throw const _HistoryCoolingDown();
    }
    try {
      final accepted = await _core._commitInbox(
        id,
        (ik: ik, tag: hex(ids.tag), plaintext: plain),
        body,
        chat,
        null,
        privateCheck: source == null ? null : validSource,
        onionSaved: source == null ? null : (_) {},
        localArrival: stamp is int && stamp > 0 && stamp <= now()
            ? stamp
            : null,
      );
      if (!accepted) throw StateError('inbox save unconfirmed');

      if (source != null) {
        final epoch = _epoch;
        final packet = await _core.buildPacket(_core.contactOf(id)!, {
          't': 'smpReceipt',
          'id': mid,
          'privateVia': source.name,
          if (chat != id) 'g': chat,
        }, true);
        bool current() => epoch == _epoch && validSource();
        if (!current()) throw StateError('route changed');
        final data = decodePacket(packet).payload;
        final window = chat == id && source == PrivateRoute.briar
            ? _nativeBriar(id)
            : null;
        final sent = window != null
            ? await window.relay(data)
            : await _private[id]!.link.submit(data, current, reply: source) !=
                  null;
        if (!sent) throw StateError('receipt pending');
      }
      _failedCommits = _commitAfter = 0;
    } catch (_) {
      if (++_failedCommits >= 3) {
        _commitAfter = _retryClock.elapsedMilliseconds + 500;
      }
      rethrow;
    }
    return true;
  }

  void _resumeInbox({int? earlier}) {
    if ((!enabled && !_autoConsent) ||
        _closed ||
        _resumingInbox ||
        (_inboxTimer != null && earlier != null && earlier >= _inboxDeadline) ||
        _pendingInbox.isEmpty) {
      return;
    }
    final keys = _pendingInbox.keys.where((k) => _inboxPeer(k.$1)).toList();
    if (keys.isEmpty) return;
    final next = keys.map((k) => _pendingInbox[k]!.next).reduce(min);
    // A device recovering from a storage error can have retries up to
    // 80s apart. A new job must not inherit the previous item's backoff.
    if (_inboxTimer != null && next >= _inboxDeadline) return;
    _inboxTimer?.cancel();
    _inboxDeadline = next;
    keys.sort(
      (a, b) => _pendingInbox[a]!.next.compareTo(_pendingInbox[b]!.next),
    );
    _inboxTimer = Timer(
      Duration(milliseconds: max(0, next - _retryClock.elapsedMilliseconds)),
      () {
        _inboxTimer = null;
        if (_closed || (!enabled && !_autoConsent)) return;
        _resumingInbox = true;
        _core.enqueue(() async {
          try {
            for (final k in keys.take(32)) {
              final (id, mid) = k;
              final job = _pendingInbox[k];
              final peer = _core.contactOf(id);
              if (job == null ||
                  job.next > _retryClock.elapsedMilliseconds ||
                  !_inboxPeer(id) ||
                  peer == null ||
                  _closed) {
                continue;
              }
              try {
                final memory = _volatileInbox[k];
                if (memory != null && peer.ik != memory.ik) {
                  _volatileInbox.remove(k);
                }
                // Validate every candidate independently. A malformed primary
                // must never mask (or erase) an authenticated recovery row.
                var committed = false;
                var unreadable = false;
                for (final key in _copies(id, mid)) {
                  final Object? row;
                  try {
                    row = await _core.db.get('kv', key);
                  } catch (error) {
                    _storageErrors++;
                    unreadable = true;
                    diagLog('inbox copy read failed ${error.runtimeType}');
                    continue;
                  }
                  if (row == null || (row is Map && row['discarded'] == true)) {
                    continue;
                  }
                  if (_closed ||
                      !_inboxPeer(id) ||
                      !identical(peer, _core.contactOf(id))) {
                    break;
                  }
                  final valid = await _saveCandidate(id, mid, peer.ik!, row);
                  if (valid) {
                    committed = true;
                    break;
                  }
                  _storageErrors++;
                  diagLog('invalid inbox copy isolated');
                  // Invalid copies are never committed. Clean them together
                  // only after checking every alternative, even on read-only KV.
                }
                if (_closed ||
                    !_inboxPeer(id) ||
                    !identical(peer, _core.contactOf(id))) {
                  continue;
                }
                if (!committed && _volatileInbox[k] != null) {
                  final held = _journalRow(_volatileInbox[k]!);
                  try {
                    final key = _inboxKey(id, mid);
                    await _core.db.put('kv', key, held);
                    final saved = await _core.db.get('kv', key);
                    // The encrypted journal now owns the retry. This is not
                    // a delivery receipt and does not complete the job.
                    if (saved is Map &&
                        saved['ik'] == held['ik'] &&
                        saved['data'] == held['data'] &&
                        saved['localArrivalMs'] == held['localArrivalMs'] &&
                        saved['discarded'] != true &&
                        identical(_volatileInbox[k], memory)) {
                      _volatileInbox.remove(k);
                    }
                  } catch (error) {
                    diagLog('inbox journal unavailable ${error.runtimeType}');
                  }
                  if (!await _saveCandidate(id, mid, peer.ik!, held)) {
                    throw StateError('unconfirmed volatile inbox');
                  }
                  committed = true;
                }
                if (!committed && unreadable) {
                  throw StateError('inbox retry pending');
                }
                await _finishInbox(id, mid);
              } on _HistoryCoolingDown {
                if (!_closed && _inboxPeer(id)) _stageRetry(id, mid);
              } catch (error) {
                _storageErrors++;
                // Keep the original until save, opt-out or session teardown.
                // _stageRetry already caps the retry rate.
                if (!_closed && _inboxPeer(id)) _stageRetry(id, mid);
                diagLog('simplex inbox retry failed ${error.runtimeType}');
              }
            }
          } finally {
            _resumingInbox = false;
            _resumeInbox();
          }
        });
      },
    );
  }

  bool _idleQueued = false;

  void _listen(SimplexChat engine) {
    if (_receiver != null ||
        _retryClock.elapsedMilliseconds < _receiverRetryAt) {
      return;
    }
    final activity = engine.activity;
    if (activity == null) return;
    final generation = ++_receiverGeneration;
    void fallback() {
      if (generation != _receiverGeneration) return;
      _receiverGeneration++;
      _receiver = null;
      final delay = 2000 << min(5, _receiverFailures);
      _receiverFailures++;
      _receiverRetryAt =
          _retryClock.elapsedMilliseconds + delay + _jitter.nextInt(delay ~/ 4);
      _lastSync = 0;
      if (_allowed) {
        _watch();
        // Drain once when the event stream dies. A missed final event must
        // not wait for a long background maintenance interval.
        if (!offline && !_closed) {
          _notified = true;
          if (!_polling) fire(sync());
        }
      }
    }

    _receiver = activity.listen(
      (_) {
        if (!_allowed ||
            _receiver == null ||
            generation != _receiverGeneration) {
          return;
        }
        _receiverFailures = 0;
        _nativeWakes++;
        _observeWake();
        _notified = true;
        if (!_polling && !offline) fire(sync());
      },
      cancelOnError: true,
      onError: (Object error) {
        _wakeErrors++;
        diagLog('simplex activity stream failed ${error.runtimeType}');
        fallback();
      },
      onDone: fallback,
    );
    _watch();
  }

  int _quietPolls = 0, _calm = 0;
  int _idleStart = 0, _idleEvents = 0, _warningUntil = 0;
  bool get frequentWakes => _retryClock.elapsedMilliseconds < _warningUntil;

  int _extraPages = 0;

  // A timed-out native response must never update a newer route. Use the
  // existing sync backoff, leaving cursors and pending receipts untouched.
  Future<List<SxContact>> _snapshot(SimplexChat engine) => engine
      .contacts()
      .timeout(Duration(milliseconds: _core.tm('smpSnapshot')));

  Completer<void>? _pendingHint;

  void _invalidateRoute() {
    _overlayRouting.invalidate();
    _nextContactSnapshot = 0;
    _epoch++;
    _pairProofDue.clear();
    _proof209.clear();
    _probeTimes.clear();
    _checking209.clear();
    _bootstrap.invalidatePending();
    _cycle.invalidatePending();
    _warmAfter = 0;
    _speed.reset();
    for (final binding in _private.values) {
      binding.checked.clear();
    }
    _attempts.clear();
    _privateCheckAfter = 0;
    final old = _pendingHint;
    _pendingHint = null;
    old?.complete();
  }

  // A slow current network hint may still succeed. When the epoch changes,
  // release the poller without reusing the stale result. NativeSimplex guards
  // duplicate maintenance commands until the original FFI request settles.
  Future<void> _reportRoute(SimplexChat engine) async {
    final changed = _pendingHint = Completer<void>();
    try {
      await Future.any<void>([
        engine.network(_transport, online: !offline),
        changed.future,
      ]).timeout(Duration(milliseconds: _core.tm('smpSnapshot')));
    } finally {
      if (identical(changed, _pendingHint)) _pendingHint = null;
    }
  }

  Duration get _networkDeadline =>
      Duration(milliseconds: min(1500, _core.tm('smpSnapshot')));

  // A stopped engine needs no offline hint. An active one must acknowledge it.
  // Android route events are independent of this maintenance timer.
  bool get _offlineIdle =>
      offline &&
      _starting == null &&
      (_client?.running != true || _reportedOffline);

  // Avoid periodic no-op polls during Tor startup backoff. A network
  // change resets the retry deadline and reschedules independently.
  static int torPollDelay(int retryAt, int elapsed, {bool starting = false}) =>
      max(starting ? 1000 : 2000, retryAt - elapsed);

  // Shorten only the first two local listener checks. Circuit validation,
  // bridge rotation and all subsequent backoff remain mandatory.
  bool get _fastBootstrap =>
      _tor && _torPort == null && !_core.state.settings.torBridges &&
      (!_background || _core.state.call != null);

  // Fallback only when the native activity stream is unavailable. A live
  // call or handshake needs low latency even with an empty text outbox.
  static int fallbackInterval(int base, int quiet, {required bool urgent}) {
    if (urgent || quiet < 6) return base;
    if (quiet < 8) return max(base, 400);
    return max(base, quiet < 16 ? 1000 : 1500);
  }

  Future<void> disable() {
    _intent++;
    return _disabling ??= _disable().whenComplete(() => _disabling = null);
  }

  Future<void> _disable() async {
    _lastSuccessfulPoll = null;
    _failedCommits = _commitAfter = 0;
    _volatileInbox.clear();
    if (!_autoConsent) clearPrivateRoutes();
    _core.rtc._cancel();
    _enabled = false;
    _invalidateRoute();
    _inboxTimer?.cancel();
    _inboxTimer = null;
    _timer?.cancel();
    _routeWake?.cancel();
    _routeWake = null;
    try {
      try {
        await _updatePaths(_profile, {DeliveryPath.simplex: false});
        await _core.db.del('kv', _setting);
      } catch (e) {
        // A failed delete need not imply a failed overwrite. Do not silently
        // re-enable a previous opt-in when storage still permits a write.
        try {
          await _core.db.put('kv', _setting, false);
        } catch (_) {
          await _core.db.put('kv', _offKey, true);
          if (!await _core.db.has('kv', _offKey)) {
            throw StateError('SimpleX disable not saved');
          }
        }
        rethrow;
      }
      for (final conn in _invites.keys.toList()) {
        await _discardInvite(conn);
      }
      await _dropReceipts();
      _stranded.clear();
      _askedReceipt.clear();
      _localChecks.clear();
      _capacityUntil.clear();
      _piggybackAfter.clear();
      _savedCursor.clear();
      _lateCursor.clear();
      _renewedAfter.clear();
      _retryReply.clear();
      _resetHealth();
      _ready.clear();
      _lastProbe.clear();
      _upgradePeers.clear();
      _probeDelay.clear();
      _readyReply.clear();
      _lastSync = _lastProbeScan = 0;
    } finally {
      _core.state.touch();
      await _boundedStop();
      if (_privateAllowed) {
        _watch();
        fire(sync());
        for (final id in _private.keys.toList()) {
          if (_configuredPrivate(id)) _core.resendFor(id);
        }
      }
    }
    if (_nostrConsent) return;
    for (final key in await _core.db.keysByPrefix('kv', _reservePrefix)) {
      await _core.db.del('kv', key);
    }
  }

  // Keep the original stop as an exclusive barrier, even after the UI
  // deadline. Privacy transitions still wait for a confirmed shutdown.
  Future<void> _boundedStop() async {
    await _stop().timeout(
      Duration(milliseconds: _core.tm('smpSnapshot')),
      onTimeout: () {
        diagLog('SimpleX shutdown pending');
      },
    );
  }

  Future<void> _stop() =>
      _stopping ??= _stopClient().whenComplete(() => _stopping = null);

  Future<void> _stopClient() async {
    try {
      await _shutdownClient();
    } finally {
      _bootstrap.invalidatePending();
      _cycle.invalidatePending();
      _bootstrap = TorBootstrap();
      _cycle = BridgeCycle();
      if (_requestedTor && (enabled || !_privateAllowed || !briarTor)) {
        await _core.torGateway!.stop();
        _requestedTor = false;
      }
    }
  }

  Future<void> _shutdownClient() async {
    _overlayRouting.invalidate();
    _closeOnion();
    final starting = _starting;
    if (starting != null) {
      try {
        await starting;
      } catch (e) {
        diagLog('SimpleX startup failed during shutdown: ${e.runtimeType}');
      } finally {
        _torPort = null;
      }
    }
    _torPort = null;
    _nextTorCheck = 0;
    _reported = -1;
    _reportedOffline = false;

    _deferredRebind = false;
    _rebindAfter = null;
    final receiver = _receiver;
    _receiver = null;
    _receiverGeneration++;
    _receiverRetryAt = _receiverFailures = 0;
    _notified = false;
    _drainFailures = _drainAfter = 0;
    await receiver?.cancel();
    final client = _client;
    if (client == null || (!client.running && !_overlayRouting.needsStop)) {
      _overlayRouting.stopped();
      return;
    }
    try {
      // A network hint must not prevent the actual stop. Keep the exclusive
      // barrier until stop itself confirms completion.
      await client.network('none', online: false).timeout(_networkDeadline);
    } on TimeoutException {
      diagLog('SimpleX offline hint timed out before stop');
    } finally {
      // Even if an overlay start returned an uncertain outcome, the
      // concrete SDK must acknowledge stop before the Tor reserve starts.
      await client.stop();
      _overlayRouting.stopped();
    }
  }

  Future<void> _close() async {
    _closed = true;
    _failedCommits = _commitAfter = 0;
    _volatileInbox.clear();
    _routeWake?.cancel();
    _routeWake = null;
    clearPrivateRoutes();
    _inboxTimer?.cancel();
    _timer?.cancel();
    try {
      await _boundedStop();
    } catch (e) {
      diagLog('SimpleX shutdown failed: ${e.runtimeType}');
    }
  }

  Future<void> _forget(String id) async {
    _onion?.forget(id);
    clearPrivateRoutes(id);
    await _forgetReserve(id);
    if (_core.contactOf(id)?.ik != null) {
      final slot = _contactSlot(id);
      if (Platform.isAndroid) await BriarWindow.forget(slot);
      await _core.db.del('kv', 'briar-chat-v1/$slot');
      await _core.db.del('kv', '$_onionPeers/$slot');
    }
    _resetHealth();
    _ready.remove(id);
    _volatileInbox.removeWhere((k, _) => k.$1 == id);
    _pendingInbox.removeWhere((k, _) => k.$1 == id);
    _stranded.removeWhere((k, _) => k.$1 == id);
    _askedReceipt.removeWhere((k, _) => k.$1 == id);
    _capacityUntil.remove(id);
    _piggybackAfter.remove(id);
    _savedCursor.remove(id);
    _lateCursor.remove(id);
    _renewedAfter.remove(id);
    await _dropReceipts(id);
    for (final entry in _invites.entries.toList()) {
      if (entry.value['peer'] == id) await _discardInvite(entry.key);
    }
    _localChecks.removeWhere((k, _) => k.$1 == id);
    _liveSlots.remove(id);
    _proof209.remove(id);
    _probeTimes.remove(id);
    _checking209.remove(id);
    _answerAfter209.remove(id);
    _repairAfter209.remove(id);
    _upgradePeers.remove(id);
    _retryReply.remove(_slots[id]);
    _missingRoute.remove(id);
    _lastBootstrap.remove(id);
    _recoverable.remove(id);
    _savedRoutes.remove(id);
    _nextIndexRead.remove(id);
    _pairProofDue.remove(id);
    _slots.remove(id);
    _spares.remove(id);
    _lanes.remove(id);
    _nextSpare.remove(id);
    _primaryHosts.remove(id);
    _preferred.remove(id);
    if (supported) {
      for (final k in await _core.db.keysByPrefix('kv', _key(id))) {
        await _core.db.del('kv', k);
      }
    }
    _loaded.remove(id);
    _lastProbe.remove(id);
    _probeDelay.remove(id);
    _readyReply.remove(id);
    if (enabled && !_all && _exceptions.contains(id)) {
      final next = {..._exceptions}..remove(id);
      if (next.isEmpty) {
        await disable();
      } else {
        await _saveSelection(false, next);
      }
    }
    if (supported) await _core.db.del('kv', _key(id));
  }

  // The Android default may change directly from Wi-Fi to cellular without
  // an intermediate offline callback. A stored contact is not a live socket.
  bool _refreshTransfers = true;

  void _network() {
    if (offline && !_closed) _core.xftp._parkOffline();
    _refreshTransfers = true;
    _calm = 0;
    _loaded.removeAll(_missingRoute);
    _primaryHosts.clear();
    _preferred.clear();
    _missingRoute.clear();
    _lastProbeScan = 0;
    _lastInbox = 0;
    _notified = true;
    _syncError = 'none';
    _syncStage = offline ? 'offline' : 'handover';
    _probeDelay.clear();
    _quietPolls = _extraPages = _idleSweeps = 0;
    if (!offline) {
      // Recheck local contact indexes and deferred disk work after a long
      // outage. Keep the global reconnect and upload budgets intact.
      _nextContactSnapshot = 0;
      _resumeInbox();
    }
    _routeStarted = offline ? null : _retryClock.elapsedMilliseconds;
    _handoverUntil = (_routeStarted ?? -6000) + 6000;
    if ((!enabled && !_autoConsent) || _closed) return;
    _onion?.networkChanged();
    for (final window in _briarWindows.values) {
      window.networkChanged();
    }
    _nextTorCheck = 0;
    _resetHealth(keepOffers: true);
    for (final binding in _private.values) {
      binding.link.wakeNostr(recovery: true);
    }
    _invalidateRoute();
    _syncFailures = _retryAt = 0;
    for (final m in _core.state.outbox.values) {
      for (final id in (m.undelivered ?? const []).whereType<String>()) {
        final item = _value(m, 'smpItems', id);
        if (item != null) _trackUpload(id, m, item);
      }
    }
    // A real handover can shorten a long backoff. Several consecutive
    // Android network callbacks must not immediately resend the same proof.
    // The peer retries a failed confirmation after 5 s. Preserve the
    // initial 10 s wait and accelerate only subsequent long backoffs.
    final resumeBy = now() + 3000;
    _retryJoin.updateAll((conn, next) =>
        (_joinDelay[conn] ?? 0) > 30000 ? min(next, resumeBy) : next);
    // Give the first usable handover an immediate chance, then retain
    // per-receipt backoff while Android reports a burst of new routes.
    final clock = _retryClock.elapsedMilliseconds;
    if (!offline && _receipts.isNotEmpty && clock >= _nextReceiptWake) {
      _nextReceiptWake = clock + 5000;
      for (final r in _receipts.values) {
        if (!r.working) r.next = 0;
      }
    }
    // A validated new route can recover a lost confirmation. Keep the
    // attempt budget intact even during a burst of connectivity callbacks.
    if (!offline && _askedReceipt.isNotEmpty && clock >= _nextHandoverProbe) {
      _nextHandoverProbe = clock + 5000;
      final delay = _background && _lowPower ? 1500 : 500;
      final resumeChecks = now() + min<int>(delay, _core.tm('smpReceiptCheck'));
      _askedReceipt.updateAll((_, r) => r.tries >= 5 ? r :
          (tries: r.tries, proof: r.proof, next: min(r.next, resumeChecks)));
    }
    _latency.clear();
    _samples.clear();
    _scheduleMaintenance();
    _lastSync = 0;
    _core.state.touch();
    _routeWake?.cancel();
    _routeWake = null;
    // Accelerate one close pair of callbacks for a pending delivery. A
    // flapping default network must not sustain a faster background scan.
    final accelerate = _background && !offline && _core.state.call == null &&
        clock - _lastRouteWake < 1000 && clock >= _fastRouteAfter &&
        (_receipts.isNotEmpty || _hasWork);
    final wakeWindow = accelerate ? 350 : 1000;
    if (accelerate) _fastRouteAfter = clock + 8000;
    if (!_maintain) {
      fire(_stop());
    } else if (_background &&
        !offline &&
        _core.state.call == null &&
        clock - _lastRouteWake < wakeWindow) {
      // The old epoch is already invalid. Bound reads during a callback storm,
      // but never postpone the final route past the end of this window.
      _routeWake = Timer(
        Duration(milliseconds: wakeWindow - (clock - _lastRouteWake)),
        () {
          _routeWake = null;
          if (_closed || !_maintain) return;
          _lastRouteWake = _retryClock.elapsedMilliseconds;
          fire(sync());
        },
      );
    } else {
      if (!offline && _background) _lastRouteWake = clock;
      fire(sync());
    }
  }

  void reconnect() {
    if (!_maintain) return;
    _lastProbe.clear();
    _probeDelay.clear();
    _readyReply.clear();
    _rebindAfter = null;
    _network();
  }

  bool _checkingPrivateTor = false;
  int _privateCheckAfter = 0;
  Future<void> _standaloneTor() async {
    if (_checkingPrivateTor ||
        _stopping != null ||
        _retryClock.elapsedMilliseconds < _privateCheckAfter) {
      return;
    }
    _checkingPrivateTor = true;
    final epoch = _epoch;
    bool valid() => epoch == _epoch && _privateAllowed && briarTor && !offline;
    try {
      final port = await _checkTor();
      if (port == null || !valid()) return;
      if (!enabled) {
        _torPort = port;
        _reported = epoch;
        _syncFailures = _retryAt = 0;
      }
      fire(_syncBriar());
      _core.state.touch();
    } on Exception {
      if (valid()) {
        if (!enabled) _torPort = null;
        _privateCheckAfter = _retryClock.elapsedMilliseconds + 10000;
      }
    } finally {
      _checkingPrivateTor = false;
    }
  }

  Future<void> sync() async {
    if (!_polling && !_core._suspendTraffic) {
      _drainingTorUploads = !_core.state.settings.maximum && _mustDrainTor();
    }
    _resumeInbox();
    if (!_maintain || _offlineIdle) return;
    if (!offline && _reportedOffline) _notified = true;
    if (_routeWake != null && _background && _core.state.call == null) {
      return;
    }
    _reviewHedges();
    if (_core.legacyRouteAdapters) _readPrivate();
    // Background sweeps may be 8 s apart. At 16 s the previous Tor
    // observation expires. Recheck before tick() interprets the stale
    // snapshot as a lost connection and closes a healthy Bramble stream.
    if (_core.legacyRouteAdapters) fire(_warmBriar());
    var pendingBriar =
        _tor &&
        !offline &&
        (!torReady ||
            (!enabled && _retryClock.elapsedMilliseconds >= _nextTorCheck));
    if (!pendingBriar && (briarTor || _briarWindows.isNotEmpty)) {
      fire(_syncBriar());
    }
    if (!_allowed) {
      if (pendingBriar && _autoConsent) await _standaloneTor();
      return;
    }
    if (_polling || _checkingPrivateTor) return;
    if (_retryClock.elapsedMilliseconds < _retryAt) {
      if (_privateAllowed && _tor && !privateTorReady) {
        await _standaloneTor();
      }
      return;
    }
    _polling = true;
    var morePages = false;
    final epoch = _epoch;
    bool current() => _allowed && epoch == _epoch;
    try {
      await _stopping?.timeout(Duration(milliseconds: _core.tm('smpSnapshot')));
      if (!current()) return;
      int? port;
      if (_tor) {
        try {
          _syncStage = 'tor';
          port = await _checkTor();
        } catch (_) {
          if (current() && _client?.running == true) await _shutdownClient();
          rethrow;
        }
        if (!current()) return;
        if (port == null) throw StateError('Tor required');
      }
      _syncStage = 'open';
      final engine = await _engine();
      if (!current()) return;
      // Re-read SOCKS, DNS and fallback policy on handover and periodically
      // during normal work. Do not schedule an extra background wakeup.
      if (engine.running && engine.operatorTerms != null && !offline &&
          port != null && _torPort == port && _starting == null &&
          engine.configuredProxyTransport == PrivateTransport.tor &&
          (_reported != epoch || _reportedOffline ||
              _retryClock.elapsedMilliseconds >= _nextTorAudit)) {
        _syncStage = 'proxy';
        await engine.auditPublicTor(port, _networkDeadline);
        if (!current()) return;
        _nextTorAudit = _retryClock.elapsedMilliseconds + 300000;
      }
      if (_overlayRouting.needsStop || (engine.running && _torPort != port)) {
        await _shutdownClient();
        if (!current()) return;
        // Shutdown invalidates the previous listener check. Reconfirm the
        // new endpoint before using it, even on a same-network rebind.
        if (_tor) {
          port = await _checkTor();
          if (!current()) return;
        }
      }
      if (pendingBriar && privateTorReady) {
        pendingBriar = false;
        fire(_syncBriar());
      }
      final wasRunning = engine.running;
      if (!engine.running || _starting != null) {
        // Release the poller on timeout, but keep ownership of the native
        // start until it settles. Never open the same database twice.
        final start = _starting ??= _prepareAndStart(
          engine,
          port,
          current,
        ).whenComplete(() => _starting = null);
        await start.timeout(Duration(milliseconds: _core.tm('smpSnapshot')));
        if (!current() || !engine.running) return;
        _nextTorAudit = _retryClock.elapsedMilliseconds + 300000;
        _lastSync = 0;
      }
      if (!current()) return;
      // A /reconnect tears down every SMP subscription. Repeating it on
      // every callback can keep native retries in exponential backoff. Always
      // report the new network, but coalesce forced resets and do one trailing
      // reset on the final route even when only the receiver has moved.
      final due = _retryClock.elapsedMilliseconds >= (_rebindAfter ?? 0);
      final rebound =
          _reported != epoch || (_deferredRebind && due && !offline);
      List<SxContact>? reboundPeers;
      if (rebound) {
        // Once the engine knows it is offline, changing between two
        // unusable networks adds no information. Always report recovery.
        if (!offline || !_reportedOffline || !wasRunning) {
          _reportedOffline = false;
          _syncStage = 'network';
          await _reportRoute(engine);
          if (!current()) return;
          _reportedOffline = offline;
        }
        _deferredRebind = wasRunning && !offline && !due;
        if (wasRunning && !offline && due) {
          _reported = -1;
          _syncStage = 'reconnect';
          await engine.reconnect().timeout(
            Duration(milliseconds: _core.tm('smpSnapshot')),
          );
          _lastReconnect = now();
          _rebinds++;
          _rebindAfter =
              _retryClock.elapsedMilliseconds + _core.tm('smpRebindGap');
        }
        if (!current()) return;
        // Android validation alone is insufficient. Re-read the engine's
        // live contact snapshot before permitting sends on any cached lane.
        if (!offline) {
          _syncStage = 'snapshot';
          reboundPeers = await _snapshot(engine);
          if (!current()) return;
          final active = {for (final p in reboundPeers) p.connection: p.id};
          for (final id in _ready.keys.toList()) {
            final paths = [
              for (final slot in [_slots[id], ...?_spares[id]?.values])
                if (active[slot] case final int lane) lane,
            ];
            if (paths.isEmpty || !_known(id)) {
              _ready.remove(id);
              _lanes.remove(id);
            } else {
              if (_ready[id] != paths.first) _primaryHosts.remove(id);
              _lanes[id] = paths;
              _ready[id] = paths.first;
            }
          }
        }
        _reported = epoch;
        if (!offline && reboundPeers != null) {
          // A new network can replace an apparently successful uplink.
          for (final id in _ready.keys) {
            _core._delivery.readTimers.remove(id)?.cancel();
            _core._delivery.readBackoff.remove(id);
            _core._wakeReads(id);
          }
          _core._delivery.readAttempts.updateAll((key, due) => 0);
        }
        _lastSync = 0;
        _core.state.touch();
      }
      // Resume only calls already waiting for a verified route. Host discovery
      // and the history backlog must not delay an accepted call.
      if (current() && torReady && _negotiating) _core.rtc._routeAvailable();
      // Keep any pending activity until a validated route can read the inbox.
      if (offline) return;
      if (_hosts == null && _retryClock.elapsedMilliseconds >= _hostsRetry) {
        try {
          _hosts = await engine.relayHosts().timeout(
            Duration(milliseconds: _core.tm('smpSnapshot')),
          );
        } catch (_) {
          // A configuration error cannot block an already paired contact.
          // A transient startup failure must not disable standby pairing
          // until the user restarts Messenger.
          _hostsRetry = _retryClock.elapsedMilliseconds + 60000;
        }
      }
      if (!current()) return;
      _syncStage = 'inbox';
      _listen(engine);
      final changed =
          (_receiver == null && await _drainActivity(engine)) || _notified;
      _notified = false;
      _idleSweeps =
          !_background ||
              changed ||
              _receiver == null ||
              _interactive ||
              offline ||
              failed ||
              !current()
          ? 0
          : min(8, _idleSweeps + 1);
      // Native events bypass the quiet foreground safety timer.
      _calm = changed || _background || _receiver == null || _interactive ||
          failed || _receipts.isNotEmpty || _hasWork ? 0 : min(8, _calm + 1);
      _quietPolls = changed || _receiver != null ? 0 : min(16, _quietPolls + 1);
      if (!current() || offline) return;
      final time = now();
      if (time < _lastSync || time < _lastReview || time < _lastInbox) {
        // Relative retry deadlines must not freeze when wall time rolls back.
        _lastReconnect = 0;
        _lastProbe.clear();
        _probeDelay.clear();
        _penaltyUntil.clear();
        _askedReceipt.updateAll(
          (_, r) => (
            tries: r.tries,
            proof: r.proof,
            next: min(r.next, time + _core.tm('smpReceiptCheck')),
          ),
        );
        _localChecks.updateAll(
          (_, r) => (
            tries: r.tries,
            next: min(r.next, time + 5000),
            requested: r.requested,
          ),
        );
        for (final r in _receipts.values) {
          r.next = min(r.next, time + 500);
          r.sent = min(r.sent, time);
        }
      }
      _flushReceipts();
      final sweep =
          _lastSync == 0 ||
          time < _lastSync ||
          time - _lastSync >= _core.tm('smpReview');
      // Notifications wake the inbox immediately. A slower timer still
      // checks health, discovers new contacts and repairs missed events.
      final probe =
          sweep || time < _lastProbeScan || time - _lastProbeScan >=
              (_invites.isNotEmpty || _retryReply.isNotEmpty ? 500 : 2000);
      final review =
          (time < _lastReview || time - _lastReview >= (_changingNetwork ? 500 : 1000)) && _hasWork;
      if (_core.state.outbox.isEmpty) {
        _stranded.clear();
        _lateCursor.clear();
        _askedReceipt.clear();
        _localChecks.clear();
      }
      if (review) {
        _lastReview = time;
        _stranded.removeWhere(
          (k, _) =>
              _core.state.outbox[k.$2]?.undelivered?.contains(k.$1) != true,
        );
        _localChecks.removeWhere(
          (k, _) =>
              _core.state.outbox[k.$2]?.undelivered?.contains(k.$1) != true,
        );
        _askedReceipt.removeWhere((k, check) {
          final row = _core.state.outbox[k.$2];
          if (row == null || row.undelivered?.contains(k.$1) != true) return true;
          final at = _value(row, 'smpAt', k.$1);
          // Keep the short-lived challenge of a user/peer-triggered check
          // past the original hour, without scheduling a background wake.
          if (_checking.contains(k)) return false;
          if (check.tries == _lateProbe) return time >= check.next;
          return at != null && time - at >= 3600000;
        });
        _capacityUntil.removeWhere((_, until) => until <= time || until > time + 16000);
      }
      // Poll the local encrypted inbox if a native activity signal was lost.
      // This is independent of route maintenance and sends no presence ping.
      // A receipt retry already wakes the engine. With a native activity
      // listener, coalesce redundant snapshots while waiting for its ACK.
      // Route changes and real incoming events still bypass this interval.
      final quietRetry = _background && _receiver != null && !changed &&
          _receipts.isNotEmpty && !_interactive && !_negotiating &&
          !_hasWork && !_changingNetwork;
      final checkInbox =
          time < _lastInbox || time - _lastInbox >= (quietRetry ? 10000 : _background ? 4000 :
              _negotiating ? 500 : _changingNetwork && _hasWork ? 1000 : 2000);
      if (!probe && !changed && !review && !checkInbox) return;
      if (probe) _lastProbeScan = time;
      final retryIndexes = probe && _hasWork ? <String>{
        for (final m in _core.state.outbox.values)
          if (_automatic(m)) ...?m.undelivered?.whereType<String>(),
      } : const <String>{};
      final indexClock = _retryClock.elapsedMilliseconds;
      for (final id
          in probe ? _core.state.contacts.keys.toList() : const <String>[]) {
        if (!_known(id) || !_allowed) continue;
        if (retryIndexes.contains(id) && indexClock >= (_nextIndexRead[id] ?? 0)) {
          _retryIndex(id);
        }
        if (!_loaded.contains(id)) {
          _nextIndexRead[id] = indexClock + 30000;
          final identity = _core.contactOf(id)?.ik;
          bool obsolete() => !_known(id) || _busy.contains(id) ||
              _loaded.contains(id) || identity != _core.contactOf(id)?.ik;
          final row = await _core.db.get('kv', _key(id));
          final spares = await _core.db.get('kv', '${_key(id)}/spares');
          if (!current()) return;
          if (obsolete()) continue;
          if (!_core.state.insecureStorage && (row == null ||
              (row is Map && row['conn'] is int && row['offer'] == null &&
                  row['replyPending'] != true && _verifiedForRepair(id)))) {
            Object? saved;
            try {
              saved = await _core.db.get('kv', _checkpoint(id));
            } catch (_) {
              // An unreadable optional index cannot block other contacts.
            }
            if (!current()) return;
            if (obsolete()) continue;
            if (saved is Map && (row == null ||
                (row is Map && row['conn'] != saved['conn']))) {
              _recoverable[id] = saved;
            } else {
              _recoverable.remove(id);
            }
          }
          if (!_known(id)) continue;
          if (spares is Map) {
            _spares[id] = {
              for (final e in spares.entries)
                if (e.key is String && e.value is int)
                  e.key as String: e.value as int,
            };
          }
          _loaded.add(id);
          if (row is Map && row['conn'] is int) {
            _slots[id] = row['conn'] as int;
          } else if (row == null && _recoverable.containsKey(id)) {
            _slots.remove(id);
          }
        }
        if (!_slots.containsKey(id) || _missingRoute.contains(id)) {
          if (!_recoverable.containsKey(id) || _missingRoute.contains(id)) _probeContact(id);
          _recoverNearby(id);
        }
      }
      if (!current() ||
          !(changed ||
              sweep ||
              review ||
              checkInbox ||
              (probe && (_invites.isNotEmpty || _retryReply.isNotEmpty)))) {
        return;
      }
      _lastInbox = time;
      if (sweep) _lastSync = time;
      final peers = reboundPeers ?? await _snapshot(engine);
      if (!current()) return;
      final links = {for (final p in peers) p.connection: p};
      if (_recoverable.isNotEmpty) {
        await _recoverRemote(links, current);
        if (!current()) return;
        // A dormant native checkpoint must not suppress a live, authorized
        // nearby exchange when there is no primary row at all.
        for (final id in _recoverable.keys.toList()) {
          if (!_slots.containsKey(id) && !_connections(id).any(links.containsKey)) {
            _probeContact(id);
          }
        }
      }
      _waitingOffers.removeWhere((k, _) => !links.containsKey(k));
      _laneRetry.removeWhere((k, _) => !links.containsKey(k));
      // Reconcile before processing a pending invitation. A handover clears
      // missing-route evidence. Waiting for the next sweep can consume the
      // only authenticated reply while the dead primary still looks valid.
      if (_invites.isNotEmpty) {
        for (final id in {..._slots.keys, ..._spares.keys}) {
          if (!_known(id)) continue;
          if (_connections(id).any(links.containsKey)) {
            _missingRoute.remove(id);
          } else {
            _missingRoute.add(id);
            _lanes.remove(id);
            _liveSlots.remove(id);
            if (_ready.remove(id) != null) _core.state.touch();
          }
        }
        await _processInvites(engine, links, current);
      }
      if (!current()) return;
      final reviews = <({String id, int contact, bool fresh})>[];
      // A restored phone may retain a working reserve without the main row.
      for (final id in {..._slots.keys, ..._spares.keys}) {
        final primary = _slots[id];
        final queued = _connections(id);
        final open = [
          for (final slot in queued)
            if (links[slot] != null) links[slot]!,
        ];
        if (open.isEmpty || !_known(id)) {
          _proof209.remove(id);
          _probeTimes.remove(id);
          _checking209.remove(id);
          _liveSlots.remove(id);
          if (_ready.remove(id) != null) _core.state.touch();
          _lanes.remove(id);
          if (_known(id) && current()) {
            _missingRoute.add(id);
            _probeContact(id);
            _recoverNearby(id);
          }
          continue;
        }
        _missingRoute.remove(id);
        _recoverable.remove(id);
        _probeDelay.remove(id);
        final previouslyFailed = contactFailed(id);
        final prior = _lanes[id];
        _liveSlots[id] = {for (final p in open) p.connection};
        final recovered = _spares[id]?[_repairLane];
        if (recovered != null && links.containsKey(recovered)) {
          final lane = links[recovered]!;
          open.remove(lane);
          open.insert(0, lane);
        }
        final fresh =
            _ready[id] != open.first.id || prior == null ||
            prior.length != open.length ||
            open.asMap().entries.any((e) => prior[e.key] != e.value.id);
        if (fresh && prior != null) {
          // A replacement may have the same number of lanes. Cached hosts
          // and previous health observations refer to the old connection.
          _primaryHosts.remove(id);
          _nextHealth = 0;
          _recentChecks[id] = _retryClock.elapsedMilliseconds + 30000;
        }
        _lanes[id] = [for (final p in open) p.id];
        _ready[id] = open.first.id;
        if (!current()) return;
        if (fresh || sweep) fire(_reserve(id, open.first.id));
        if (fresh) _flushReceipts();
        if (_pairProofDue[id] case final int slot) {
          final candidate = links[slot];
          if (candidate != null && queued.contains(slot) && available(id)) {
            _pairProofDue.remove(id);
            _proof209.remove(id);
            _probeTimes.remove(id);
            _checking209.remove(id);
            if (queuedFor(id) == 0) _checkNewLane(id, candidate.id);
          }
        }
        if ((fresh || changed || sweep) && available(id)) {
          _core._wakeReads(id);
          final peer = _core.contactOf(id);
          if (peer != null && peer.ik != null && _upgradePeers[id] == peer.ik &&
              _core._canUpgrade(peer)) {
            _upgradePeers.remove(id);
            fire(_core._upgrade(peer, 'hint', Uint8List(0)));
          }
        }
        if ((fresh || sweep) &&
            _core.unsends.any((u) => (u['to'] as List).contains(id))) {
          fire(_core.flushUnsends());
        }
        if (fresh) _core.state.touch();
        for (final peer in open) {
          if (!available(id)) break;
          if (!current()) return;
          final slot = peer.connection;
          final lastError = _laneRetry[slot];
          if (lastError != null &&
              lastError.next > _retryClock.elapsedMilliseconds &&
              (lastError.blockedAt == null ||
                  lastError.review > _retryClock.elapsedMilliseconds ||
                  (lastError.blockedAt == peer.latest && _inboxBlocked()))) {
            continue;
          }
          _laneRetry.remove(slot);
          var blocked = false;
          try {
            final key = slot == primary ? _key(id) : '${_key(id)}/$slot';
            final row = await _core.db.get('kv', key);
            // A lost primary can also occur while the engine is running.
            // Re-enter the normal guarded restore path on the next probe.
            if (row == null && slot == primary && current() &&
                _slots[id] == slot && !_busy.contains(id) && !_joining(id) &&
                _verifiedForRepair(id) && !_core.state.hidesChat(id)) {
              _slots.remove(id);
              _loaded.remove(id);
              _ready.remove(id);
              _lanes.remove(id);
              _liveSlots.remove(id);
              _lastSync = 0;
              _core.state.touch();
              break;
            }
            if (row is! Map || row['conn'] != slot) continue;
            final last = (row['cursor'] as int?) ?? 0;
            final expired = row['reply'] != null && row['until'] <= now();
            if (expired) _retryReply.remove(slot);
            final due =
                row['replyPending'] == true &&
                (_retryReply[slot] ?? 0) <= now();
            final caughtUp =
                row['latest'] == peer.latest &&
                last >= peer.latest &&
                row['offer'] == null;
            final unchanged = !fresh && caughtUp;
            if (caughtUp && !due && !expired && (fresh || sweep) && current() &&
                slot == primary && row['replyPending'] != true) {
              // Verification may have completed after the initial sync.
              await _saveRoute(id, peer, last);
            }
            if (unchanged && !due && !expired) continue;
            final page = unchanged
                ? (cursor: last, frames: const <String>[])
                : await engine
                      .packets(peer.id, last)
                      .timeout(Duration(milliseconds: _core.tm('smpHandoff')));
            if (!current() || !available(id)) break;
            void defer(Future<void> Function() present) {
              final batch = _waitingOffers.putIfAbsent(
                slot,
                () => (until: peer.latest, jobs: <Future<void> Function()>[]),
              );
              // Retain the newest offers when earlier calls filled the queue.
              if (batch.jobs.length == 8) batch.jobs.removeAt(0);
              batch.jobs.add(present);
              if (peer.latest > batch.until) {
                _waitingOffers[slot] = (until: peer.latest, jobs: batch.jobs);
              }
            }

            // Do not let ordinary short messages consume the signalling reserve
            // before reaching the newest frames. Bound both lookahead and RAM.
            final tail = <String>[];
            void consider(String packet) {
              if (packet.length > 2732 || packet.contains('.')) return;
              // Leave four of the sixteen compact slots for later signalling.
              if (tail.length == 12) tail.removeAt(0);
              tail.add(packet);
            }

            for (final packet in page.frames) {
              if (!current() || !available(id)) break;
              try {
                if (packet.startsWith('A1.') || packet.startsWith('A2.')) {
                  continue;
                }
                if (packet.startsWith('J1.') || packet.startsWith('J2.')) {
                  // A lost confirmation can be replayed only to the same
                  // authenticated peer for the original, identical request.
                  if (row['reply'] is String &&
                      row['requestHash'] == _hashJoin(packet) &&
                      (row['until'] as int) > now() &&
                      (row['confirmedAt'] ?? 0) + 5000 <= now()) {
                    row['replyPending'] = true;
                  }
                  continue;
                }
                if (blocked || _inboxBlocked()) {
                  blocked = true;
                  consider(packet);
                  continue;
                }
                SxFile? xfile;
                var payload = packet;
                if (packet.startsWith('X1.')) {
                  final parts = packet.split('.');
                  if (parts.length != 3) continue;
                  final item = int.tryParse(parts[1]);
                  if (item == null || item <= 0) continue;
                  xfile = await engine
                      .fileInfo(peer.id, item)
                      .timeout(Duration(milliseconds: _core.tm('smpHandoff')));
                  if (xfile == null ||
                      xfile.outgoing ||
                      xfile.caption != 'X1.${parts.last}') {
                    continue;
                  }
                  payload = parts.last;
                }
                await _core._relayInput(
                  id,
                  unb64(payload),
                  xfile: xfile,
                  () => available(id),
                  lane: peer.id,
                  deferOffer: defer,
                  onBlocked: () => blocked = true,
                );
              } on FormatException {
                continue;
              }
            }
            if (!current() || !available(id)) break;
            // A scan across skipped packets is not proof that an older
            // offer is still live. Only present offers from the contiguous
            // suffix until the regular inbox catches up to the gap.
            final suffixOffers = <Future<void> Function()>[];
            var tailBlocked = false;
            var scanned = page.cursor;
            if (blocked) {
              final clock = Stopwatch()..start();
              for (var n = 0; n < 8 && scanned < peer.latest; n++) {
                final left = _core.tm('smpHandoff') - clock.elapsedMilliseconds;
                if (left <= 0 || !current() || !available(id)) break;
                final next = await engine
                    .packets(peer.id, scanned)
                    .timeout(Duration(milliseconds: left));
                if (next.cursor <= scanned) break;
                scanned = next.cursor;
                for (final packet in next.frames) {
                  consider(packet);
                }
              }
              if (scanned >= peer.latest && current() && available(id)) {
                for (final packet in tail) {
                  try {
                    final bytes = unb64(packet);
                    if (bytes.length > 2048) continue;
                    await _core._relayInput(
                      id,
                      bytes,
                      () => current() && available(id),
                      lane: peer.id,
                      deferOffer: (present) {
                        suffixOffers.add(present);
                        defer(present);
                      },
                      onBlocked: () => tailBlocked = true,
                    );
                  } on FormatException {
                    continue;
                  }
                }
              }
            }
            final pendingOffers = _waitingOffers[slot];
            if (pendingOffers != null &&
                !tailBlocked &&
                scanned >= pendingOffers.until &&
                current() &&
                available(id)) {
              final ready = blocked
                  ? pendingOffers.jobs.where(suffixOffers.contains).toList()
                  : pendingOffers.jobs.toList();
              pendingOffers.jobs.removeWhere(ready.contains);
              if (pendingOffers.jobs.isEmpty) _waitingOffers.remove(slot);
              for (final present in ready) {
                _core.enqueue(present);
              }
              await _core.queue;
            }
            if (blocked) throw StateError('inbox busy');
            // A confirmation can fail before reaching SMP. Commit the pending
            // flag with the cursor, and retry even on a completely idle inbox.
            final pending = row['replyPending'] == true;
            if (pending &&
                !expired &&
                current() &&
                available(id) &&
                (_slots[id] == slot || _spares[id]?[_repairLane] == slot) &&
                (_retryReply[slot] ?? 0) <= now()) {
              await _sendConfirmation(engine, peer, row);
            }
            if (current() &&
                available(id) &&
                _slots[id] == primary &&
                (pending ||
                    expired ||
                    last != page.cursor ||
                    row['latest'] != peer.latest ||
                    row['offer'] != null)) {
              await _core.db.put('kv', key, {
                if (row['reply'] != null && (row['until'] as int) > now())
                  ...row,
                'conn': slot,
                if (row['created'] is int) 'created': row['created'],
                if (row['ticketHash'] is String) 'ticketHash': row['ticketHash'],
                'cursor': page.cursor,
                'latest': peer.latest,
              });
              if (current() && slot == primary && row['replyPending'] != true) {
                await _saveRoute(id, peer, page.cursor);
              }
              if (page.cursor > last && page.cursor < peer.latest) {
                morePages = true;
              }
            }
          } catch (error) {
            if (!current()) return;
            // Keep this lane's cursor. Neither a stale file nor an unavailable
            // primary queue may prevent other lanes or peers from receiving.
            _pageErrors++;
            final failures = min(6, (lastError?.failures ?? 0) + 1);
            final wait = 500 << failures;
            _laneRetry[slot] = (
              failures: failures,
              // A cancellation may arrive while the skipped data page is
              // backing off. Revisit new traffic at most once per second.
              blockedAt: blocked ? peer.latest : null,
              review: _retryClock.elapsedMilliseconds + 1000,
              next:
                  _retryClock.elapsedMilliseconds +
                  wait +
                  _jitter.nextInt(wait ~/ 4),
            );
            diagLog('simplex inbox read failed ${error.runtimeType}');
          }
        }
        if (previouslyFailed != contactFailed(id)) _core.state.touch();
        reviews.add((id: id, contact: open.first.id, fresh: fresh));
      }
      // Drain every inbox before querying uploads. Rotate both dimensions
      // when a slow native queue consumes the shared one-second budget.
      // Index the outbox once after draining inbound receipts. Messages can
      // still be removed or replaced while a different peer is being queried.
      final uploads = <String, List<Msg>>{};
      if (reviews.isNotEmpty) {
        for (final m in _core.state.outbox.values) {
          final times = m['smpAt'];
          if (m.unsent || times is! Map) continue;
          for (final id in times.keys.whereType<String>()) {
            (uploads[id] ??= <Msg>[]).add(m);
          }
        }
      }
      final deadline = _retryClock.elapsedMilliseconds + 1000;
      final start = reviews.indexWhere((r) => r.id == _lastQueryPeer) + 1;
      _lastQueryItem.removeWhere((peer, _) => !_slots.containsKey(peer));
      for (var i = 0; i < reviews.length; i++) {
        if (!current()) return;
        final r = reviews[(start + i) % reviews.length];
        final rows = uploads[r.id];
        final retry = rows != null && await _review(
          rows,
          r.id,
          r.contact,
          engine,
          time,
          sweep,
          deadline,
        );
        if (!current()) return;
        if (r.fresh || sweep || retry) _core.resendFor(r.id);
      }
      if (sweep || ((_hasWork || _receipts.isNotEmpty || _core.state.call != null) &&
          _retryClock.elapsedMilliseconds >= _nextHealth)) {
        await _health(engine, links, current);
      }
      if (!current()) return;
      _syncFailures = _retryAt = 0;
      _syncStage = 'ready';
      if (torReady && !offline && _laneRetry.isEmpty) {
        _lastSuccessfulPoll = _retryClock.elapsedMilliseconds;
        if (_routeStarted case final started?) {
          final elapsed = _retryClock.elapsedMilliseconds - started;
          lastRouteReadyMs = elapsed;
          _routeRecovery.observe(elapsed);
          _routeStarted = null;
        }
      }
      if (torReady && !offline && _negotiating) _core.rtc._routeAvailable();
      if (_refreshTransfers && torReady && !offline) {
        _refreshTransfers = false;
        _core.xftp._routeRestored();
      }
      _syncError = 'none';
      if (torReady && !offline && !_background) _core.xftp._tryRestart();
      if (failed != _laneRetry.isNotEmpty) {
        failed = _laneRetry.isNotEmpty;
        _core.state.touch();
      }
    } catch (error) {
      if (!current()) return;
      _syncError = error is TimeoutException ? 'timeout'
          : error is SxException && const {'consent','unsupportedBridge','sxBlocked','sxQuota','sxUnavailable'}.contains(error.code)
          ? error.code : _syncStage;
      final delay = _fastBootstrap && _syncFailures < 2
          ? 750 << _syncFailures
          : max(_tor ? 3000 : 0, 500 << min(_syncFailures, 6));
      if (_syncFailures < 6) _syncFailures++;
      _retryAt =
          _retryClock.elapsedMilliseconds + delay + _jitter.nextInt(delay ~/ 4);
      _lastSync = 0;
      if (!failed) {
        failed = true;
        _core.state.touch();
      }
    } finally {
      _polling = false;
      // A failed check still invalidates the session. A changed network
      // owns its own poll and must not inherit this result.
      if (pendingBriar && current()) fire(_syncBriar());
      _scheduleMaintenance();
      // Each pass processes every peer. Follow only committed, advancing
      // cursors. Limit a single wakeup to four pages before yielding to the
      // normal timer. Never turn a failed lane into a tight retry loop.
      final catchUp =
          current() &&
          morePages &&
          !offline &&
          _syncFailures == 0 &&
          _extraPages < 3;
      if (catchUp) {
        _extraPages++;
        _notified = true;
      } else if (morePages && current()) {
        _lastSync = 0;
      }
      if (_allowed &&
          (_epoch != epoch || catchUp || (!offline && _notified && !failed))) {
        fire(sync());
      }
    }
  }

  // A restored store-and-forward mailbox is not evidence that the peer
  // is online. Respect its retry deadline until an explicit repair.
  // The initial queue invitation may be exchanged with an authenticated
  // nearby contact. It must never use an Internet peer or public bus.
  bool _canSignal(String id) =>
      !_core.state.settings.maximum && !_core.state.settings.nearbyOff &&
      _core._localLink(id) != null && _core._direct(id);

  Set<int> _connections(String id) => {
    ?_slots[id],
    ...?_spares[id]?.values,
  };

  // Keep the delivery engine running so it can recover even when every
  // current lane for one contact reports an error.
  bool contactFailed(String id) {
    if (!_known(id) || offline) return false;
    if (_syncFailures > 0) return true;
    if (!paired(id)) return false;
    if (_suspended(id)) return true;
    final live = _liveSlots[id];
    return live != null && live.isNotEmpty && live.every(_laneRetry.containsKey);
  }

  // Only transient, per-contact evidence. Never persist nonces or export IDs.
  final _probeTimes = <String, (int, int)>{};
  int? probeMs(String id) {
    final sample = _probeTimes[id];
    if (sample == null || !confirmedRecently(id) ||
        _retryClock.elapsedMilliseconds - sample.$1 >= 120000) {
      return null;
    }
    return sample.$2;
  }

  final _proof209 = <String, (String, int)>{};
  final _checking209 = <String, (String, int, int, bool)>{};
  final _answerAfter209 = <String, int>{};
  final _repairAfter209 = <String, int>{};
  int _nextManual209 = 0;
  int _localRepairs209 = 0;

  bool _safe209(String id) =>
      !_closed && _allowed && !offline && _known(id) &&
      !_core.state.hidesChat(id) && !_core.state.insecureStorage &&
      !_core._suspendTraffic && !_core.state.lockedCall &&
      !unsupportedBridge && !blockedFor(id) && _syncError != 'consent';

  bool canDiagnose(String id) => _safe209(id) &&
      _core.state.call == null && !_core.groupCalls.busy;

  bool confirmedRecently(String id) {
    final proof = _proof209[id];
    return proof != null && _safe209(id) && available(id) &&
        proof.$1 == _core.contactOf(id)?.ik &&
        _retryClock.elapsedMilliseconds - proof.$2 < 120000;
  }

  void _confirm209(String id, {bool probe = false}) {
    if (!_safe209(id) || !available(id)) return;
    final fresh = confirmedRecently(id);
    _proof209[id] = (_core.contactOf(id)!.ik!, _retryClock.elapsedMilliseconds);
    // Delivery receipts prove availability, but only a matching challenge
    // completes the timed two-phone test.
    if (probe) _checking209.remove(id);
    if (!fresh || probe) _core.state.touch();
  }

  int queuedFor(String id) => _core.state.outbox.values.where((m) =>
      !m.unsent && m.undelivered?.contains(id) == true).length;

  String proofStatus(String id) {
    if (confirmedRecently(id)) return 'd209Confirmed';
    final check = _checking209[id];
    if (check == null) return 'd209Unknown';
    return _retryClock.elapsedMilliseconds < check.$2
        ? 'd209Waiting' : 'd209Silent';
  }

  String subscriptionStatus(String id) => _suspended(id)
      ? 'd209Suspended' : hasSubscription(id) ? 'connected' : 'smpUnknown208';

  Future<Map<String, bool>> androidHealth() async {
    final platform = _core.mesh;
    if (platform is MeshBridge) {
      try {
        return await platform.deliveryHealth().timeout(const Duration(seconds: 2));
      } catch (_) {
        // Absence of an OS report is not evidence that background work is allowed.
      }
    }
    return const {};
  }

  // This is invoked only by the explicit button. Opening the monitor never
  // sends presence traffic. Reuse normal Tor, queue and consent checks.
  Future<String> diagnoseAndRepair(String id) async {
    if (!canDiagnose(id)) return 'd209Blocked';
    final clock = _retryClock.elapsedMilliseconds;
    final check = _checking209[id];
    if (check != null && clock < check.$2 && !check.$4) return 'd209Waiting';
    if (clock < _nextManual209) return 'd209Cooldown';
    _nextManual209 = clock + 10000;
    final peer = _core.contactOf(id);
    final identity = peer?.ik;
    final profile = _core.state.settings.profile;
    bool valid() => canDiagnose(id) && identical(peer, _core.contactOf(id)) &&
        identity == peer?.ik && profile == _core.state.settings.profile;
    _retryIndex(id);
    _nextHealth = _lastSync = _lastInbox = 0;
    _recentChecks[id] = clock + 45000;
    if (!torReady || contactFailed(id)) {
      if (clock >= (_rebindAfter ?? 0)) reconnect();
    }
    final epoch = _epoch;
    bool live() => valid() && epoch == _epoch;
    try {
      // Join an automatic pairing probe first. The peer rate-limits answers
      // for four seconds. Only then fall back to the manual two-lane test.
      if (check != null && check.$4 && check.$3 == epoch) {
        while (live() && _checking209[id] == check &&
            _retryClock.elapsedMilliseconds < min(check.$2, clock + 4500)) {
          await Future<void>.delayed(const Duration(milliseconds: 100));
        }
        if (!live()) return 'd209Changed';
        if (probeMs(id) != null) return 'd209Confirmed';
      }
      await sync().timeout(const Duration(seconds: 8));
      // reconnect() can already own the single native poll. Wait for the
      // validated route without starting competing polls or bypassing backoff.
      while (live() && (_polling || !torReady) &&
          _retryClock.elapsedMilliseconds - clock < 10000) {
        await Future<void>.delayed(const Duration(milliseconds: 250));
      }
      if (!live()) return 'd209Changed';
      if (!available(id) || !torReady) {
        if (torReady && _needsSnapshot(id)) {
          await _refreshContactSnapshot(id, immediate: true);
          if (!live()) return 'd209Changed';
        }
        _probeContact(id);
        return monitorHint(id);
      }
      _core._wakeReads(id);
      if (!_verifiedForRepair(id)) return 'd209Verify';
      final nonce = hex(random(16));
      final start = _retryClock.elapsedMilliseconds;
      final request = (nonce, start + 24000, epoch, false);
      _checking209[id] = request;
      _proof209.remove(id);
      _probeTimes.remove(id);
      _core.state.touch();
      final paths = _routes(id).where(_healthy).take(2).toList();
      if (paths.isEmpty) paths.add(_ready[id]!);
      bool needed() => live() && _checking209[id] == request &&
          _retryClock.elapsedMilliseconds < request.$2 && _verifiedForRepair(id);
      // A local subscription cannot prove that the encrypted probe or its
      // reply arrived. Allow one retry on the same lane when no spare exists.
      // Keep the nonce, contact, network epoch and original 24 s deadline.
      for (var attempt = 0; attempt < 2 && needed(); attempt++) {
        final lane = paths[attempt % paths.length];
        final remaining = request.$2 - _retryClock.elapsedMilliseconds;
        if (remaining <= 0) break;
        try {
          await _post(id, {'t': 'smpCheck209', 'nonce': nonce, 'at': now()},
              lane: lane, needed: needed)
              .timeout(Duration(milliseconds: min(5000, remaining)));
        } catch (_) {
          if (!needed()) break;
          // A timeout may still result in a late native acknowledgement.
        }
        final until = attempt == 1
            ? request.$2 : start + (paths.length == 1 ? 10000 : 5000);
        while (needed() && _retryClock.elapsedMilliseconds < until) {
          await Future<void>.delayed(const Duration(milliseconds: 250));
        }
      }
      if (!live()) return 'd209Changed';
      if (probeMs(id) != null) return 'd209Confirmed';
      if (confirmedRecently(id)) {
        if (_checking209[id] == request) _checking209.remove(id);
        return 'd209Confirmed';
      }
      if (_checking209[id] == request) {
        _checking209[id] = (nonce, _retryClock.elapsedMilliseconds, epoch, false);
        _stalled209(id);
      }
      return 'd209Silent';
    } catch (_) {
      return 'diagUnavailable';
    }
  }

  // One bounded challenge for a newly negotiated verified lane. Queued
  // messages use their normal delivery receipts instead. Never ping on
  // ordinary app starts, network changes or opening the monitor.
  void _checkNewLane(String id, int lane) {
    if (!canDiagnose(id) || !_verifiedForRepair(id) || _background ||
        _core.state.settings.maximum || !_healthy(lane)) {
      return;
    }
    final peer = _core.contactOf(id);
    final epoch = _epoch;
    final nonce = hex(random(16));
    final request = (nonce, _retryClock.elapsedMilliseconds + 24000, epoch, true);
    _checking209[id] = request;
    fire(_post(id, {'t': 'smpCheck209', 'nonce': nonce, 'at': now()},
        lane: lane, needed: () => epoch == _epoch && _checking209[id] == request &&
            identical(peer, _core.contactOf(id)) && _verifiedForRepair(id) &&
            canDiagnose(id) && !_background && !_core.state.settings.maximum &&
            _retryClock.elapsedMilliseconds < request.$2));
  }

  void _diagnosticFrame(String id, Map body, int lane) {
    if (!_safe209(id) || !_verifiedForRepair(id) || !available(id) ||
        _lanes[id]?.contains(lane) != true) {
      return;
    }
    final nonce = body['nonce'];
    if (nonce is! String || !RegExp(r'^[0-9a-f]{32}$').hasMatch(nonce)) return;
    final clock = _retryClock.elapsedMilliseconds;
    if (body['t'] == 'smpProof209') {
      final check = _checking209[id];
      if (check == null || check.$1 != nonce || check.$3 != _epoch ||
          clock >= check.$2) {
        return;
      }
      _preferred[id] = lane;
      _penaltyUntil.remove(lane);
      _probeTimes[id] = (clock, clock + 24000 - check.$2);
      _confirm209(id, probe: true);
      return;
    }
    final at = body['at'];
    if (at is! int || (now() - at).abs() > 90000 ||
        clock < (_answerAfter209[id] ?? 0)) {
      return;
    }
    _answerAfter209[id] = clock + 4000;
    final epoch = _epoch;
    final peer = _core.contactOf(id);
    fire(_post(id, {'t': 'smpProof209', 'nonce': nonce}, lane: lane,
        needed: () => epoch == _epoch && identical(peer, _core.contactOf(id)) &&
            _safe209(id) && _verifiedForRepair(id)));
  }

  // Silence may mean the other phone is asleep. Check subscriptions and
  // negotiate a parallel lane only with an authenticated, reachable neighbor.
  void _stalled209(String id) {
    final clock = _retryClock.elapsedMilliseconds;
    if (!_safe209(id) || !torReady || !paired(id) || _joining(id) ||
        _busy.contains(id) || clock < (_repairAfter209[id] ?? 0)) {
      return;
    }
    _repairAfter209[id] = clock + 120000;
    _recentChecks[id] = clock + 45000;
    _nextHealth = _lastSync = 0;
    if (!confirmedRecently(id) && canRefreshNearby(id) && _canSignal(id)) {
      _localRepairs209++;
      fire(_control(id, _routeRequest(id)));
    }
    fire(sync());
  }

  bool hasSubscription(String id) =>
      recentlyChecked(id, DeliveryPath.simplex);
  bool blockedFor(String id) => (_quotaUntil[id] ?? 0) > now();
  bool contactReady(String id) =>
      available(id) && !contactFailed(id) && (_quotaUntil[id] ?? 0) <= now();

  // Read only. An established Tor proxy and a Signal session do not
  // establish a usable SMP mailbox for this contact.
  String pendingReason(String id, Msg m) {
    if (m.attachmentMissing) return 'file213';
    if (m.retryPaused || m['manualRetryOnly'] == true) return 'paused213';
    if (offline || _core.internet.radioOnly) return 'rtcOffline';
    if (_core._heldForTor(m)) return 'torPending';
    final route = monitorRoute(id);
    if (route != 'connected' && route != 'smpUnknown208') return route;
    final items = _value(m, 'smpItems', id);
    if ((_capacityUntil[id] ?? 0) > now()) return 'smpCapacity229';
    if (items == null) return 'queued213';
    if (items > 0) return 'upload213';
    final at = _value(m, 'smpAt', id);
    if (at != null && now() - at >= 3600000) return 'lateProof230';
    if ((_askedReceipt[(id, m.id)]?.tries ?? 0) >= 5) return 'smpProofWait229';
    return 'receipt213';
  }

  String monitorRoute(String id) {
    if (!enabled || !selected(id)) return 'monitorOff';
    if (offline || _core.internet.radioOnly) return 'rtcOffline';
    if (!_known(id)) return 'trust212';
    if (_joining(id)) return 'join212';
    if (blockedFor(id)) return 'quota212';
    if (_suspended(id)) return 'd209Suspended';
    if (contactFailed(id)) return 'net_retry';
    if (!torReady || !_loaded.contains(id) || _busy.contains(id)) return 'routeWaiting';
    if (!paired(id)) return canBootstrap(id) ? 'routeWaiting' : 'pair212';
    if (!available(id)) return 'routeWaiting';
    return hasSubscription(id) ? 'connected' : 'smpUnknown208';
  }

  String routeDetail(String id) {
    if (monitorRoute(id) != 'pair212') return monitorHint(id);
    if (_recoverable.containsKey(id)) return 'checkpoint214';
    if (_missingRoute.contains(id)) return 'stale214';
    return 'absent214';
  }

  String monitorHint(String id) {
    final route = monitorRoute(id);
    if (route == 'pair212') {
      return _core.state.settings.maximum || _core.state.settings.nearbyOff
          ? 'remote212' : 'pairHelp212';
    }
    if (route == 'trust212') return 'trustHelp212';
    if (route == 'connected' || route == 'smpUnknown208') {
      return confirmedRecently(id) ? 'd209Confirmed' : 'proof214';
    }
    if (route == 'd209Suspended') return route;
    return contactStatus(id);
  }

  int _selfTestAfter = 0;
  Future<String> checkTransport() async {
    if (!_allowed || offline || _core._suspendTraffic || _core.state.lockedCall ||
        _core.state.insecureStorage || _core.state.call != null || _core.groupCalls.busy) {
      return 'skipped';
    }
    final clock = _retryClock.elapsedMilliseconds;
    if (_polling || clock < _selfTestAfter) return 'busy';
    _selfTestAfter = clock + 15000;
    final epoch = _epoch;
    _lastSync = _lastInbox = _nextHealth = 0;
    _notified = true;
    try {
      await sync().timeout(const Duration(seconds: 10));
      if (!_allowed || epoch != _epoch || offline) return 'changed';
      if (_syncFailures > 0 || !torReady || _reported != epoch ||
          _client?.running != true || _lastSync == 0) {
        return 'pending';
      }
      return 'checked';
    } catch (_) {
      return 'failed';
    }
  }

  String contactStatus(String id) {
    if (!enabled) return 'smpDisabledHint';
    if (!selected(id)) return 'smpExcludedHint';
    if (!_known(id)) return 'smpGuide';
    if (offline || _core.internet.radioOnly) return 'rtcOffline';
    if (unsupportedBridge) return 'smpBridge208';
    if (_syncError == 'consent') return 'smpTerms208';
    if (_joining(id)) return 'smpJoining208';
    if (!privateTorReady) return 'smpTorWait';
    if ((_quotaUntil[id] ?? 0) > now()) return 'smpBlocked208';
    if (contactFailed(id)) return 'net_retry';
    if (!torReady) return 'net_switching';
    if (available(id)) return 'mobileReady';
    if (!_loaded.contains(id) || paired(id) || canBootstrap(id) || _busy.contains(id)) {
      return 'rtcPairing';
    }
    if (_core.state.settings.maximum) return 'smpPrivateHint';
    if (_missingRoute.contains(id)) return 'smpLostHint';
    return 'rtcInvite';
  }

  bool canBootstrap(String id) =>
      _allowed && !offline && _known(id) && (!_tor || torReady) &&
      (_canSignal(id) || _joining(id));

  bool _verifiedForRepair(String id) =>
      _core.contactOf(id)?.identityVerified == true && _known(id) &&
      !_core.state.insecureStorage && !_core._suspendTraffic &&
      (!_tor || torReady);

  Map<String, Object?> _routeRequest(String id) => {
    't': 'smpRoute',
    'v': 1,
    if (_verifiedForRepair(id)) 'recover': true,
    if (_core.me.id.compareTo(id) < 0) 'ready': true,
  };

  // A freshly authenticated neighbor can arrive between two SMP sweeps.
  // All wakeups share a per-peer deadline, including explicit call recovery.
  void _probeContact(String id) {
    if (!_allowed || offline || !_known(id) || paired(id) ||
        _core._suspendTraffic || _core.state.insecureStorage || !torReady ||
        !_loaded.contains(id) || ((_slots.containsKey(id) || _spares[id]?.isNotEmpty == true) && !_missingRoute.contains(id)) ||
        _joining(id) || _busy.contains(id) || !_canSignal(id)) {
      return;
    }
    final time = _retryClock.elapsedMilliseconds;
    final last = _lastProbe[id];
    // A lost first request must not outlast the call setup window.
    final dialing = (_negotiating && _core.state.call?.peer == id) ||
        (_callPreview == id && time < _previewUntil && !_background);
    final delay = min(_probeDelay[id] ?? 1500, dialing ? 3000 : 30000);
    if (last != null && time >= last && time - last < delay) return;
    _probeDelay[id] = last == null ? 1500 : min(30000, delay * 2);
    _lastProbe[id] = time;
    fire(_control(id, _routeRequest(id)));
  }

  final _lastBootstrap = <String, int>{};
  String? _callPreview;
  int _previewUntil = 0, _nextCallPoll = 0;

  bool canRefreshNearby(String id) =>
      !_core.state.settings.maximum && !_core.state.settings.nearbyOff && _verifiedForRepair(id) &&
      _allowed && !offline;

  // One OS snapshot per device, not one scan per contact. A snapshot only
  // restores discovery events. Identity and route negotiation still use the
  // authenticated contact protocol, never the address of a discovered node.
  int _nextContactSnapshot = 0;
  bool _readingContacts = false;

  bool _needsSnapshot(String id) =>
      (!_background || _core.state.settings.backgroundRelay) &&
      !_core.state.lockedCall &&
      (!_core.state.settings.hidden ||
          _core.helloCards.values.any((card) => card['id'] == id)) &&
      canRefreshNearby(id) && !paired(id) && !_joining(id) &&
      (!_slots.containsKey(id) || _missingRoute.contains(id)) &&
      !_canSignal(id) && !_core.state.hidesChat(id);

  void _recoverNearby(String id) {
    if (_readingContacts || _retryClock.elapsedMilliseconds < _nextContactSnapshot ||
        !_needsSnapshot(id)) {
      return;
    }
    fire(_refreshContactSnapshot(id));
  }

  Future<void> _refreshContactSnapshot(String id, {bool immediate = false}) async {
    final time = _retryClock.elapsedMilliseconds;
    if (_readingContacts || (!immediate && time < _nextContactSnapshot) ||
        !_needsSnapshot(id)) {
      return;
    }
    _readingContacts = true;
    _nextContactSnapshot = time + (_background ? 90000 : 30000);
    final epoch = _epoch;
    final contact = _core.contactOf(id);
    final identity = contact?.ik;
    try {
      final links = await _core.mesh.getNeighbors().timeout(
        const Duration(milliseconds: 900),
      );
      final knownNodes = <String, String>{};
      if (_background) {
        for (final peer in _core.state.contacts.keys) {
          if (!_needsSnapshot(peer)) continue;
          final node = _core.nodeOf(peer);
          if (node != null) knownNodes[node] = peer;
        }
      }
      for (final n in links) {
        if (epoch != _epoch || !identical(contact, _core.contactOf(id)) ||
            identity != contact?.ik || (!_background && !_needsSnapshot(id))) {
          return;
        }
        final node = n['node'];
        if (node is! String || node.isEmpty || n['up'] == false ||
            n['medium'] == 'lora' || n['bridge'] == true ||
            _core.bridges.contains(node) || _core.byed.contains(node)) {
          continue;
        }
        final cached = _core.helloCards[node]?['id'];
        final target = _background ? (cached ?? knownNodes[node]) : id;
        if (target is! String || !_needsSnapshot(target)) continue;
        if (_core.state.settings.hidden && cached != target) {
          continue;
        }
        final known = _core.state.neighbors.where((item) => item.node == node).firstOrNull;
        if (known == null) {
          _core.onNeighbor({...n, 'up': true});
        } else if (known['card'] == null && !known.bridge &&
            known.medium != 'lora' && now() - (_core.askedAt[node] ?? 0) > 5000) {
          _core.sendHello(node, true);
        }
      }
    } catch (_) {
      // Local discovery is optional. Do not interrupt the Tor inbox.
    } finally {
      _readingContacts = false;
    }
  }

  Future<void> prepareCallRoute(String id, {bool tapped = false}) async {
    if (!_allowed || !_known(id) || _core._suspendTraffic) return;
    if (available(id) && !contactFailed(id)) return;
    final time = _retryClock.elapsedMilliseconds;
    if (!tapped && time - (_lastBootstrap[id] ?? -30000) < 30000) return;
    _lastBootstrap[id] = time;
    if (_core.rtc._privateSignal(id)) {
      _callPreview = id;
      _previewUntil = time + 20000;
      _nextCallPoll = 0;
    }
    final epoch = _epoch;
    final contact = _core.contactOf(id);
    final identity = contact?.ik;
    bool valid() => epoch == _epoch && _allowed && _known(id) &&
        !_core._suspendTraffic && identical(contact, _core.contactOf(id)) &&
        identity == contact?.ik && !_core.state.lockedCall;
    if (!valid()) return;
    await _refreshContactSnapshot(id, immediate: tapped);
    if (valid() && (!available(id) || contactFailed(id))) repair(id);
  }

  void _retryIndex(String id) {
    if (!paired(id) && _safe209(id) && _verifiedForRepair(id) &&
        !_joining(id) && !_busy.contains(id) && !_provisioning.contains(id)) {
      _loaded.remove(id);
      _lastProbeScan = 0;
    }
  }

  void repair(String id) {
    if (!_allowed || !_known(id)) return;
    if (_retryClock.elapsedMilliseconds >= (_nextIndexRead[id] ?? 0)) {
      _retryIndex(id);
    }
    _lastProbe.remove(id);
    _probeDelay.remove(id);
    _readyReply.remove(id);
    _lastSync = _lastProbeScan = 0;
    _core._wakeReads(id);
    _probeContact(id);
    if ((failed || offline || (_tor && !torReady) || _suspended(id)) &&
        !_polling && !_deferredRebind && !offline &&
        _retryClock.elapsedMilliseconds >= (_rebindAfter ?? 0)) {
      reconnect();
    } else {
      fire(sync());
    }
  }

  Future<void> _control(String id, Map<String, Object?> msg) async {
    if (!_allowed || offline || !_known(id)) return;
    final peer = _core.contactOf(id)!;
    final epoch = _epoch;
    bool current() => epoch == _epoch && _allowed && _known(id) &&
        identical(peer, _core.contactOf(id)) && (!_tor || torReady) &&
        (!paired(id) || (msg['recover'] == true && _verifiedForRepair(id)));
    if (!current()) return;
    final link = _core._localLink(id);
    if (link != null && _canSignal(id)) {
      final packet = await _core.buildPacket(peer, msg, true);
      if (!current() || !_canSignal(id) ||
          _core._localLink(id)?.node != link.node) {
        return;
      }
      await _core.transmit(packet, 5000, link.node);
    }
  }

  // A verified peer can lose its half of a channel after a restore.
  // Keep the original cursor and all working lanes. Only the authenticated
  // Signal control exchange can provision this bounded replacement lane.
  Future<void> _repairPair(String id, Map msg, SimplexChat engine,
      bool Function() current) async {
    bool active() => current() && _verifiedForRepair(id) &&
        identical(engine, _client) && engine.running;
    final owner = _core.me.id.compareTo(id) < 0;
    if (!active()) return;
    if (!owner && msg['ready'] == true) {
      if (_retryClock.elapsedMilliseconds - (_readyReply[id] ?? -1001) > 1000) {
        _readyReply[id] = _retryClock.elapsedMilliseconds;
        await _control(id, _routeRequest(id));
      }
      return;
    }
    if (owner && (msg['ready'] == true || msg.containsKey('offer'))) return;
    final link = msg['offer'];
    if (!owner && (link is! String || !SimplexChat.validLink(link))) return;
    final key = _key(id);
    final old = _spares[id]?[_repairLane];
    final row = old == null ? null : await _core.db.get('kv', '$key/$old');
    if (!active()) return;
    if (row is Map && row['created'] is int) {
      final age = now() - (row['created'] as int);
      if (age >= 0 && age < 120000) {
        if (owner && row['pendingLink'] is String) {
          await _control(id, {'t': 'smpRoute', 'v': 1,
            'recover': true, 'offer': row['pendingLink']});
        }
        return;
      }
    }
    final pending = owner ? await engine.invite() : null;
    final slot = pending?.connection ?? await engine.join(link as String);
    if (!active() || slot == _slots[id] ||
        (_spares[id]?.containsValue(slot) ?? false)) {
      return;
    }
    await _core.db.put('kv', '$key/$slot', {
      'conn': slot, 'created': now(), if (pending != null) 'pendingLink': pending.link,
    });
    if (!active()) return;
    final lanes = {...?_spares[id], _repairLane: slot};
    await _core.db.put('kv', '$key/spares', lanes);
    if (!active()) return;
    _spares[id] = lanes;
    if (_missingRoute.contains(id)) _pairProofDue[id] = slot;
    _resumeReceiptChecks(id);
    _lastSync = 0;
    if (pending != null) {
      await _control(id, {'t': 'smpRoute', 'v': 1,
        'recover': true, 'offer': pending.link});
    }
  }

  Future<void> _pair(String id, Map msg) async {
    final recover = msg['recover'] == true && _verifiedForRepair(id);
    // Initial nearby setup must not create presence traffic. For a first
    // pairing rely on delivery evidence or a manual reciprocal check.
    final restoring = recover && _recoverable.containsKey(id);
    if (!_allowed ||
        offline ||
        !_known(id) ||
        msg['v'] != 1 ||
        (paired(id) && !recover) ||
        _joining(id) ||
        !_busy.add(id)) {
      return;
    }
    final peer = _core.contactOf(id);
    final epoch = _epoch;
    bool active() =>
        _allowed && epoch == _epoch && (!paired(id) || recover) &&
        (!_tor || torReady) &&
        identical(peer, _core.contactOf(id)) && _known(id);
    try {
      if (msg['pq1'] == true && peer?.ik != null && active() &&
          _core.mesh is SignalSessionUpgrade) {
        _upgradePeers[id] = peer!.ik!;
      }
      if (_client?.running != true) await sync();
      final engine = _client;
      if (engine == null || !engine.running || !active()) return;
      final saved = await _core.db.get('kv', _key(id));
      if (!active()) return;
      if (recover && saved is Map && saved['conn'] is int &&
          (saved['offer'] == null ||
              (saved['created'] is int && now() - (saved['created'] as int) > 120000)) &&
          (saved['replyPending'] != true ||
              (saved['until'] is int && (saved['until'] as int) <= now())) &&
          _loaded.contains(id) && _slots[id] == saved['conn']) {
        await _repairPair(id, msg, engine, active);
        return;
      }
      if (_core.me.id.compareTo(id) < 0) {
        if (msg.containsKey('offer') || msg['ready'] == true) return;
        String link;
        if (saved is Map) {
          if (saved['offer'] is! String) return;
          link = saved['offer'] as String;
        } else {
          final pending = await engine.invite();
          if (!active()) return;
          link = pending.link;
          await _core.db.put('kv', _key(id), {
            'conn': pending.connection,
            'created': now(),
            'offer': link,
          });
          if (!active()) {
            _loaded.remove(id);
            return;
          }
          _slots[id] = pending.connection;
          if (restoring) _pairProofDue[id] = pending.connection;
        }
        if (active()) {
          await _control(id, {'t': 'smpRoute', 'v': 1, 'offer': link,
            if (recover) 'recover': true});
        }
      } else {
        if (saved == null && msg['ready'] == true) {
          // A proactive probe can precede peer opt-in. Reply once to the
          // peer's own readiness announcement even if our probe was recent.
          if (_retryClock.elapsedMilliseconds - (_readyReply[id] ?? -1001) > 1000) {
            _readyReply[id] = _lastProbe[id] = _retryClock.elapsedMilliseconds;
            fire(_control(id, _routeRequest(id)));
          }
          return;
        }
        final link = msg['offer'];
        if (saved != null || link is! String || !SimplexChat.validLink(link)) {
          return;
        }
        final slot = await engine.join(link);
        if (!active()) return;
        await _core.db.put('kv', _key(id), {'conn': slot});
        if (!active()) {
          _loaded.remove(id);
          return;
        }
        _slots[id] = slot;
        if (restoring) _pairProofDue[id] = slot;
      }
      _lastSync = 0;
    } finally {
      _busy.remove(id);
    }
  }

  int? _value(Msg m, String key, String id) {
    final values = m[key];
    final v = values is Map ? values[id] : null;
    return v is int ? v : null;
  }

  bool pending(Msg m, String id) {
    if (!selected(id) || _alternate(id, m) != null) return false;
    final at = _value(m, 'smpAt', id);
    if (at == null) return false;
    final age = now() - at;
    // Zero denotes a verified upload. Older Messenger versions only saved
    // the enqueue time, which is not evidence that the broker got the item.
    // Expiration stops *periodic checks*, never invalidates a confirmed
    // upload. A delayed ACK must not turn a sweep into a second text.
    final submitted = _value(m, 'smpItems', id) == 0;
    if (submitted && _core._canRelay(m)) return true;
    return age < (submitted ? 3600000 : _core.tm('smpRetry'));
  }

  String? _lastQueryPeer;
  final _lastQueryItem = <String, String>{};

  // Check only unresolved uploads for this peer. A SimpleX sndRcvd is still
  // not a Messenger receipt. Only the authenticated smpReceipt clears outbox.
  Future<bool> _review(
    List<Msg> rows,
    String id,
    int contact,
    SimplexChat engine,
    int time,
    bool sweep,
    int deadline,
  ) async {
    var retry = false;
    final epoch = _epoch;
    // Cache a negative answer only for this pass. The final gate just
    // before native enqueue always rechecks concurrent submissions.
    var full = false;
    bool receiptRoom() {
      if (!full) full = !_roomFor(id, 'control/receipt', receipt: true);
      return !full;
    }
    final start = rows.indexWhere((m) => m.id == _lastQueryItem[id]) + 1;
    for (var i = 0; i < rows.length; i++) {
      if (!available(id) || epoch != _epoch) break;
      final m = rows[(start + i) % rows.length];
      // A held row may only query an existing upload on the verified proxy.
      bool reviewable() =>
          identical(_core.state.outbox[m.id], m) &&
          (m.undelivered?.contains(id) ?? false) &&
          (_automatic(m) || (_drainingTorUploads && _pendingTorUpload(m, id)));
      if (!reviewable()) continue;
      var at = _value(m, 'smpAt', id);
      final item = _value(m, 'smpItems', id);
      if (at != null &&
          at > time &&
          at > now() &&
          !m.unsent &&
          (m.undelivered?.contains(id) ?? false)) {
        // Rebase persisted timestamps once, also after a process restart.
        // Keep the original encrypted upload and request proof of storage.
        at = time;
        (m['smpAt'] as Map)[id] = time;
        await _core.persistMsg(m);
        if (!available(id) || epoch != _epoch || !reviewable() ||
            _value(m, 'smpItems', id) != item) {
          continue;
        }
      }
      if (item == 0 && at != null && time - at >= 1500) {
        _probeLocal(id, m);
      }
      // An uploaded check can itself be lost. Retry only the request for
      // confirmation, with increasing delays and a bounded number in flight.
      if (at != null &&
          item == 0 &&
          receiptWindow(at, time) &&
          time - at >= _core.tm('smpReceiptCheck') &&
          _core._canRelay(m)) {
        _checkReceipt(id, m, time, receiptRoom);
      }
      if (at == null ||
          item == null ||
          item <= 0 ||
          m.unsent ||
          !(m.undelivered?.contains(id) ?? false)) {
        continue;
      }
      final remaining = deadline - _retryClock.elapsedMilliseconds;
      if (remaining < 100) continue;
      _lastQueryPeer = id;
      _lastQueryItem[id] = m.id;
      final lane = _value(m, 'smpVia', id) ?? contact;
      String status;
      try {
        status = await engine
            .submission(lane, item)
            .timeout(
              Duration(milliseconds: min(remaining, _core.tm('smpHandoff'))),
            );
      } on TimeoutException {
        // A budget expiration alone is not a rejection or a lane failure.
        continue;
      } catch (_) {
        status = 'unknown';
      }
      if (epoch != _epoch ||
          !available(id) ||
          (_value(m, 'smpVia', id) ?? contact) != lane ||
          _value(m, 'smpItems', id) != item ||
          !reviewable() ||
          !(m.undelivered?.contains(id) ?? false)) {
        continue;
      }
      final stranded = _stranded[(id, m.id)];
      if (status == 'sndQuota') {
        // A full queue is not a broken route. Keep the original native
        // submission and let the agent observe recovery instead of rotating.
        final until = min(time, at) + const Duration(hours: 1).inMilliseconds;
        if (time < until) {
          _quotaUntil[id] = max(_quotaUntil[id] ?? 0, until);
        }
        continue;
      }
      if (status == 'sndSent' || status == 'sndRcvd') {
        (m['smpItems'] as Map)[id] = 0;
        await _core.persistMsg(m);
        _core.state.touch();
      } else if ((status.startsWith('sndError') ||
              time - at >= _core.tm('smpHandoff')) &&
          _routes(id).any((n) => n != _value(m, 'smpVia', id) && _healthy(n))) {
        final previous = _value(m, 'smpVia', id) ?? contact;
        _down(id, previous);
        (m['smpItems'] as Map).remove(id);
        (m['smpAt'] as Map).remove(id);
        if ((m['smpAt'] as Map).isEmpty) m.remove('smpAt');
        await _core.persistMsg(m);
        retry = true;
      } else if ((stranded != null &&
              stranded.item == item &&
              _retryClock.elapsedMilliseconds >= stranded.due &&
              (status == 'sndNew' || status.startsWith('sndError'))) ||
          (status.startsWith('sndError') &&
              time - at >= _core.tm('smpReview'))) {
        // Only a definitive rejection can promote an authorized reserve.
        // Persist the decision together with the released submission.
        if (status.startsWith('sndError') && _core._canRelay(m)) {
          if (m.chatId == id) {
            m['smpRejected'] = true;
          } else {
            _setGroupDeadline(m, id, -1);
          }
        }
        (m['smpItems'] as Map).remove(id);
        (m['smpAt'] as Map).remove(id);
        if ((m['smpAt'] as Map).isEmpty) m.remove('smpAt');
        await _core.persistMsg(m);
        retry = true;
      } else if (sweep &&
          time - at >= _core.tm('smpReview') &&
          time - _lastReconnect >= 30000) {
        final left = deadline - _retryClock.elapsedMilliseconds;
        if (left < 100) continue;
        _lastReconnect = time;
        try {
          await engine.reconnect().timeout(
            Duration(milliseconds: min(left, _core.tm('smpSnapshot'))),
          );
        } on Exception {
          // A failed refresh must not abort recovery of the rest of the queue.
        }
      }
    }
    return retry;
  }

  // An SMP upload can outlive a network change. Query the paired device
  // over the current direct link without sending the message a second time.
  void _probeLocal(String id, Msg m) {
    if (_closed ||
        _core._requiresTor(m) ||
        !_known(id) ||
        !_core._direct(id) ||
        _value(m, 'smpItems', id) != 0 ||
        !_core._canRelay(m) ||
        m.unsent ||
        m.retryPaused ||
        m['manualRetryOnly'] == true ||
        !(m.undelivered?.contains(id) ?? false)) {
      return;
    }
    final key = (id, m.id);
    final old = _localChecks[key];
    final time = now();
    if ((old == null && _localChecks.length >= 512) ||
        (old != null && (old.tries >= 3 || time < old.next))) {
      return;
    }
    final tries = old?.tries ?? 0;
    _localChecks[key] = (
      tries: tries + 1,
      next: time + (5000 << tries),
      requested: false,
    );
    fire(_localReceipt(id, m.id, check: true));
  }

  Future<void> _localReceipt(
    String id,
    String mid, {
    required bool check,
  }) async {
    final peer = _core.contactOf(id);
    final link = _core._localLink(id);
    if (_closed || peer == null || link == null || !_known(id)) return;
    bool valid() =>
        !_closed &&
        !_core.state.settings.maximum &&
        !_core._suspendTraffic &&
        _core.state.outbox[mid]?['torRequired'] != true &&
        _known(id) &&
        identical(peer, _core.contactOf(id)) &&
        _core._localLink(id)?.node == link.node;
    var type = check ? 'smpLocalCheck' : 'smpLocalSaved';
    if (!check && !await _core._hasSavedText(id, mid)) {
      // Only ask for a missing row when our SMP inbox cannot be reached.
      // Older peers ignore this new control, never interpret it as a receipt.
      final key = '$id.$mid';
      if (!offline && _recentChecks.length < 512) {
        _recentChecks[id] = _retryClock.elapsedMilliseconds + 45000;
      }
      if ((!offline && !_suspended(id)) ||
          _core.state.settings.nearbyOff ||
          _core.unsent.contains(key) ||
          await _journaled(id, mid) ||
          await _core.db.hasMsg(key) ||
          _core.unsent.contains(key)) {
        return;
      }
      type = 'smpLocalNeeded';
    }
    if (!valid()) return;
    final packet = await _core.buildPacket(peer, {'t': type, 'id': mid}, true);
    if (!valid()) return;
    // A transport ACK says nothing about the database on the other phone.
    await _core.transmit(packet, _core.tm('localAck'), link.node);
  }

  // The other phone has explicitly reported that its offline copy is
  // missing. Only service an outstanding probe, once per attempt. Keep the
  // original ID so a later SMP delivery hits the same row. Never accept a
  // transport ACK as a savedV1 confirmation.
  Future<void> _sendMissingLocal(String id, String mid) async {
    final key = (id, mid);
    final check = _localChecks[key];
    final m = _core.state.outbox[mid];
    final peer = _core.contactOf(id);
    final link = _core._localLink(id);
    if (check == null ||
        check.requested ||
        m == null ||
        peer == null ||
        link == null) {
      return;
    }
    bool valid() =>
        !_closed &&
        !_core._requiresTor(m) &&
        !_core._suspendTraffic &&
        !_core.internet.radioOnly &&
        _known(id) &&
        identical(_core.contactOf(id), peer) &&
        identical(_core.state.outbox[mid], m) &&
        m.chatId == id &&
        m.from == 'me' &&
        !m.unsent &&
        !m.retryPaused &&
        m['manualRetryOnly'] != true &&
        _core._canRelay(m) &&
        (m.undelivered?.contains(id) ?? false) &&
        _value(m, 'smpItems', id) == 0 &&
        _core._localLink(id)?.node == link.node;
    if (!valid()) return;
    _localChecks[key] = (tries: check.tries, next: check.next, requested: true);
    final packet = await _core.buildPacket(peer, _core.textBody(m, null));
    if (!valid()) return;
    await _core.transmit(packet, _core.tm('localAck'), link.node);
  }

  Future<void> _acceptLocalReceipt(String id, String mid) async {
    final msg = _core.state.outbox[mid];
    if (msg == null ||
        !_known(id) ||
        !_localChecks.containsKey((id, mid)) ||
        _value(msg, 'smpItems', id) != 0) {
      return;
    }
    await _delivered(id, mid);
  }

  void _repairMissing(String id, String mid, Object? proof, int? lane) {
    final key = (id, mid);
    final check = _askedReceipt[key];
    final m = _core.state.outbox[mid];
    if (check == null ||
        proof is! String ||
        check.proof != proof ||
        check.next < now() ||
        m == null) {
      return;
    }
    bool valid() {
      final chat = _core.chatOf(m.chatId);
      return chat != null &&
          (chat.type == 'group'
              ? _core._currentRecipient(m, id)
              : m.chatId == id) &&
          available(id) &&
          !_core._heldForTor(m) &&
          identical(_core.state.outbox[mid], m) &&
          m.from == 'me' &&
          !m.unsent &&
          !m.retryPaused &&
          m['manualRetryOnly'] != true &&
          _core._canRelay(m) &&
          m.undelivered?.contains(id) == true &&
          _value(m, 'smpItems', id) == 0 &&
          (check.tries != _lateProbe || _lateEligible(id, m, now()));
    }

    if (!valid()) return;
    _confirm209(id);
    _askedReceipt[key] = (tries: check.tries, next: check.next, proof: null);
    // Keep the existing outbox entry and retry budget. A fresh Signal
    // envelope with the same wire ID is deduplicated at the destination.
    fire(
      _post(
        id,
        _core.textBody(m, _core.groupOf(m.chatId)),
        lane: lane,
        needed: valid,
        receiptRepair: true,
      ),
    );
  }

  // Only a new authenticated binding restarts exhausted receipt probes.
  // Never resend an accepted message solely because its route changed.
  void _resumeReceiptChecks(String id) {
    _askedReceipt.removeWhere((key, value) =>
        key.$1 == id && value.tries >= 5 && !_checking.contains(key));
  }

  // Separate from the normal five checks and the sixth proof-only renewal.
  static const _lateProbe = 7;

  bool _lateEligible(String id, Msg m, int time) {
    final at = _value(m, 'smpAt', id);
    if (at == null || time - at < 3600000 || _value(m, 'smpItems', id) != 0 ||
        m.from != 'me' || m.privateSubmitted || !_automatic(m) ||
        !_core._canRelay(m) || m.undelivered?.contains(id) != true ||
        _core.state.lockedCall || !_known(id) || !_core._currentRecipient(m, id)) {
      return false;
    }
    final chat = _core.chatOf(m.chatId);
    return chat != null && !chat.vaultHidden && !chat.excluded;
  }

  // This is event-driven. Use the existing authenticated challenge protocol,
  // so only a matching negative answer can repair a genuinely lost upload.
  void _checkLate(String id, Msg m, int time) {
    if (_closed || !available(id) || blockedFor(id) || !_lateEligible(id, m, time)) {
      return;
    }
    _checkReceipt(id, m, time,
        () => _roomFor(id, 'control/receipt', receipt: true), lateProof: true);
  }

  void _checkReceipt(String id, Msg m, int time, bool Function() room,
      {bool renewed = false, bool lateProof = false}) {
    final key = (id, m.id);
    final old = _askedReceipt[key];
    final tries = old?.tries ?? 0;
    bool needed() =>
        !_core._heldForTor(m) &&
        (!lateProof || _lateEligible(id, m, now())) &&
        identical(_core.state.outbox[m.id], m) &&
        _value(m, 'smpItems', id) == 0 &&
        !m.unsent &&
        !m.retryPaused &&
        m['manualRetryOnly'] != true &&
        (m.undelivered?.contains(id) ?? false);
    if (lateProof && old != null && old.next > time &&
        (tries == _lateProbe || old.proof != null)) {
      return;
    }
    if ((!lateProof && (renewed ? tries != 5 : tries >= 5)) ||
        (old == null && _askedReceipt.length >= 512) ||
        (!renewed && !lateProof && old != null && time < old.next) ||
        (_capacityUntil[id] ?? 0) > time ||
        _checking.length >= 4 ||
        !needed() ||
        !_checking.add(key)) {
      return;
    }
    // Three prompt checks followed by two sparse checks. The check carries
    // only the original id, never a second copy of the message or reaction.
    final delay = lateProof ? 120000 : switch (tries) {
      0 || 1 => _core.tm('smpReceiptCheck') << (tries + 1),
      2 => 120000,
      _ => 600000,
    };
    // Reserve a short local backoff, but leave the attempt budget intact.
    // The old challenge has expired and cannot authorize a repair.
    if ((_quotaUntil[id] ?? 0) > time || !room()) {
      _checking.remove(key);
      _capacityWaits++;
      if (!blockedFor(id)) {
        _capacityUntil[id] = time + (_background ? (_lowPower ? 16000 : 8000) : 2000);
        if (_controls.containsKey(id)) fire(_reviewControls(id));
      }
      return;
    }
    _askedReceipt[key] = (tries: tries, next: time + 2000, proof: null);
    // Silence alone is never permission to replay the text.
    final proof = lateProof || tries == 1 || tries == 3 ? hex(random(16)) : null;
    var counted = false;
    void attempting() {
      // The final quota check happens after sealing. Count once even if a
      // second lane is tried or the native result is lost.
      if (counted) return;
      counted = true;
      _retryChecks++;
      _askedReceipt[key] = (tries: lateProof ? _lateProbe : tries + 1,
          next: now() + delay, proof: proof);
      if (!lateProof && tries == 1 && !confirmedRecently(id)) _stalled209(id);
    }
    final original = _value(m, 'smpVia', id);
    final alternate = _routes(
      id,
    ).where((lane) => lane != original && _healthy(lane)).firstOrNull;
    final repaired = _spares[id]?[_repairLane];
    final useRepair = repaired != null && _liveSlots[id]?.contains(repaired) == true &&
        _ready[id] == alternate;
    // Send the first challenge on a different healthy lane too. Otherwise
    // both requests capable of authorizing repair follow the silent lane.
    final via = (tries.isEven || tries == 1 || useRepair) && alternate != null
        ? alternate
        : original != null && _healthy(original)
        ? original
        : null;
    fire(
      _post(
        id,
        {'t': 'smpReceiptCheck', 'id': m.id, 'challenge': ?proof},
        attempting: attempting,
        lane: via,
        needed: needed,
      ).whenComplete(() => _checking.remove(key)),
    );
  }

  // The preset operators publish a fair-use limit per recipient, not per
  // standby lane. The native agent remains authoritative for wire quotas.
  final _quotaUntil = <String, int>{};
  final _submitting = <String, Set<String>>{};

  // Non-chat items (including call controls and file invitations) have
  // no text outbox row. Retain their native IDs until the agent confirms
  // handoff. Bound polling and never treat a quota warning as a dead lane.
  final _controls = <String, Map<(int, int), int>>{};
  final _checkingControls = <String>{};
  final _nextControlPoll = <String, int>{};
  int _capacityWaits = 0;
  int _recoveredReceipts = 0;
  final _capacityUntil = <String, int>{};
  final _piggybackAfter = <String, int>{};
  final _savedCursor = <String, String>{};
  final _lateCursor = <String, String>{};
  final _renewedAfter = <String, int>{};

  // Positive evidence may arrive on an ordinary reply even if the old
  // outbound queue is already at 128 and cannot send a receipt probe.
  // Never send another packet for this. Restrict proof to durable direct
  // text, the same authorized identity, and a small authenticated envelope.
  Future<List<String>> _recentSaved(String id) async {
    final clock = _retryClock.elapsedMilliseconds;
    final chat = _core.chatOf(id);
    if (chat == null || chat.type != 'direct' || chat.vaultHidden ||
        chat.excluded || _core.state.hidesChat(id) || _core.state.lockedCall || !_known(id) ||
        clock < (_piggybackAfter[id] ?? 0)) {
      return const [];
    }
    final rows = _core.state.msgs(id);
    if (rows == null || rows.isEmpty) return const [];
    // Rotate over the loaded page so the same newest four IDs cannot
    // permanently starve an older full queue. No unbounded history scan.
    final eligible = rows.reversed.take(256).where((m) =>
        m.from == id && m.chatId == id && m.status == 'received' &&
        !m.unsent && m.text != null && m.att == null &&
        m['reaction'] == null && m.id.startsWith('$id.')).take(128).toList();
    if (eligible.isEmpty) return const [];
    final last = _savedCursor[id];
    final start = (eligible.indexWhere((m) => m.id == last) + 1) % eligible.length;
    final candidates = eligible.skip(start).take(4).toList();
    _piggybackAfter[id] = clock + 60000;
    final saved = <String>[];
    for (final m in candidates) {
      final mid = m.id.substring(id.length + 1);
      if (!_msgWireId(mid)) continue;
      await _core.db.waitForMessage(m.id);
      final row = await _core.db.get('messages', m.id);
      if (_closed || !_known(id) || !identical(chat, _core.chatOf(id)) ||
          chat.vaultHidden || chat.excluded || _core.state.hidesChat(id) ||
          _core.state.lockedCall) {
        return const [];
      }
      if (!m.unsent && row is Map && row['id'] == m.id &&
          row['status'] == 'received' && row['from'] == id &&
          row['chatId'] == id && row['text'] == m.text && row['att'] == null &&
          row['unsent'] != true && !_core.unsent.contains(m.id)) {
        saved.add(mid);
      }
    }
    _savedCursor[id] = candidates.last.id;
    return saved;
  }

  Future<void> _recoverProofs(String id, Object? proofs) async {
    if (proofs is! List || proofs.isEmpty || proofs.length > 4 ||
        !proofs.every(_msgWireId) || proofs.toSet().length != proofs.length) {
      return;
    }
    final peer = _core.contactOf(id);
    for (final mid in proofs.cast<String>()) {
      if (_closed || !_known(id) || !identical(peer, _core.contactOf(id))) return;
      final m = _core.state.outbox[mid];
      if (m == null || m.chatId != id || m.from != 'me' || m.unsent ||
          m.att != null || m['reaction'] != null || !_core._canRelay(m) ||
          _value(m, 'smpItems', id) != 0 ||
          !(m.undelivered?.contains(id) ?? false)) {
        continue;
      }
      try {
        await _delivered(id, mid);
        if (m.undelivered?.contains(id) != true) _recoveredReceipts++;
      } catch (_) {
        // An optional historical proof must never block the current inbox.
        _storageErrors++;
      }
    }
  }

  // A fresh authenticated packet, never a connectivity callback, can
  // trigger one extra check per peer per minute. The sixth check is
  // proof-only. Expired outbox rows need a fresh challenge for repair.
  void _wakeExhausted(String id) {
    final clock = _retryClock.elapsedMilliseconds;
    if (_closed || !available(id) || blockedFor(id) ||
        clock < (_renewedAfter[id] ?? 0)) {
      return;
    }
    final time = now();
    for (final row in _askedReceipt.entries) {
      if (row.key.$1 != id || row.value.tries != 5 || _checking.contains(row.key)) continue;
      final m = _core.state.outbox[row.key.$2];
      if (m == null || !_automatic(m) || !_core._canRelay(m)) continue;
      final at = _value(m, 'smpAt', id);
      if (at == null || !receiptWindow(at, time)) continue;
      _renewedAfter[id] = clock + 60000;
      _checkReceipt(id, m, time,
          () => _roomFor(id, 'control/receipt', receipt: true), renewed: true);
      return;
    }
    // Even after a restart the encrypted outbox retains the upload timestamp.
    // At most one eligible old item per minute, no idle presence pings.
    final last = _lateCursor[id];
    var past = last == null;
    Msg? first;
    for (final m in _core.state.outbox.values) {
      final key = (id, m.id);
      if (m.id == last) past = true;
      if (_checking.contains(key) || !_lateEligible(id, m, time)) continue;
      final previous = _askedReceipt[key];
      if (previous != null && previous.next > time &&
          (previous.tries == _lateProbe || previous.proof != null)) {
        continue;
      }
      first ??= m;
      if (past && m.id != last) {
        first = m;
        break;
      }
    }
    if (first == null) return;
    _lateCursor[id] = first.id;
    _renewedAfter[id] = clock + 60000;
    _checkLate(id, first, time);
  }

  void _forgetControl(String peer, (int, int) key) {
    final pending = _controls[peer];
    if (pending?.remove(key) != null) _capacityUntil.remove(peer);
    if (pending?.isEmpty == true) {
      _controls.remove(peer);
      _nextControlPoll.remove(peer);
    }
  }

  Future<void> _reviewControls(String peer) async {
    final pending = _controls[peer];
    final client = _client;
    final clock = _retryClock.elapsedMilliseconds;
    if (pending == null || client == null || blockedFor(peer) ||
        clock < (_nextControlPoll[peer] ?? 0) || !_checkingControls.add(peer)) {
      return;
    }
    _nextControlPoll[peer] = clock + (_background ? 2000 : 750);
    final before = pending.length;
    try {
      final time = now();
      for (final key in pending.keys.toList().take(12)) {
        if (!available(peer) || !identical(client, _client)) return;
        final since = pending[key];
        if (since == null) continue;
        if (time - since > const Duration(days: 21).inMilliseconds) {
          pending.remove(key);
          continue;
        }
        try {
          final status = await client.submission(key.$1, key.$2)
              .timeout(const Duration(seconds: 3));
          if (pending[key] != since) continue;
          if (status == 'sndQuota') {
            _quotaUntil[peer] = now() + const Duration(hours: 1).inMilliseconds;
            return;
          }
          if (status == 'sndSent' || status == 'sndRcvd' ||
              status.startsWith('sndError')) {
            pending.remove(key);
            continue;
          }
        } catch (_) {
          // A timeout cannot prove delivery. Rotate so later items get checked.
        }
        if (pending[key] == since) {
          pending.remove(key);
          pending[key] = since;
        }
      }
    } finally {
      _checkingControls.remove(peer);
      if (pending.length < before) _capacityUntil.remove(peer);
      if (pending.isEmpty && identical(_controls[peer], pending)) {
        _controls.remove(peer);
        _nextControlPoll.remove(peer);
      }
    }
  }

  Future<T> _submitControl<T>(String peer, int lane, Future<T> Function() send,
      int Function(T) item, {bool receipt = false}) async {
    if (_client?.pendingLimit == null) return send();
    final slot = 'control/${hex(random(16))}';
    if ((_quotaUntil[peer] ?? 0) > now() || !_roomFor(peer, slot, receipt: receipt)) {
      fire(_reviewControls(peer));
      throw const SxException('sxQuota');
    }
    (_submitting[peer] ??= <String>{}).add(slot);
    try {
      final result = await send();
      final pending = _controls[peer] ??= {};
      pending[(lane, item(result))] = now();
      if (pending.length >= 8) fire(_reviewControls(peer));
      return result;
    } finally {
      final active = _submitting[peer];
      active?.remove(slot);
      if (active?.isEmpty == true) _submitting.remove(peer);
    }
  }

  bool _roomFor(String peer, String mid, {bool receipt = false}) {
    final allowance = _client?.pendingLimit;
    if (allowance == null) return true;
    // A data-only queue cannot ask for missing receipts. Reserve the last
    // slot across ALL lanes, even if a file or call is also being submitted.
    // Previously saturated queues must drain before any new submission.
    final reserve = !receipt && allowance > 1 ? 1 : 0;
    final limit = allowance - reserve - (_controls[peer]?.length ?? 0);
    if (limit <= 0) return false;
    final ids = {...?_submitting[peer]};
    for (final m in _core.state.outbox.values) {
      if (m.id != mid && !m.unsent &&
          _value(m, 'smpItems', peer) != null &&
          (m.undelivered?.contains(peer) ?? false)) {
        ids.add(m.id);
        if (ids.length >= limit) return false;
      }
    }
    return ids.length < limit;
  }

  Future<void> _post(
    String id,
    Map<String, Object?> body, {
    Msg? message,
    bool Function()? needed,
    int? lane,
    void Function()? attempting,
    bool receiptRepair = false,
    void Function(int via, int item)? submitted,
  }) async {
    if ((_quotaUntil[id] ?? 0) > now()) {
      _lastSubmit = 'blocked';
      throw const SxException('sxRequestFailed');
    }
    if (message != null) {
      if (_controls.containsKey(id)) fire(_reviewControls(id));
      if (!_roomFor(id, message.id)) {
        _lastSubmit = 'waitingForSlot';
        throw const SxException('sxRequestFailed');
      }
      if (!(_submitting[id] ??= <String>{}).add(message.id)) {
        throw const SxException('sxRequestFailed');
      }
    }
    try {
      await _postFrame(
        id,
        body,
        message: message,
        needed: needed,
        lane: lane,
        attempting: attempting,
        receiptRepair: receiptRepair,
        submitted: submitted,
      );
    } finally {
      if (message != null) {
        final active = _submitting[id];
        active?.remove(message.id);
        if (active?.isEmpty == true) _submitting.remove(id);
      }
    }
  }

  Future<void> _postFrame(
    String id,
    Map<String, Object?> body, {
    Msg? message,
    bool Function()? needed,
    int? lane,
    void Function()? attempting,
    bool receiptRepair = false,
    void Function(int via, int item)? submitted,
  }) async {
    final peer = _core.contactOf(id);
    if (peer == null || !available(id)) return;
    bool current() =>
        available(id) &&
        identical(peer, _core.contactOf(id)) &&
        (needed == null || needed()) &&
        (message == null ||
            (!_core._heldForTor(message) &&
                !message.unsent &&
                !message.retryPaused &&
                message['manualRetryOnly'] != true &&
                (message.undelivered?.contains(id) ?? false)));
    if (body['t'] == 'groupMod1' ||
        body['t'] == 'group' ||
        body['t'] == 'nrFile1') {
      final frames = GroupFrames.split(body);
      if (frames.length > 1) {
        for (final frame in frames) {
          if (!current()) return;
          await _post(
            id,
            frame,
            needed: current,
            lane: lane,
            submitted: identical(frame, frames.last) ? submitted : null,
          );
        }
        return;
      }
    }
    final link = _onion;
    final port = _torPort;
    final onionEpoch = _epoch;
    final offer =
        (body['t'] == 'msg' || body['t'] == 'smpReceipt') && _known(id)
        ? link?.offer(id)
        : null;
    bool same() => onionEpoch == _epoch && current();
    var envelope = offer == null ? body : {...body, 'onionV1': offer};
    final directReply = message != null && message.chatId == id &&
        body['t'] == 'msg' && body['g'] == null && body['reaction'] == null &&
        (message.text?.length ?? 0) <= 512 && body['re'] == null;
    // Advertise the smaller XFTP unit only in authenticated, direct frames.
    if (directReply || body['t'] == 'smpReceipt' ||
        body['t'] == 'smpCheck209' || body['t'] == 'smpProof209') {
      envelope = {...envelope, 'xfSlice231': true};
    }
    if (directReply || body['t'] == 'smpProof209' || body['t'] == 'smpCheck209') {
      try {
        final saved = await _recentSaved(id).timeout(const Duration(milliseconds: 100));
        if (saved.isNotEmpty) envelope = {...envelope, 'smpSaved229': saved};
      } catch (_) {
        // Optional history cannot hold a new message behind storage I/O.
      }
      if (!same()) return;
    }
    var packet = await _core.buildPacket(peer, envelope, true);
    if (!same()) return;
    if (link != null &&
        port != null &&
        offer != null &&
        message != null &&
        body['t'] == 'msg' &&
        link.hasRoute(id)) {
      try {
        final delivered = await link.attempt(id, () async {
          _onionAttempts++;
          final reply = await link.exchange(
            id,
            port,
            decodePacket(packet).payload,
          );
          return same() &&
              reply != null &&
              await _core._relayInput(
                id,
                reply,
                same,
                onionReceipt: message.id,
              );
        });
        if (delivered) {
          _onionConfirmed++;
          return;
        }
      } on Exception catch (error) {
        diagLog('onion delivery unavailable ${error.runtimeType}');
      }
      if (!same()) return;
      _onionFallbacks++;
      // The receiver may already have consumed this Signal envelope. Keep
      // the message ID for deduplication but seal a fresh SMP retry.
      packet = await _core.buildPacket(peer, envelope, true);
      if (!same()) return;
    }
    int? item, via;
    final sendingEpoch = _epoch;
    final frame = 'M1.${b64(decodePacket(packet).payload)}';
    for (final n in _routes(id, first: lane)) {
      if (!current()) return;
      try {
        final cap = _core.tm('smpHandoff');
        final observed = message == null
            ? null
            : receiptMs(id, DeliveryPath.simplex);
        final timeout = observed == null || _tor
            ? cap
            : min(
                cap,
                max(
                  _profile == SecurityProfile.performance ? 1500 : 3000,
                  observed * 3,
                ),
              );
        final engine = _client!;
        final sending = message == null
            ? _submitControl<int>(id, n, () {
                attempting?.call();
                return engine.send(n, frame);
              }, (i) => i, receipt: receiptRepair || const {
                'smpReceipt', 'smpReceiptCheck', 'smpMissingV1',
              }.contains(body['t']))
            : engine.send(n, frame);
        item = await sending.timeout(Duration(milliseconds: timeout));
        via = n;
        _lastSubmit = 'queued';
        break;
      } on SxException catch (error) {
        _lastSubmit = const {'sxQuota','sxBlocked','sxInvalidText'}.contains(error.code)
            ? error.code : 'rejected';
        if (error.code == 'sxQuota' || error.code == 'sxBlocked') {
          if (error.code == 'sxBlocked') {
            _quotaUntil[id] = now() + const Duration(hours: 1).inMilliseconds;
          }
          rethrow;
        }
        _down(id, n);
      } on TimeoutException {
        _lastSubmit = 'timeout';
        // A late native enqueue is still possible. Do not duplicate it.
        rethrow;
      } on FormatException {
        rethrow;
      }
    }
    if (item == null || via == null) throw const SxException('sxRequestFailed');
    // A verified missing challenge can immediately require this slot for
    // repair. Query only the control, never infer a delivery receipt from it.
    if (body['t'] == 'smpReceiptCheck' || body['t'] == 'smpMissingV1') {
      fire(_reviewControls(id));
    }
    submitted?.call(via, item);
    if (message != null &&
        !message.unsent &&
        (message.undelivered?.contains(id) ?? false)) {
      _askedReceipt.remove((id, message.id));
      if (_epoch != sendingEpoch) _trackUpload(id, message, item);
      message.remove('privateSubmission');
      message.remove('nostrRetryAt');
      message.remove('smpRejected');
      _setGroupDeadline(message, id, null);
      final routes = message['smpVia'];
      message['smpVia'] = <String, Object?>{
        if (routes is Map) ...routes.cast<String, Object?>(),
        id: via,
      };
      final previous = message['smpItems'];
      message['smpItems'] = <String, Object?>{
        if (previous is Map) ...previous.cast<String, Object?>(),
        id: item,
      };
      final old = message['smpAt'];
      message['smpAt'] = <String, Object?>{
        if (old is Map) ...old.cast<String, Object?>(),
        id: now(),
      };
      await _core.persistMsg(message);
    }
  }

  final _receipts = <(String, String), _SmpReceipt>{};
  String get _receiptRoot => 'smpReceipts/${_core.me.id}';

  // An enqueue is not proof of upload. Keep only the peer and message IDs in
  // encrypted storage until SimpleX reports submission, including after restart.
  Future<void> _restoreReceipts(bool reset) async {
    for (final key in await _core.db.keysByPrefix('kv', _receiptRoot)) {
      final parts = key.substring(_receiptRoot.length + 1).split('/');
      if (reset ||
          parts.length != 2 ||
          !_known(parts[0]) ||
          !_msgWireId(parts[1])) {
        await _core.db.del('kv', key);
        continue;
      }
      final row = await _core.db.get('messages', '${parts[0]}.${parts[1]}');
      if (row is! Map ||
          row['from'] != parts[0] ||
          row['status'] != 'received') {
        await _core.db.del('kv', key);
        continue;
      }
      _receipts[(parts[0], parts[1])] = _SmpReceipt();
    }
  }

  Future<void> _ack(String peer, String mid, int? lane) async {
    if (_closed || !_known(peer)) return;
    final k = (peer, mid);
    if (_receipts.containsKey(k)) return;
    final r = _SmpReceipt()
      ..lane = lane
      ..working = true;
    _receipts[k] = r;
    try {
      await _core.db.put('kv', '$_receiptRoot/$peer/$mid', true);
    } catch (_) {
      // The encrypted inbox owns the retry until the receipt is durable.
      // Never let an in-memory entry suppress that retry or race the flush.
      if (identical(_receipts[k], r)) _receipts.remove(k);
      rethrow;
    } finally {
      r.working = false;
      _flushReceipts();
    }
  }

  void _flushReceipts() {
    if (!_allowed || offline) return;
    var active = _receipts.values.where((r) => r.working).length;
    for (final entry in _receipts.entries.toList()) {
      if (active >= 4) break;
      final r = entry.value;
      if (r.working || !available(entry.key.$1) || now() < r.next) continue;
      active++;
      r.working = true;
      fire(_sendReceipt(entry.key, r));
    }
  }

  Future<void> _sendReceipt((String, String) k, _SmpReceipt r) async {
    final (id, mid) = k;
    bool current() => identical(_receipts[k], r) && available(id);
    try {
      if (r.item == null) {
        await _post(
          id,
          {'t': 'smpReceipt', 'id': mid},
          needed: current,
          lane: r.lane,
          submitted: (via, item) {
            r.lane = via;
            r.item = item;
            r.sent = now();
          },
        );
      }
      if (!current() || r.item == null) return;
      final status = await _client!
          .submission(r.lane!, r.item!)
          .timeout(Duration(milliseconds: _core.tm('smpHandoff')));
      if (!current()) return;
      if (status == 'sndQuota') {
        final until = r.sent + const Duration(hours: 1).inMilliseconds;
        if (now() < until) {
          _quotaUntil[id] = max(_quotaUntil[id] ?? 0, until);
          r.next = min(until, now() + 60000);
        } else {
          r.item = null;
          r.next = now() + 60000;
        }
        return;
      }
      if (status == 'sndSent' || status == 'sndRcvd') {
        _forgetControl(id, (r.lane!, r.item!));
        await _core.db.del('kv', '$_receiptRoot/$id/$mid');
        if (identical(_receipts[k], r)) {
          _receipts.remove(k);
          if (_receipts.isNotEmpty) scheduleMicrotask(_flushReceipts);
        }
        return;
      }
      if (!status.startsWith('sndError') &&
          now() - r.sent < _core.tm('smpHandoff')) {
        r.next = now() + 400;
        return;
      }
    } on SxException catch (error) {
      if (error.code == 'sxQuota' || blockedFor(id)) {
        // Keep the original route. Local saturation is not a lane failure.
        r.next = max(now() + 2000, _quotaUntil[id] ?? 0);
        return;
      }
    } catch (_) {
      // A stale connection must not consume the receipt or block the inbox.
    } finally {
      r.working = false;
    }
    if (!current()) return;
    final previous = r.lane;
    r.item = null;
    r.lane = _routes(id).where((n) => n != previous && _healthy(n)).firstOrNull;
    final backoff = min(48000, 500 * (1 << min(r.failures++, 7)));
    r.next = now() + backoff + _jitter.nextInt(backoff ~/ 4);
  }

  Future<void> _dropReceipts([String? peer]) async {
    for (final k in _receipts.keys.toList()) {
      if (peer != null && k.$1 != peer) continue;
      _receipts.remove(k);
      await _core.db.del('kv', '$_receiptRoot/${k.$1}/${k.$2}');
    }
  }

  Future<void> _delivered(
    String id,
    String mid, {
    bool onion = false,
    PrivateRoute? privateRoute,
  }) async {
    final m = _core.state.outbox[mid];
    if (m == null) {
      await _core.xftp._delivered(id, mid);
      return;
    }
    if (m.unsent ||
        !_core._canRelay(m) ||
        !(m.undelivered?.contains(id) ?? false)) {
      return;
    }
    final via = _value(m, 'smpVia', id);
    final sentAt = _value(m, 'smpAt', id);
    if (privateRoute == null && !onion && via != null && sentAt != null) {
      _lastProof = now();
      _confirm209(id);
      _quotaUntil.remove(id);
      _confirmed(id, via, sentAt);
    }
    final path = switch (privateRoute) {
      PrivateRoute.nostr => DeliveryPath.nostr,
      PrivateRoute.briar => DeliveryPath.briar,
      _ => DeliveryPath.simplex,
    };
    if (!onion) {
      _speed.confirmed(id, mid, path, _retryClock.elapsedMilliseconds);
    }
    final otherReceipt =
        privateRoute == null &&
        !onion &&
        ((m.chatId != id && (_value(m, 'nostrGroupAt', id) ?? 0) > 0) ||
            m.privateSubmitted ||
            (m['hedged'] == true && m['adaptivePath'] != 'simplex'));
    await _core._commitReceipt(
      m,
      id,
      viaTor: !otherReceipt && !onion && m[_torMarker(id, m, path)] == true,
      route: otherReceipt
          ? 'internet'
          : privateRoute?.name ?? (onion ? 'onion' : 'smp'),
    );
    _localChecks.remove((id, mid));
    _askedReceipt.remove((id, mid));
    if (_capacityUntil.remove(id) != null) _lastReview = 0;
    _private[id]?.next.remove(mid);
    _briarWindows[id]?.retries.remove(mid);
  }
}

class _SmpReceipt {
  int? lane, item;
  int next = 0, sent = 0, failures = 0;
  bool working = false;
}
