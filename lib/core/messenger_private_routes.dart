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

  bool _canUsePrivate(String id) {
    final r = _private[id];
    return r != null &&
        r.ik == _core.contactOf(id)?.ik &&
        _eligiblePrivate(
          id,
          tor: r.link is NativeRouteSet && (r.link as NativeRouteSet).viaTor,
        );
  }

  bool _privateWaiting(String id, String mid) =>
      (_private[id]?.next[mid]?.at ?? 0) > _retryClock.elapsedMilliseconds;

  Future<bool> _tryPrivate(
    String id,
    Msg message,
    Map<String, Object?> body,
    bool Function() valid,
  ) async {
    final binding = _private[id];
    if (binding == null ||
        message.chatId != id ||
        body['t'] != 'msg' ||
        !_canUsePrivate(id)) {
      return false;
    }
    final epoch = _epoch;
    bool current() =>
        epoch == _epoch &&
        _canUsePrivate(id) &&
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
      offset: due?.offset ?? 0,
    );
    if (route == null || !current()) return false;
    if (binding.next.length >= 256) {
      binding.next.remove(binding.next.keys.first);
    }
    final attempts = min(6, (due?.attempts ?? 0) + 1);
    message['privateSubmission'] = route.name;
    binding.next[message.id] = (
      at:
          _retryClock.elapsedMilliseconds +
          (30000 << attempts) +
          Random.secure().nextInt(10000),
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
      if (!_canUsePrivate(id) || !binding.link.beginPoll(_background)) continue;
      fire(_pollPrivate(id, binding, _epoch));
    }
  }

  Future<void> _pollPrivate(
    String id,
    _PrivateBinding binding,
    int epoch,
  ) async {
    final link = binding.link;
    bool current() =>
        epoch == _epoch &&
        identical(binding, _private[id]) &&
        _canUsePrivate(id);
    final failed = <String>[];
    var online = false;
    try {
      for (final route in link.routes) {
        if (!current()) return;
        try {
          await link.read(route, current, (bytes) async {
            String? saved;
            final accepted = await _core._relayInput(
              id,
              bytes,
              current,
              privateRoute: route,
              privateSaved: (mid) => saved = mid,
            );
            if (!accepted || !current()) return false;
            if (saved == null) return true;
            final packet = await _core.buildPacket(_core.contactOf(id)!, {
              't': 'smpReceipt',
              'id': saved,
              'privateVia': route.name,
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
                m.chatId == id &&
                m.waiting &&
                !m.retryPaused &&
                m['manualRetryOnly'] != true &&
                _core._canRelay(m) &&
                !pending(m, id) &&
                (binding.next[m.id]?.at ?? 0) <=
                    _retryClock.elapsedMilliseconds,
          )) {
        _core.resendFor(id);
      }
    } finally {
      link.endPoll(online);
    }
  }
}

class _PrivateBinding {
  _PrivateBinding(this.ik, this.link);
  final String ik;
  final PrivateRoutes link;
  String issues = '';
  final next = <String, ({int at, int attempts, int offset})>{};
}
