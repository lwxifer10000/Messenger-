part of 'messenger_core.dart';

// Never use a relay URL supplied by the other phone. Both clients have to
// agree on this exact relay set and on the transport policy.
const _automaticRelays = 'wss://relay.damus.io;wss://nos.lol';

// A legacy user-entered relay must neither reconnect nor block pairing.
bool _savedAutoReserve(Object? row) =>
    row is Map &&
    row['automatic'] == true &&
    row['relay'] == _automaticRelays &&
    row['auth'] == false;

class _AutoSession {
  int next = 0, reply = -1, failures = 0;
  final replies = <String>{};
  bool busy = false;
  final pending = <Map>[];
  final answers = <String, int>{};
  String? ownBriar, challenge, lastIp;
  int challengeUntil = 0;
}

extension AutomaticRoutes on MobileFallback {
  String get _autoKey => '$_setting/autoRoutesV1';
  bool get nostrEnabled => _nostrConsent;
  bool get brambleEnabled => _brambleConsent;
  int get nostrCount => _autoNostr.length;
  int get brambleCount => _autoBriar.length;
  int get onionCount => _onion?.peerCount ?? 0;
  bool get automaticRoutes => _autoConsent;
  // A contact can have both a Nostr reserve and a Bramble route.
  int get automaticContactCount => {..._autoNostr, ..._autoBriar}.length;
  bool autoExcluded(String id) =>
      _excludedSlots.isNotEmpty &&
      _core.contactOf(id)?.ik != null &&
      _excludedSlots.contains(_contactSlot(id));

  Future<void> _loadAutomatic() async {
    final config = await _core.db.get('kv', _autoKey);
    final legacy = config is Map && config['enabled'] == true;
    _nostrConsent = config is Map && (config['nostr'] ?? legacy) == true;
    _brambleConsent = config is Map && (config['bramble'] ?? legacy) == true;
    _excludedSlots.clear();
    if (config is Map && config['exclude'] is List) {
      _excludedSlots.addAll((config['exclude'] as List).whereType<String>());
    }
  }

  Future<void> _saveAutomatic(
    bool nostr,
    bool bramble,
    Set<String> exclude,
  ) async {
    await _core.db.put('kv', _autoKey, {
      'nostr': nostr,
      'bramble': bramble,
      'exclude': exclude.toList(),
    });
    if (nostr != _nostrConsent || bramble != _brambleConsent) {
      _autoSessions.clear();
    }
    _nostrConsent = nostr;
    _brambleConsent = bramble;
    _excludedSlots = exclude;
    _autoSessions.removeWhere((id, _) => !_autoConsent || autoExcluded(id));
    _core.state.touch();
  }

  Future<void> setAutomaticRoutes(bool enable) =>
      setTransports(nostr: enable, bramble: enable);

  Future<void> setTransports({bool? nostr, bool? bramble}) async {
    if (_closed || !enabled || _autoChanging) throw StateError('unavailable');
    _autoChanging = true;
    try {
      await _saveAutomatic(nostr ?? _nostrConsent, bramble ?? _brambleConsent, {
        ..._excludedSlots,
      });
      if (bramble == false) {
        for (final id in _autoBriar.toList()) {
          _removeNative(id, PrivateRoute.briar);
        }
      }
      if (nostr == false) {
        _nostrRevision++;
        for (final id in _autoNostr.toList()) {
          _removeNative(id, PrivateRoute.nostr);
        }
        for (final key in await _core.db.keysByPrefix(
          'kv',
          MobileFallback._reservePrefix,
        )) {
          final row = await _core.db.get('kv', key);
          if (row is Map && row['automatic'] == true) {
            await _core.db.del('kv', key);
            _reserveKeys?.remove(key);
          }
        }
      }
    } finally {
      _autoChanging = false;
    }
    if (_autoConsent) _autoSweep();
  }

  Future<void> autoInclude(String id) async {
    final slot = _contactSlot(id);
    await _saveAutomatic(
      _nostrConsent,
      _brambleConsent,
      {..._excludedSlots}..remove(slot),
    );
    _autoSweep();
  }

  bool _autoEligible(String id) =>
      (_tor
          ? briarTor && _brambleConsent
          : _nostrConsent ||
                (_brambleConsent &&
                    _transport == 'wifi' &&
                    !_core.state.settings.nearbyOff)) &&
      !_autoChanging &&
      available(id) &&
      _eligiblePrivate(id, tor: briarTor) &&
      !autoExcluded(id);

  void _autoSweep() {
    if (!_autoConsent || _autoChanging || !_allowed || offline) return;
    final time = _retryClock.elapsedMilliseconds;
    for (final id in _ready.keys) {
      if (!_autoEligible(id)) continue;
      final s = _autoSessions.putIfAbsent(id, _AutoSession.new);
      if (!s.busy && time >= s.next) {
        fire(_exchangeAuto(id, s, null));
        break;
      }
    }
  }

  void _receiveAuto(String id, Map body) {
    if (!_autoEligible(id) ||
        body['v'] != 1 ||
        body['tor'] != briarTor ||
        !const {'hello', 'keys', 'finish'}.contains(body['phase']) ||
        body['nonce'] is! String ||
        !RegExp(r'^[a-f0-9]{32}$').hasMatch(body['nonce'] as String)) {
      return;
    }
    final s = _autoSessions.putIfAbsent(id, _AutoSession.new);
    if (s.busy) {
      if (s.pending.length < 8 &&
          !s.pending.any(
            (m) => m['phase'] == body['phase'] && m['nonce'] == body['nonce'],
          )) {
        s.pending.add(body);
      }
      return;
    }
    fire(_exchangeAuto(id, s, body));
  }

  Future<String?> _lanAddress(String slot) async {
    if (_transport != 'wifi' || _core.state.settings.nearbyOff || _tor) {
      return null;
    }
    final ip = await NativeNostr.wifiAddress(slot);
    return ip != null && autoLanPeer(ip, null) ? ip : null;
  }

  Future<void> _exchangeAuto(String id, _AutoSession s, Map? body) async {
    final time = _retryClock.elapsedMilliseconds;
    final phase = body?['phase'];
    if (phase == 'hello') {
      // A delayed probe from the previous network may arrive first.
      if (time >= s.reply) {
        s.replies.clear();
        s.reply = time + 15000;
      }
      if (s.replies.length >= 3 || !s.replies.add(body!['nonce'] as String)) {
        return;
      }
    } else if (phase == 'keys') {
      if (s.challenge == null ||
          body?['echo'] != s.challenge ||
          time > s.challengeUntil) {
        return;
      }
      s.challenge = null;
    } else if (phase == 'finish') {
      final nonce = body!['nonce'] as String;
      final deadline = s.answers[nonce];
      if (deadline == null || time > deadline) return;
      // Retire this exchange and older ones, preserving newer challenges.
      while (s.answers.isNotEmpty) {
        final first = s.answers.keys.first;
        s.answers.remove(first);
        if (first == nonce) break;
      }
    }
    final slot = _contactSlot(id), tor = briarTor, epoch = _epoch;
    bool valid() =>
        identical(_autoSessions[id], s) &&
        epoch == _epoch &&
        _autoEligible(id) &&
        briarTor == tor &&
        slot == _contactSlot(id);
    s.busy = true;
    if (body == null) {
      s.next = time + min(3600000, 60000 << min(s.failures++, 6));
    }
    try {
      // No keys or addresses in the initial capability probe.
      if (body == null) {
        s.challenge = hex(random(16));
        s.challengeUntil = time + 120000;
        await _post(id, {
          't': 'autoRoutes1',
          'v': 1,
          'phase': 'hello',
          'nonce': s.challenge,
          'tor': tor,
        }, needed: valid);
        return;
      }
      String? lan;
      try {
        if (_brambleConsent) lan = await _lanAddress(slot);
      } on Exception {
        /* Wi-Fi is optional. */
      }
      if (!valid()) return;
      String? own;
      if (!tor && _nostrConsent) {
        try {
          own = await nostrPublicKey(id);
        } on Exception {
          /* Independent LAN fallback. */
        }
      }
      if (!valid()) return;
      if (_brambleConsent && (lan != null || tor)) {
        try {
          s.ownBriar = await peerKey(id);
        } on Exception {
          s.ownBriar = null;
        }
      }
      if (!valid()) return;
      if (phase != 'finish') {
        final nonce = phase == 'hello'
            ? hex(random(16))
            : body['nonce'] as String;
        if (phase == 'hello') {
          s.answers.removeWhere((_, expiry) => expiry < time);
          if (s.answers.length >= 3) s.answers.remove(s.answers.keys.first);
          s.answers[nonce] = time + 120000;
        }
        await _post(id, {
          't': 'autoRoutes1',
          'v': 1,
          'phase': phase == 'hello' ? 'keys' : 'finish',
          'nonce': nonce,
          if (phase == 'hello') 'echo': body['nonce'],
          'tor': tor,
          'nostr': ?own,
          'lan': ?lan,
          if (_brambleConsent && (tor || lan != null)) 'briar': ?s.ownBriar,
        }, needed: valid);
      }
      if (phase == 'hello' || !valid()) return;
      final remote = body['nostr'];
      if (_nostrConsent &&
          own != null &&
          remote is String &&
          !_hasNative(id, PrivateRoute.nostr) &&
          !_savedAutoReserve(
            await _core.db.get('kv', '${MobileFallback._reservePrefix}/$slot'),
          ) &&
          valid()) {
        try {
          await connectNostr(
            id,
            own,
            _automaticRelays,
            remote,
            false,
            valid,
            automatic: true,
          );
        } on Exception {
          /* Retry independently on the next sweep. */
        }
      }
      final peer = body['briar'], ip = body['lan'];
      if (valid() && tor && _autoBriar.contains(id) && peer is String) {
        final link = _private[id]?.link;
        if (link is NativeRouteSet) await link.moveBriarOnion(peer);
      }
      if (valid() &&
          !tor &&
          _autoBriar.contains(id) &&
          s.lastIp != null &&
          ip is String &&
          ip != s.lastIp &&
          lan != null &&
          autoLanPeer(ip, lan)) {
        _removeNative(id, PrivateRoute.briar);
      }
      if (valid() &&
          _brambleConsent &&
          !_hasNative(id, PrivateRoute.briar) &&
          s.ownBriar != null &&
          peer is String &&
          (tor || (lan != null && ip is String && autoLanPeer(ip, lan)))) {
        await connectPeer(
          id,
          s.ownBriar!,
          peer,
          tor ? '' : ip as String,
          valid,
          automatic: true,
        );
        if (!tor) s.lastIp = ip as String;
      }
      if (valid() &&
          (tor
              ? _hasNative(id, PrivateRoute.briar)
              : (!_nostrConsent || _hasNative(id, PrivateRoute.nostr)) &&
                    (!_brambleConsent ||
                        _transport != 'wifi' ||
                        _hasNative(id, PrivateRoute.briar)))) {
        s.next = 1 << 52;
      }
    } catch (error) {
      diagLog('route pairing deferred: ${error.runtimeType}');
    } finally {
      s.busy = false;
      while (!s.busy && s.pending.isNotEmpty && valid()) {
        _receiveAuto(id, s.pending.removeAt(0));
      }
    }
  }

  bool _hasNative(String id, PrivateRoute route) =>
      _private[id]?.link.routes.contains(route) == true;
}

bool autoLanPeer(String ip, String? local) {
  final parts = ip.split('.');
  if (parts.length != 4 ||
      parts.any(
        (v) =>
            !RegExp(r'^[0-9]{1,3}$').hasMatch(v) ||
            int.parse(v).toString() != v,
      )) {
    return false;
  }
  final a = parts.map(int.parse).toList();
  if (a.any((v) => v < 0 || v > 255) || a.last == 0 || a.last == 255) {
    return false;
  }
  if (!(a[0] == 10 ||
      a[0] == 172 && a[1] >= 16 && a[1] <= 31 ||
      a[0] == 192 && a[1] == 168)) {
    return false;
  }
  return local == null ||
      ip != local && local.startsWith('${a[0]}.${a[1]}.${a[2]}.');
}
