part of 'messenger_core.dart';

extension _PrivateDelivery on MobileFallback {
  bool _eligiblePrivate(String id, {bool tor = false}) =>
      _allowed &&
      !offline &&
      privateTransportAllowed(
        maximum: _core.state.settings.maximum,
        torSmp: _tor,
        onion: briarTor,
        ready: torReady,
        viaTor: tor,
      ) &&
      !_core.state.insecureStorage &&
      !_core.mesh.devCrypto &&
      _core.chatOf(id)?.vaultHidden != true &&
      _known(id) &&
      _core.contactOf(id)?.identityVerified == true;

  BriarWindow? _nativeBriar(String id) {
    if (!_brambleConsent) return null;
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
        _eligiblePrivate(
          id,
          tor: r.link is NativeRouteSet && (r.link as NativeRouteSet).viaTor,
        );
  }

  static const _maxPrivateAttempts = 6;
  static const _retryJitter = 10000;

  bool _groupAllowed(String id, String chat) =>
      nostrGroups(id) &&
      selected(id) &&
      _configuredPrivate(id) &&
      _core.groupOf(chat) != null &&
      _core.chatOf(chat)?.vaultHidden != true;
  bool _groupReserve(String id, Msg m) =>
      _groupAllowed(id, m.chatId) && _core._currentRecipient(m, id);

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
        !selected(id)) {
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
    bool Function() valid,
  ) async {
    final window = _nativeBriar(id);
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
    final epoch = _epoch;
    bool current() =>
        epoch == _epoch &&
        _configuredPrivate(id) &&
        (!group || _groupReserve(id, message)) &&
        identical(binding.link, _private[id]?.link) &&
        valid();
    if (!current()) return false;
    final due = binding.next[message.id];
    final time = _retryClock.elapsedMilliseconds;
    if (due != null && time < due.at) return true;
    final sealed = await _core.buildPacket(_core.contactOf(id)!, body, true);
    if (!current()) return false;
    final route = await binding.link.submit(
      decodePacket(sealed).payload,
      current,
      reply: group ? PrivateRoute.nostr : null,
      offset: due?.offset ?? 0,
    );
    if (route == null || !current()) return false;
    if (route == PrivateRoute.nostr) _nostrAccepted++;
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
    for (final id in _private.keys.toList()) {
      final binding = _private[id]!;
      if (!_configuredPrivate(id) || !binding.link.beginPoll(_background)) {
        continue;
      }
      fire(_pollPrivate(id, binding, _epoch));
    }
  }

  Future<void> _pollPrivate(
    String id,
    _PrivateBinding binding,
    int epoch,
  ) async {
    final link = binding.link;
    bool attached() =>
        identical(binding, _private[id]) && _configuredPrivate(id);
    bool current() => epoch == _epoch && attached();
    final failed = <String>[];
    var online = false;
    try {
      for (final route in link.routes) {
        if (!current()) return;
        if (!link.due(route)) {
          if (binding.issues.contains(route.name)) failed.add(route.name);
          continue;
        }
        try {
          await link.read(route, current, (bytes) async {
            String? saved, group;
            final accepted = await _core._relayInput(
              id,
              bytes,
              current,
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
              current,
              reply: route,
            );
            if (sent == null && current()) await _ack(id, saved!, null);
            return true;
          });
          online = true;
        } on Exception catch (error) {
          if (!current()) return;
          if (route == PrivateRoute.nostr) _nostrReadErrors++;
          link.readFailed(route);
          failed.add(route.name);
          diagLog(
            'private route ${route.name} unavailable ${error.runtimeType}',
          );
        }
      }
      if (!current()) return;
      final issues = failed.join(' · ');
      if (issues != binding.issues) {
        binding.issues = issues;
        _core.state.touch();
      }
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
      if (link.endPoll(online && current()) &&
          attached() &&
          _allowed &&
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
  String issues = '';
  final next = <String, ({int at, int attempts, int offset})>{};
}
