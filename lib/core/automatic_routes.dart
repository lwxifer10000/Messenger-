part of 'messenger_core.dart';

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
    await _initProfiles(config);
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
    _nostrConsent = _core.legacyRouteAdapters && nostr;
    _brambleConsent = _core.legacyRouteAdapters && bramble;
    _excludedSlots = exclude;
    _core.state.touch();
  }

  Future<void> setAutomaticRoutes(bool enable) =>
      setTransports(nostr: enable, bramble: enable);

  Future<void> setTransports({bool? nostr, bool? bramble}) async {
    if (!_core.legacyRouteAdapters ||
        _closed ||
        _core._suspendTraffic ||
        _autoChanging ||
        _disabling != null) {
      throw StateError('unavailable');
    }
    _autoChanging = true;
    try {
      await _updatePaths(_profile, {
        DeliveryPath.nostr: ?nostr,
        DeliveryPath.briar: ?bramble,
      });
      await _saveAutomatic(nostr ?? _nostrConsent, bramble ?? _brambleConsent, {
        ..._excludedSlots,
      });
      if (bramble == false) {
        for (final window in _briarWindows.values.toList()) {
          fire(window.close());
        }
        _briarWindows.clear();
        for (final key in await _core.db.keysByPrefix('kv', _onionPeers)) {
          await _core.db.del('kv', key);
        }
        for (final id in _autoBriar.toList()) {
          _removeNative(id, PrivateRoute.briar);
        }
      }
      if (nostr == false) {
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
          }
        }
      }
    } finally {
      _autoChanging = false;
    }
    _watch();
    if (_autoConsent) {
      fire(sync());
    }
    if (!enabled && !_privateAllowed) await _boundedStop();
    await _releaseOptionalTor();
  }

  Future<void> autoInclude(String id) async {
    final slot = _contactSlot(id);
    await _saveAutomatic(
      _nostrConsent,
      _brambleConsent,
      {..._excludedSlots}..remove(slot),
    );
  }

  // A local Bramble link can carry the authenticated Onion negotiation.
  // Don't skip that negotiation just because LAN pairing finished first.
  bool _upgradeLan(String id) =>
      !_tor &&
      privateTorReady &&
      _brambleConsent &&
      _autoBriar.contains(id) &&
      _hasNative(id, PrivateRoute.briar) &&
      !_usesTor(id, DeliveryPath.briar);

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
