part of 'messenger_core.dart';

extension _PrivateDelivery on MobileFallback {
  bool _permitted(PrivateRoute route) => switch (route) {
    PrivateRoute.briar => protocolOn(_profile, DeliveryPath.briar),
    PrivateRoute.nostr => protocolOn(_profile, DeliveryPath.nostr),
    PrivateRoute.session => true,
  };
  bool _eligiblePrivate(String id, {bool tor = false}) =>
      _core.legacyRouteAdapters && _maintain &&
      !offline &&
      privateTransportAllowed(
        maximum: _core.state.settings.maximum,
        torSmp: _tor,
        onion: briarTor,
        optionalOnion: _brambleConsent,
        ready: privateTorReady,
        viaTor: tor,
      ) &&
      !_core.state.insecureStorage &&
      !_core.mesh.devCrypto &&
      _core.chatOf(id)?.vaultHidden != true &&
      _privateKnown(id) &&
      _core.contactOf(id)?.identityVerified == true;

  BriarWindow? _nativeBriar(String id) {
    if (!_brambleConsent ||
        !privateTorReady ||
        !_eligiblePrivate(id, tor: true)) {
      return null;
    }
    final window = _briarWindows[id];
    return window != null && window.canRelay ? window : null;
  }

  Future<bool> _receiveBriar(
    String id,
    BriarWindow window,
    Uint8List bytes,
  ) async {
    final epoch = _epoch;
    bool current() => epoch == _epoch && identical(_nativeBriar(id), window);
    if (!current()) return false;
    String? saved;
    final ok = await _core._relayInput(
      id,
      bytes,
      current,
      privateRoute: PrivateRoute.briar,
      privateSaved: (mid, _) => saved = mid,
    );
    if (!ok || saved == null || !current()) return ok;
    final receipt = await _core.buildPacket(_core.contactOf(id)!, {
      't': 'smpReceipt',
      'id': saved,
      'privateVia': PrivateRoute.briar.name,
    }, true);
    if (current() &&
        !await window.relay(decodePacket(receipt).payload) &&
        current()) {
      await _ack(id, saved!, null);
    }
    return true;
  }

  bool _canUsePrivate(String id) =>
      _nativeBriar(id) != null || _configuredPrivate(id);
  bool _configuredPrivate(String id) {
    final r = _private[id];
    return r != null &&
        r.ik == _core.contactOf(id)?.ik &&
        r.link.routes.every(_permitted) &&
        r.link.routes.any((route) => _routeReady(id, route));
  }

  bool _routeReady(String id, PrivateRoute route) {
    final link = _private[id]?.link;
    return link != null &&
        link.routes.contains(route) &&
        _permitted(route) &&
        _eligiblePrivate(
          id,
          tor: link is NativeRouteSet && link.usesTor(route),
        );
  }

  static const _maxPrivateAttempts = 6;
  static const _retryJitter = 10000;

  bool _groupChannel(String id, PrivateRoute route) =>
      (route == PrivateRoute.briar ||
          route == PrivateRoute.nostr && nostrGroups(id)) &&
      _configuredPrivate(id) &&
      _routeReady(id, route);

  Future<bool> _postGroup(
    String id,
    Map<String, Object?> body,
    bool Function() active,
  ) async {
    final epoch = _epoch;
    final g = body['g'];
    if (g is! String || !_msgGroupRe.hasMatch(g)) return false;
    bool valid(DeliveryPath path) =>
        epoch == _epoch &&
        active() &&
        _core.chatOf(g)?.vaultHidden != true &&
        eligible(id, path) &&
        (path == DeliveryPath.simplex ||
            _groupChannel(
              id,
              path == DeliveryPath.briar
                  ? PrivateRoute.briar
                  : PrivateRoute.nostr,
            ));
    final paths = _speed.rank(
      id,
      DeliveryPath.values.where(valid),
      _elapsed,
      profile: _profile,
      metered: _transport == 'cellular',
      impaired: {
        for (final p in DeliveryPath.values)
          if (impaired(id, p)) p,
      },
    );
    for (final path in paths) {
      if (!valid(path)) continue;
      final parts = path == DeliveryPath.simplex
          ? [body]
          : GroupFrames.split(body);
      var submitted = true;
      for (final part in parts) {
        if (!await _sendSealed(id, path, part, () => valid(path))) {
          submitted = false;
          break;
        }
      }
      if (submitted) return true;
    }
    return false;
  }

  bool _groupAllowed(String id, String chat, [PrivateRoute? route]) =>
      ((route != PrivateRoute.briar &&
              route != PrivateRoute.session &&
              nostrGroups(id) &&
              _routeReady(id, PrivateRoute.nostr)) ||
          (route != PrivateRoute.nostr &&
              route != PrivateRoute.session &&
              _routeReady(id, PrivateRoute.briar))) &&
      _privateKnown(id) &&
      _configuredPrivate(id) &&
      _core.groupOf(chat) != null &&
      _core.chatOf(chat)?.vaultHidden != true;
  bool _groupReserve(String id, Msg m, [PrivateRoute? route]) =>
      _groupAllowed(id, m.chatId, route) && _core._currentRecipient(m, id);

  // Per recipient: -1 is an explicit SMP rejection, positive values are retry times.
  void _setGroupDeadline(Msg m, String id, int? at) {
    final raw = m['nostrGroupAt'];
    if (raw is! Map && at == null) return;
    final map = <String, Object?>{
      if (raw is Map) ...raw.cast<String, Object?>(),
    };
    if (at == null) {
      map.remove(id);
    } else {
      map[id] = at;
    }
    m.put('nostrGroupAt', map.isEmpty ? null : map);
  }

  bool _privateWaiting(String id, Msg m) => _privateDelay(id, m) > 0;

  int _privateDelay(String id, Msg m) {
    if (_alternate(id, m) != null) return 0;
    if (m.att != null) return _mediaDelay(id, m);
    final group = m.chatId != id;
    if (group && !_groupReserve(id, m)) return 0;
    final due =
        _nativeBriar(id)?.retries[m.id]?.at ?? _private[id]?.next[m.id]?.at;
    if (due != null) {
      if (!group &&
          available(id) &&
          !(m.privateSubmitted && _canUsePrivate(id))) {
        return 0;
      }
      return max(0, due - _retryClock.elapsedMilliseconds);
    }
    // A restart discards monotonic deadlines. Use the saved deadline only
    // for the original peer and never extend it on a network change.
    final saved = group ? _value(m, 'nostrGroupAt', id) : m['nostrRetryAt'];
    if (saved is! int ||
        (!group && m['privateSubmission'] != PrivateRoute.nostr.name) ||
        !_privateKnown(id)) {
      return 0;
    }
    final remaining = saved - now();
    return remaining > 0 &&
            remaining <= (30000 << _maxPrivateAttempts) + _retryJitter
        ? remaining
        : 0;
  }

  Future<bool> _tryPrivate(
    String id,
    Msg message,
    Map<String, Object?> body,
    bool Function() valid, {
    PrivateRoute? only,
    bool hedge = false,
  }) async {
    final window = only == PrivateRoute.nostr ? null : _nativeBriar(id);
    if (window != null &&
        message.chatId == id &&
        body['t'] == 'msg' &&
        body['g'] == null &&
        _core._canRelay(message) &&
        valid()) {
      final epoch = _epoch;
      final due = window.retries[message.id];
      if (due != null && due.at > _retryClock.elapsedMilliseconds) return true;
      final packet = await _core.buildPacket(_core.contactOf(id)!, body, true);
      bool allowed() =>
          epoch == _epoch && valid() && identical(window, _nativeBriar(id));
      if (!allowed()) return false;
      if (await window.relay(decodePacket(packet).payload)) {
        if (!allowed()) return false;
        if (window.retries.length >= 256) {
          window.retries.remove(window.retries.keys.first);
        }
        final attempts = min(6, (due?.attempts ?? 0) + 1);
        window.retries[message.id] = (
          at:
              _retryClock.elapsedMilliseconds +
              (30000 << attempts) +
              Random.secure().nextInt(10000),
          attempts: attempts,
        );
        message.remove('smpRejected');
        message.remove('nostrRetryAt');
        message['privateSubmission'] = PrivateRoute.briar.name;
        return true;
      }
    }
    final binding = _private[id];
    final group = message.chatId != id;
    if (binding == null ||
        body['t'] != 'msg' ||
        body['g'] != (group ? message.chatId : null) ||
        !_core._canRelay(message) ||
        !_configuredPrivate(id)) {
      return false;
    }
    if (only != null && !binding.link.routes.contains(only)) return false;
    final epoch = _epoch;
    bool current() =>
        epoch == _epoch &&
        (only == null || binding.link.routes.contains(only)) &&
        _configuredPrivate(id) &&
        (!group || only != null && _groupReserve(id, message, only)) &&
        identical(binding.link, _private[id]?.link) &&
        valid();
    if (!current()) return false;
    final due = binding.next[message.id];
    final time = _retryClock.elapsedMilliseconds;
    if (!hedge && due != null && time < due.at) return true;
    final sealed = await _core.buildPacket(_core.contactOf(id)!, body, true);
    if (!current()) return false;
    final route = await binding.link.submit(
      decodePacket(sealed).payload,
      current,
      reply: only,
      offset: due?.offset ?? 0,
    );
    if (route == null || !current()) return false;
    if (route == PrivateRoute.nostr) {
      _nostrAccepted++;
      if (only != null) binding.link.wakeNostr(recovery: true);
    }
    if (binding.next.length >= 256) {
      binding.next.remove(binding.next.keys.first);
    }
    final attempts = min(_maxPrivateAttempts, (due?.attempts ?? 0) + 1);
    final delay = (30000 << attempts) + Random.secure().nextInt(_retryJitter);
    if (group) {
      _setGroupDeadline(message, id, now() + delay);
      binding.link.wakeNostr(recovery: true);
    } else {
      message.remove('smpRejected');
      message['privateSubmission'] = route.name;
      message.put(
        'nostrRetryAt',
        route == PrivateRoute.nostr ? now() + delay : null,
      );
    }
    binding.next[message.id] = (
      at: _retryClock.elapsedMilliseconds + delay,
      attempts: attempts,
      offset: binding.link.routes.indexOf(route) + 1,
    );
    // Keep the persistent outbox entry. Only the authenticated receiver
    // can confirm after its database commit.
    return true;
  }

  void _readPrivate() {
    // The idle mailbox backoff can exceed the lifetime of an offer.
    // Briefly poll only the visible, unpaired contact or negotiating call.
    final clock = _retryClock.elapsedMilliseconds;
    final call = _core.state.call;
    final peer = call == null
        ? (!_background && clock < _previewUntil ? _callPreview : null)
        : (call.status == 'ringing' || call.status == 'connecting' ? call.peer : null);
    if (peer != null && clock >= _nextCallPoll && !available(peer) &&
        _core.rtc.allowed(peer) && _core.rtc._privateSignal(peer)) {
      _nextCallPoll = clock + 850;
      for (final inbox in _private[peer]!.link.inboxes) {
        inbox.wakeNostr();
      }
    }
    for (final id in _private.keys.toList()) {
      final binding = _private[id]!;
      if (!_configuredPrivate(id)) continue;
      for (final inbox in binding.link.inboxes) {
        if (inbox.beginPoll(
          _background,
          eligible: (route) => _routeReady(id, route),
        )) {
          fire(_pollPrivate(id, binding, inbox, _epoch));
        }
      }
    }
  }

  Future<void> _pollPrivate(
    String id,
    _PrivateBinding binding,
    PrivateRoutes inbox,
    int epoch,
  ) async {
    final link = binding.link;
    bool attached() =>
        !inbox.closed &&
        identical(binding, _private[id]) &&
        _configuredPrivate(id);
    bool current() => epoch == _epoch && attached();
    var online = false;
    try {
      for (final route in inbox.routes) {
        if (!current()) return;
        if (!_routeReady(id, route) || !inbox.due(route)) continue;
        try {
          bool allowed() => current() && _routeReady(id, route);
          await inbox.read(route, allowed, (bytes) async {
            String? saved, group;
            final accepted = await _core._relayInput(
              id,
              bytes,
              allowed,
              privateRoute: route,
              privateSaved: (mid, g) {
                saved = mid;
                group = g;
              },
            );
            if (!accepted || !current()) return false;
            if (saved == null) return true;
            final packet = await _core.buildPacket(_core.contactOf(id)!, {
              't': 'smpReceipt',
              'id': saved,
              'privateVia': route.name,
              'g': ?group,
            }, true);
            if (!current()) return false;
            final sent = await link.submit(
              decodePacket(packet).payload,
              allowed,
              reply: route,
            );
            if (sent == null && current()) await _ack(id, saved!, null);
            return true;
          });
          if (!current()) return;
          if (!allowed()) {
            binding.checked.remove(route);
            continue;
          }
          if (binding.failures.remove(route) != null) _core.state.touch();
          binding.checked[route] = _elapsed;
          online = true;
        } on Exception catch (error) {
          if (!current()) return;
          if (route == PrivateRoute.nostr) _nostrReadErrors++;
          inbox.readFailed(route);
          binding.checked.remove(route);
          final reason = route == PrivateRoute.nostr
              ? nostrFailureLabel(error)
              : '';
          final issue = reason.isEmpty ? route.name : '${route.name} ($reason)';
          if (binding.failures[route] != issue) {
            binding.failures[route] = issue;
            _core.state.touch();
          }
          diagLog(
            'private route ${route.name} unavailable ${error.runtimeType}',
          );
        }
      }
      if (!current()) return;
      if (online &&
          current() &&
          _core.state.outbox.values.any(
            (m) =>
                _automatic(m) &&
                (m.undelivered?.contains(id) ?? false) &&
                (m.chatId == id || _groupReserve(id, m)) &&
                (_core._canRelay(m) || _mediaCandidate(id, m)) &&
                !pending(m, id) &&
                !_privateWaiting(id, m),
          )) {
        _core.resendFor(id);
      }
    } finally {
      if (inbox.endPoll(online && current(), superseded: epoch != _epoch) &&
          attached() &&
          _maintain &&
          !_offlineIdle) {
        fire(sync());
      }
    }
  }
}

class _PrivateBinding {
  _PrivateBinding(this.ik, this.link, this.groups, this.media);
  bool media;
  bool groups;
  final String ik;
  final PrivateRoutes link;
  final failures = <PrivateRoute, String>{};
  String get issues => link.routes
      .map((route) => failures[route])
      .whereType<String>()
      .join(' · ');
  final checked = <PrivateRoute, int>{};
  final next = <String, ({int at, int attempts, int offset})>{};
}
