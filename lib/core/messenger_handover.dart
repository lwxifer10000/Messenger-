part of 'messenger_core.dart';

// Match LoraFragments.BODY * MAX_FRAGMENTS, including the mesh header.
const _radioLimit = 225 * 16;
const _recentRadio = 30 * 60 * 1000;

extension _Handover on _Base {
  Neighbor? _localLink(String id) {
    if (internet.radioOnly) return null;
    final n = neighborOf(id, nodeOf(id));
    return n == null ||
            n.bridge ||
            n.medium == 'lora' ||
            bridges.contains(n.node)
        ? null
        : n;
  }

  void _releaseHop(String via) {
    // End only attempts tied to the lost first hop. A late ACK cannot
    // complete a replacement attempt, which always uses a new packet ID.
    // After an ACK, file checks can still be waiting for a storage reply.
    for (final check in _delivery.checks.values) {
      if (check.via == via && !check.answer.isCompleted) {
        check.answer.complete(null);
      }
    }
    for (final e in _firstHops.entries.toList()) {
      if (e.value == via) settle(e.key, txFail);
    }
  }

  // Release only the packet whose recipient has a usable faster path.
  // An unrelated neighbor must not interrupt a slow radio transmission.
  void _resumeRadioAttempts() {
    if (_delivery.closed || internet.radioOnly) return;
    for (final attempt in _delivery.radioAttempts.entries.toList()) {
      if (attempt.value()) settle(attempt.key, txFail);
    }
  }

  bool get _hasRadio => state.neighbors.any((n) => n.lora);
  bool _recent(Contact c) {
    final age = now() - c.loraAt;
    return c.loraAt > 0 && age >= 0 && age < _recentRadio;
  }

  void _routesChanged() {
    state.touch();
    final online = internet.onlineContacts;
    if (_delivery.online.any((id) => !online.contains(id))) _considerRadio();
    _delivery.online = online;
    _resumeRadioAttempts();
  }

  // A station returning is not evidence that every peer is reachable.
  // Allow one recent, confirmed contact one queued text after a grace period.
  void _considerRadio() {
    final q = _delivery;
    if (q.closed ||
        q.radioGrace != null ||
        !_hasRadio ||
        state.outbox.isEmpty) {
      return;
    }
    q.radioGrace = Timer(Duration(milliseconds: tm('radioGrace')), () {
      q.radioGrace = null;
      if (q.closed || !_hasRadio) return;
      final rows =
          state.outbox.values
              .where(
                (m) =>
                    m.waiting &&
                    _canRelay(m) &&
                    !m.unsent &&
                    !m.retryPaused &&
                    m['manualRetryOnly'] != true,
              )
              .toList()
            ..sort((a, b) => a.ts.compareTo(b.ts));
      for (final m in rows) {
        for (final id in (m.undelivered ?? const []).whereType<String>()) {
          final c = contactOf(id);
          if (c == null ||
              !c.cardAck ||
              truthy(c.request) ||
              !_recent(c) ||
              _reachable(id) ||
              q.active.contains(id) ||
              now() - (q.radioAt[id] ?? 0) < tm('resend')) {
            continue;
          }
          resendFor(id, radio: true);
          return;
        }
      }
    });
  }

  Future<TxResult> _routeMessage(
    Msg m,
    String rid,
    Map<String, Object?> body, {
    required bool radio,
    required bool automatic,
  }) async {
    final session = _delivery;
    final peer = contactOf(rid);
    if (peer == null) return txFail;
    bool active() =>
        !m.unsent &&
        !session.closed &&
        identical(contactOf(rid), peer) &&
        !truthy(peer.request);
    final text = body['t'] == 'msg';
    final relay = text && _canRelay(m);
    bool alternativeAvailable() =>
        !internet.radioOnly && (_direct(rid) || (relay && _online(rid)));

    Uint8List? compact;
    Future<TxResult> byRadio() async {
      if (!active() || !text || (!relay && automatic)) return txFail;
      if (automatic &&
          (!peer.cardAck || m.retryPaused || m['manualRetryOnly'] == true)) {
        return txFail;
      }
      final packet = await buildPacket(peer, body, peer.cardAck);
      compact = packet;
      if (!active() || packet.length > _radioLimit) return txFail;
      if (alternativeAvailable()) return txFail;
      final key = pktId(packet);
      session.radioAt[rid] = now();
      session.radioAttempts[key] = alternativeAvailable;
      try {
        final result = await transmit(packet, null, 'radio');
        if (result.ok) m['deliveryRoute'] = 'radio';
        return result;
      } finally {
        session.radioAttempts.remove(key);
      }
    }

    if (internet.radioOnly) return byRadio();
    if (relay && mobile.available(rid)) {
      // Only Messenger text can be queued on SMP. Never mirror a successful
      // local transmission or interfere with the dedicated LoRa-only mode.
      bool valid() =>
          active() &&
          !m.retryPaused &&
          m['manualRetryOnly'] != true &&
          (m.undelivered?.contains(rid) ?? false);
      final tried = <String>{};
      for (var i = 0; i < 2 && valid(); i++) {
        final n = _localLink(rid);
        if (n == null || !tried.add('${n.node}/${n.medium}')) break;
        final local = await buildPacket(peer, body);
        if (!valid()) return txFail;
        final sent = await transmit(local, tm('localAck'), n.node);
        if (sent.ok) {
          m['deliveryRoute'] = const {'ble', 'l2cap'}.contains(n.medium)
              ? 'bluetooth'
              : 'localWifi';
          return sent;
        }
      }
      if (valid() &&
          state.neighbors.any(
            (n) => !n.lora && !tried.contains('${n.node}/${n.medium}'),
          )) {
        final local = await buildPacket(peer, body);
        if (!valid()) return txFail;
        final sent = await transmit(local, tm('localAck'), 'local');
        if (sent.ok) return sent;
      }
      if (valid() && _hasRadio && !mobile.pending(m, rid)) {
        final small = await buildPacket(peer, body, peer.cardAck);
        if (valid() && small.length <= _radioLimit) {
          session.radioAt[rid] = now();
          final sent = await transmit(small, null, 'radio');
          if (sent.ok) {
            m['deliveryRoute'] = 'radio';
            return sent;
          }
        }
      }
      if (!valid() || internet.radioOnly) return txFail;
      if (!mobile.pending(m, rid)) {
        // The automatic MQTT preset has live, measured peer presence.
        // Fall through to the store-and-forward route if nobody confirms.
        final automaticMqtt = _online(rid) && internet.automatic(rid);
        if (automaticMqtt) {
          final packet = await buildPacket(peer, body, true);
          if (!valid()) return txFail;
          final sent = await _sendInternet(rid, packet);
          if (sent.ok) {
            m['deliveryRoute'] = internet.path.name;
            m['viaInternet'] = true;
            return sent;
          }
        }
        try {
          await mobile._post(rid, body, message: m);
        } catch (_) {
          // A manually configured relay may still work if SMP rejected the send.
          if (automaticMqtt ||
              !valid() ||
              !_online(rid) ||
              mobile.pending(m, rid)) {
            rethrow;
          }
          final packet = await buildPacket(peer, body);
          if (!valid()) return txFail;
          final sent = await _sendInternet(rid, packet);
          if (sent.ok) {
            m['deliveryRoute'] = internet.path.name;
            m['viaInternet'] = true;
            return sent;
          }
        }
      }
      // Broker acceptance is not a delivery receipt. Keep the same message
      // in the durable outbox until a Signal-authenticated ACK arrives.
      return txFail;
    }
    bool switching() =>
        relay &&
        (internet.status(rid) == RelayStatus.switching ||
            internet.status(rid) == RelayStatus.connecting);
    final startOnRadio =
        (radio && !_reachable(rid)) ||
        (!automatic &&
            text &&
            !switching() &&
            _hasRadio &&
            !(relay && _online(rid)) &&
            !state.neighbors.any((n) => !n.lora));
    if (startOnRadio) {
      final result = await byRadio();
      if (result.ok ||
          !active() ||
          !alternativeAvailable() ||
          compact == null) {
        return result;
      }
    }

    // Keep the original encrypted body for a relay attempt. Only the radio
    // needs a compact descriptor without avatar or profile updates.
    final packet = compact == null
        ? await buildPacket(peer, body)
        : _freshPacket(compact!);
    if (!active()) return txFail;
    TxResult result = txFail;
    final tried = <String>{};
    bool usedRelay = false;
    bool usedMesh = false;
    bool usedRadio = startOnRadio;
    // At most two direct paths and one attempt per other transport.
    for (int pass = 0; pass < 5 && active(); pass++) {
      final local = _localLink(rid);
      if (local != null &&
          tried.length < 2 &&
          tried.add('${local.node}/${local.medium}')) {
        final medium = local.medium;
        final fast = relay && _online(rid);
        final timeout = fast ? min(tm('ack'), tm('localAck')) : tm('ack');
        result = await transmit(
          pass == 0 ? packet : _freshPacket(packet),
          timeout,
          local.node,
        );
        if (result.ok) {
          m['deliveryRoute'] = switch (medium) {
            'ble' || 'l2cap' => 'bluetooth',
            'wifi-aware' || 'wifi-direct' || 'lan' => 'localWifi',
            _ => 'local',
          };
          return result;
        }
        continue;
      }
      if (relay && !usedRelay && _online(rid)) {
        usedRelay = true;
        final path = internet.path;
        result = await _sendInternet(rid, packet);
        if (result.ok) {
          m['viaInternet'] = true;
          m['deliveryRoute'] = path.name;
          return result;
        }
        continue;
      }
      if (!automatic &&
          !usedMesh &&
          tried.isEmpty &&
          (!usedRelay || state.neighbors.any((n) => !n.lora))) {
        usedMesh = true;
        result = await transmit(packet, null, 'local');
        if (result.ok) return result;
        continue;
      }
      if (!automatic &&
          text &&
          !usedRadio &&
          !usedRelay &&
          tried.isEmpty &&
          _hasRadio &&
          !switching()) {
        usedRadio = true;
        result = await byRadio();
        if (result.ok || !alternativeAvailable()) return result;
        continue;
      }
      break;
    }
    if (!active() || automatic || usedRadio || !text || !_hasRadio) {
      return result;
    }
    // In-flight failures give Android time to rebind an opted-in relay.
    // The failed attempt stays in the outbox until a compatible path wakes it.
    if (_recent(peer) && relay) _considerRadio();
    return result;
  }

  Uint8List _freshPacket(Uint8List original) {
    final packet = decodePacket(original);
    return encodePacket(
      type: packet.type,
      dest: packet.dest,
      payload: packet.payload,
    );
  }
}
