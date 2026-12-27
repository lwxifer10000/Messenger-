part of 'messenger_core.dart';

// Device-local, encrypted, and scoped to the current identity. The SMP
// enrolment and contact exclusions are independent of these preferences.
extension ProfileRoutes on MobileFallback {
  String get _profilesKey => '$_setting/profileRoutes2';
  SecurityProfile get _profile => _core.state.settings.profile;
  bool protocolOn(SecurityProfile profile, DeliveryPath path) =>
      (path == DeliveryPath.simplex || _core.legacyRouteAdapters) &&
      (_profiles[profile]?.contains(path) ?? true);
  bool get simplexOn => protocolOn(_profile, DeliveryPath.simplex);
  bool get enrolled => _enabled;
  bool get allOff => _profiles[_profile]?.isEmpty == true;

  Future<void> _writeProfiles(
    Map<SecurityProfile, Set<DeliveryPath>> next,
  ) async {
    await _core.db.put('kv', _profilesKey, {
      for (final p in SecurityProfile.values)
        p.name: {
          for (final path in DeliveryPath.values)
            path.name: next[p]!.contains(path),
        },
    });
    _profiles = next;
    _applyProfile();
  }

  void _applyProfile() {
    if (!_core.legacyRouteAdapters) {
      _nostrConsent = _brambleConsent = false;
      return;
    }
    if (_profiles.isEmpty) return;
    _nostrConsent = protocolOn(_profile, DeliveryPath.nostr);
    _brambleConsent = protocolOn(_profile, DeliveryPath.briar);
  }

  Future<void> _initProfiles(Object? legacy) async {
    if (_profiles.isNotEmpty) return;
    final saved = await _core.db.get('kv', _profilesKey);
    if (saved != null && saved is! Map) {
      throw const FormatException('route profile');
    }
    final veto =
        await _core.db.has('kv', _offKey) ||
        await _core.db.get('kv', _setting) == false;
    bool initial(DeliveryPath path) {
      if (path == DeliveryPath.simplex) return !veto;
      if (legacy is! Map) return true;
      return (legacy[path == DeliveryPath.nostr ? 'nostr' : 'bramble'] ??
              legacy['enabled'] ??
              true) ==
          true;
    }

    final next = <SecurityProfile, Set<DeliveryPath>>{};
    for (final p in SecurityProfile.values) {
      final row = saved is Map ? saved[p.name] : null;
      next[p] = {
        for (final path in DeliveryPath.values)
          if (saved == null
              ? initial(path)
              : row == null || (row is Map && (row[path.name] ?? true) == true))
            path,
      };
    }
    if (saved == null ||
        SecurityProfile.values.any((p) => (saved as Map)[p.name] == null)) {
      await _writeProfiles(next);
    } else {
      _profiles = next;
      _applyProfile();
    }
  }

  Future<void> _updatePaths(
    SecurityProfile p,
    Map<DeliveryPath, bool> changes,
  ) async {
    if (_profiles.isEmpty) await _loadAutomatic();
    final paths = {..._profiles[p]!};
    for (final e in changes.entries) {
      if (e.value) {
        paths.add(e.key);
      } else {
        paths.remove(e.key);
      }
    }
    await _writeProfiles({..._profiles, p: paths});
  }

  Future<void> configureProfile(
    SecurityProfile p, {
    DeliveryPath? path,
    bool? on,
  }) async {
    if (_closed ||
        _core._suspendTraffic ||
        _autoChanging ||
        _disabling != null ||
        (path == null) != (on == null)) {
      throw StateError('unavailable');
    }
    _autoChanging = true;
    final active = p == _profile;
    try {
      await _updatePaths(p, {
        if (path == null)
          for (final v in DeliveryPath.values) v: true
        else
          path: on!,
      });
      if (!active) return;
      _intent++;
      // A toggle must not destroy the other two authenticated pairings.
      _invalidateRoute(keepPeers: true);
      if (!_brambleConsent) {
        for (final w in _briarWindows.values.toList()) {
          fire(w.close());
        }
        _briarWindows.clear();
      }
      for (final id in _private.keys.toList()) {
        final link = _private[id]!.link;
        for (final r in link.routes.toList()) {
          if (_permitted(r)) continue;
          if (link is NativeRouteSet) {
            _removeNative(id, r);
          } else {
            setPrivateRoutes(id, null);
            break;
          }
        }
      }
      await _releaseOptionalTor();
      _reserveKeys = null;
      _nostrDue = _nextScan = 0;
      _nostrRevision++;
      _retryAt = 0;
      if (!simplexOn) {
        _core.rtc._cancel();
        await _boundedStop();
      }
    } finally {
      _autoChanging = false;
      if (active) {
        _watch();
        if (_maintain) fire(sync());
        for (final id in _core.state.contacts.keys.toList()) {
          _core.resendFor(id);
        }
      }
      _core.state.touch();
    }
  }
}

extension AdaptiveRoutes on MobileFallback {
  int get _elapsed => _retryClock.elapsedMilliseconds;
  RoutePolicy get _routingPolicy =>
      RoutePolicy(_profile, {
        for (final path in DeliveryPath.values)
          if (protocolOn(_profile, path)) path,
      });

  bool _usesTor(String id, DeliveryPath path) {
    if (path == DeliveryPath.simplex) return _torPort != null;
    final link = _private[id]?.link;
    return link is NativeRouteSet &&
        link.usesTor(
          path == DeliveryPath.nostr ? PrivateRoute.nostr : PrivateRoute.briar,
        );
  }

  bool eligible(String id, DeliveryPath path, {Msg? message}) {
    if (_closed ||
        _core._suspendTraffic ||
        offline ||
        !_trustedPeer(id) ||
        _core.internet.radioOnly ||
        _core.internet.path == InternetPath.none) {
      return false;
    }
    final group = message != null && message.chatId != id;
    final link = _private[id]?.link;
    final window =
        path == DeliveryPath.briar &&
        !group &&
        message?.att == null &&
        _nativeBriar(id) != null;
    final viaTor = window || _usesTor(id, path);
    final authorized = switch (path) {
      DeliveryPath.simplex => available(id),
      DeliveryPath.nostr =>
        _configuredPrivate(id) &&
            link!.routes.contains(PrivateRoute.nostr) &&
            (!group || _groupReserve(id, message, PrivateRoute.nostr)),
      DeliveryPath.briar =>
        (!group || _groupReserve(id, message, PrivateRoute.briar)) &&
            (window ||
                (_configuredPrivate(id) &&
                    link!.routes.contains(PrivateRoute.briar))),
    };
    return _routingPolicy.allows(
      path,
      authorized: authorized,
      viaTor: viaTor,
      torReady: privateTorReady,
    );
  }

  List<DeliveryPath> ranked(String id, Msg m, {DeliveryPath? rejected}) =>
      _speed.rank(
        id,
        DeliveryPath.values.where((p) => eligible(id, p, message: m)),
        _elapsed,
        profile: _profile,
        metered: _transport == 'cellular',
        impaired: {
          for (final p in DeliveryPath.values)
            if (impaired(id, p)) p,
        },
        rejected: rejected,
      );

  int? receiptMs(String id, DeliveryPath path) =>
      _speed.estimate(id, path, _elapsed);
  bool impaired(String id, DeliveryPath path) => path == DeliveryPath.simplex
      ? _suspended(id) || failed
      : privateIssues(id).contains(path.name);
  bool recentlyChecked(String id, DeliveryPath path) {
    if (!eligible(id, path) || impaired(id, path)) return false;
    if (path == DeliveryPath.simplex) {
      return _subscriptions.keys.any(
        (key) =>
            _lanes[id]?.contains(key.$1) == true &&
            _subscriptions[key] == true &&
            _observedAt[key] != null &&
            _elapsed - _observedAt[key]! <= 2 * _core.tm('smpHealth') + 2000,
      );
    }
    if (path == DeliveryPath.briar && _nativeBriar(id) != null) return true;
    final at =
        _private[id]?.checked[path == DeliveryPath.nostr
            ? PrivateRoute.nostr
            : PrivateRoute.briar];
    return at != null && _elapsed - at <= 90000;
  }

  bool cooling(String id, DeliveryPath path) =>
      _speed.degraded(id, path, _elapsed);
  ({DeliveryPath path, bool fallback})? lastAttempt(String id) => _attempts[id];

  String _torMarker(String id, Msg m, DeliveryPath path) =>
      m.chatId == id ? 'viaTor_${path.name}' : 'viaTor_${path.name}_$id';

  // Record the actual policy at dispatch, never infer Tor from today's profile.
  // A retry across policies makes an unqualified receipt ambiguous.
  void _attempt(String id, Msg m, DeliveryPath path, bool fallback) {
    if (_attempts.length >= 256) _attempts.remove(_attempts.keys.first);
    _attempts[id] = (path: path, fallback: fallback);
    _speed.start(id, m.id, path, _elapsed);
    final k = _torMarker(id, m, path);
    final prior = m[k];
    final oldAttempt = path == DeliveryPath.simplex
        ? _value(m, 'smpAt', id) != null
        : m['privateSubmission'] == path.name;
    final tor =
        _usesTor(id, path) ||
        path == DeliveryPath.briar &&
            m.chatId == id &&
            m.att == null &&
            _nativeBriar(id) != null;
    m[k] = prior == null && !oldAttempt
        ? tor
        : prior == tor
        ? tor
        : 'mixed';
  }

  // At most one extra submission, through the same serial outbox worker.
  // The deadline and consumption flag survive process death.
  Future<void> _arm(String id, Msg m, DeliveryPath primary) async {
    if (m.chatId != id ||
        m['hedged'] == true ||
        m.unsent ||
        !(m.undelivered?.contains(id) ?? false)) {
      return;
    }
    final delay = _speed.deadline(id, primary, _elapsed, _profile);
    m['adaptivePath'] = primary.name;
    m['adaptiveAt'] = now() + delay + Random.secure().nextInt(delay ~/ 5);
    m['adaptiveProfile'] = _profile.name;
    await _core.persistMsg(m);
  }

  DeliveryPath? _alternate(String id, Msg m) {
    final at = m['adaptiveAt'];
    if (at is! int ||
        m['hedged'] == true ||
        m.chatId != id ||
        m.att != null ||
        m['adaptiveProfile'] != _profile.name ||
        at > now() ||
        m.unsent ||
        m.retryPaused ||
        m['manualRetryOnly'] == true ||
        !(m.undelivered?.contains(id) ?? false)) {
      return null;
    }
    final paths = ranked(id, m)
      ..removeWhere((p) => p.name == m['adaptivePath']);
    if (paths.isEmpty) return null;
    final path = paths.first;
    if (cooling(id, path)) return null;
    if (_profile != SecurityProfile.performance &&
        _background &&
        receiptMs(id, path) == null) {
      return null;
    }
    return path;
  }

  void _reviewHedges() {
    if (_elapsed < _hedgeReview || offline || _core.state.outbox.isEmpty) {
      return;
    }
    _hedgeReview = _elapsed + (_background ? 8000 : 1500);
    for (final m in _core.state.outbox.values.toList()) {
      if (_alternate(m.chatId, m) != null) {
        _core.resendFor(m.chatId);
        return;
      }
    }
  }
}
