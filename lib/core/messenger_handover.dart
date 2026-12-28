part of 'messenger_core.dart';

// Match LoraFragments.BODY * MAX_FRAGMENTS, including the mesh header.
const _radioLimit = 225 * 16;
const _recentRadio = 30 * 60 * 1000;

extension _Handover on _Base {
  // A local, durable routing constraint. Never copy it into a wire body:
  // a recipient cannot set or relax the policy for our outbox.
  bool _requiresTor(Msg m) =>
      state.settings.maximum || m['torRequired'] == true;
  bool _heldForTor(Msg m) =>
      !state.settings.maximum && m['torRequired'] == true;

  Future<void> _pinTorOutbox() async {
    // Stamp the whole snapshot before yielding to a worker or a late ACK.
    // Retry an earlier failed write on the next profile change.
    final pending = state.outbox.values.where((m) => !m.unsent).toList();
    for (final m in pending) {
      m['torRequired'] = true;
    }
    for (final u in unsends) {
      u['torRequired'] = true;
    }
    if (unsends.isNotEmpty) await _saveWithdrawals();
    for (final m in pending) {
      if (!m.unsent && identical(state.outbox[m.id], m)) await persistMsg(m);
    }
  }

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

  Future<void> _checkPeerAddresses() async {
    final session = _delivery;
    final generation = internet.generation;
    final snapshot = {
      for (final links in _peers.values)
        for (final link in links) link: ?link.boundAddress,
    };
    if (snapshot.isEmpty) return;
    try {
      final addresses = await DirectPeer.addresses();
      if (session.closed || generation != internet.generation) return;
      for (final entry in snapshot.entries) {
        if (entry.key.boundAddress == entry.value &&
            !addresses.contains(entry.value)) {
          entry.key.close();
        }
      }
    } on SocketException {
      // An interface enumeration failure does not prove a link was lost.
    }
  }

  void _routesChanged() {
    _directChat.close();
    _stopRelays();
    if (Platform.isAndroid || relayDial != null) _scheduleRelays();
    if (internet.radioOnly) {
      _stopPeers();
    } else if (_peers.isNotEmpty) {
      fire(_checkPeerAddresses());
    }
    state.touch();
    _considerRadio();
    _resumeRadioAttempts();
  }

  // A station returning is not evidence that every peer is reachable.
  // The serverless sender can try a confirmed peer for the first time.
  // Limit each station wake to one eligible text, even without radio history.
  bool _radioCandidate(Contact peer) => _directDelivery
      ? !state.settings.nearbyOff && !state.settings.directMesh
      : _recent(peer);

  void _considerRadio() {
    final q = _delivery;
    if (q.closed ||
        q.radioGrace != null ||
        !_hasRadio ||
        state.outbox.isEmpty) {
      return;
    }
    void checkQueue({required bool defer}) {
      q.radioGrace = null;
      int? delay;
      if (q.closed || !_hasRadio) return;
      final rows =
          state.outbox.values
              .where(
                (m) =>
                    m.waiting &&
                    !_requiresTor(m) &&
                    _canRelay(m) &&
                    !mobile.allOff &&
                    !_suspendTraffic &&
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
              !_radioCandidate(c) ||
              _reachable(id) ||
              mobile._privateWaiting(id, m) ||
              q.active.contains(id)) {
            continue;
          }
          final remaining = tm('resend') - (now() - (q.radioAt[id] ?? 0));
          if (remaining > 0) {
            if (defer && _directDelivery) {
              delay = min(delay ?? tm('resend'), remaining);
            }
            continue;
          }
          resendFor(id, radio: true);
          return;
        }
      }
      // A brief outage may end before the resend limit expires. Preserve
      // that wake once and recheck all permissions, routes and queue state.
      if (delay != null) {
        q.radioGrace = Timer(
          Duration(milliseconds: delay),
          () => checkQueue(defer: false),
        );
      }
    }

    q.radioGrace = Timer(
      Duration(milliseconds: tm('radioGrace')),
      () => checkQueue(defer: true),
    );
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
    if (peer == null || peer.conflict || mobile.allOff || _suspendTraffic) {
      return txFail;
    }
    final profileAtStart = state.settings.profile;
    bool active() =>
        profileAtStart == state.settings.profile &&
        !_heldForTor(m) &&
        !_suspendTraffic &&
        !mobile.allOff &&
        !m.unsent &&
        _currentRecipient(m, rid) &&
        !session.closed &&
        identical(contactOf(rid), peer) &&
        !truthy(peer.request);
    final text = body['t'] == 'msg';
    final relay = text && _canRelay(m);
    bool alternativeAvailable() => !internet.radioOnly && _direct(rid);

    final radioBody = text && peer['savedV1'] == true
        ? <String, Object?>{...body, 'savedV1': true}
        : body;
    Uint8List? compact;
    Future<TxResult> byRadio({Set<String> failed = const {}}) async {
      bool newPath() {
        final link = _localLink(rid);
        return !internet.radioOnly &&
            link != null &&
            !failed.contains('${link.node}/${link.medium}');
      }

      if (state.settings.maximum ||
          !active() ||
          !text ||
          (!relay && automatic)) {
        return txFail;
      }
      if (automatic &&
          (!peer.cardAck ||
              m.retryPaused ||
              m['manualRetryOnly'] == true ||
              mobile._privateWaiting(rid, m))) {
        return txFail;
      }
      final packet = await buildPacket(peer, radioBody, peer.cardAck);
      compact = packet;
      if (!active() || packet.length > _radioLimit) return txFail;
      if (newPath() ||
          state.settings.maximum ||
          m.retryPaused ||
          !(m.undelivered?.contains(rid) ?? false) ||
          mobile.pending(m, rid)) {
        return txFail;
      }
      final key = pktId(packet);
      session.radioAt[rid] = now();
      session.radioAttempts[key] = newPath;
      try {
        final result = await transmit(packet, null, 'radio');
        if (result.ok) m['deliveryRoute'] = 'radio';
        return result;
      } finally {
        session.radioAttempts.remove(key);
      }
    }

    // A missing hop ACK is ambiguous. Probe only a timed-out direct
    // transmission, never an explicit rejection or a queued SMP upload.
    Future<TxResult> direct(Uint8List bytes, int timeout, String node) async {
      var expired = false;
      final sent = await transmit(bytes, timeout, node, () => expired = true);
      final key = 'm/${m.id}';
      final proof = session.saved[(rid, key)];
      if (!expired ||
          !text ||
          proof == null ||
          !active() ||
          internet.radioOnly ||
          m.retryPaused ||
          _localLink(rid)?.node != node) {
        return sent;
      }
      if (!proof.isCompleted) fire(_askSaved(peer, key, proof));
      final confirmed = await proof.future.timeout(
        Duration(milliseconds: min(1500, tm('localAck'))),
        onTimeout: () => false,
      );
      if (!confirmed || !active() || peer.conflict || !consented(peer)) {
        return sent;
      }
      return (ok: true, hops: null, error: false);
    }

    if (!active()) return txFail;
    if (internet.radioOnly) return byRadio();
    if (relay && (mobile.selected(rid) || mobile._canUsePrivate(rid))) {
      final hedge = mobile._alternate(rid, m);
      bool valid() =>
          active() &&
          !m.retryPaused &&
          m['manualRetryOnly'] != true &&
          (m.undelivered?.contains(rid) ?? false);
      if (mobile.pending(m, rid) && !mobile.offline) return txFail;
      // A stale LAN neighbor can wake the queue. Try only a real local
      // hop during an outstanding reserve deadline, never a new SMP upload.
      final waitForReserve = automatic && mobile._privateWaiting(rid, m);
      final tried = <String>{};
      // A paired Performance chat may use a known direct hop first. Keep
      // the original id and never race an outstanding relay submission.
      if (hedge == null &&
          (state.settings.profile == SecurityProfile.performance ||
              (waitForReserve && !state.settings.maximum)) &&
          valid() &&
          !mobile.pending(m, rid) &&
          !state.settings.nearbyOff) {
        final n = _localLink(rid);
        if (n != null) {
          tried.add('${n.node}/${n.medium}');
          final packet = await buildPacket(peer, body);
          if (!valid()) return txFail;
          final sent = await direct(packet, tm('localAck'), n.node);
          if (sent.ok) {
            m['deliveryRoute'] = const {'ble', 'l2cap'}.contains(n.medium)
                ? 'bluetooth'
                : 'localWifi';
            return sent;
          }
        }
      }
      // Only a storage receipt on the authenticated data channel is final.
      // No existing connection means an immediate return to normal SMP.
      if (!_requiresTor(m) &&
          hedge == null &&
          !waitForReserve &&
          valid() &&
          !mobile.pending(m, rid)) {
        try {
          if (await _directChat.trySend(rid, m, body, valid)) {
            if (!valid()) return txFail;
            m['deliveryRoute'] = 'p2p';
            m['viaInternet'] = true;
            if (m.chatId != rid) {
              final prior = m['groupRoutes'];
              m['groupRoutes'] = {
                if (prior is Map) ...prior,
                rid: {'route': 'p2p'},
              };
            }
            final proof = session.saved[(rid, 'm/${m.id}')];
            if (proof != null && !proof.isCompleted) proof.complete(true);
            return (ok: true, hops: null, error: false);
          }
        } on Exception {
          // A failed attempt can still be submitted under the same message id.
        }
        if (!valid()) return txFail;
      }
      if (waitForReserve || (automatic && mobile._privateWaiting(rid, m))) {
        return txFail;
      }
      final group = m.chatId != rid;
      final rejected = group
          ? mobile._value(m, 'nostrGroupAt', rid) == -1
          : m['smpRejected'] == true;
      final epoch = mobile._epoch;
      final order = hedge == null
          ? mobile.ranked(
              rid,
              m,
              rejected: rejected ? DeliveryPath.simplex : null,
            )
          : [hedge];
      if (hedge != null) {
        m['hedged'] = true;
        await persistMsg(m);
      }
      for (final (index, path) in order.indexed) {
        bool current() =>
            valid() &&
            epoch == mobile._epoch &&
            mobile.eligible(rid, path, message: m);
        if (!valid() ||
            epoch != mobile._epoch ||
            (hedge == null && mobile.pending(m, rid))) {
          return txFail;
        }
        if (!current()) continue;
        mobile._attempt(rid, m, path, hedge != null || index > 0 || rejected);
        if (path == DeliveryPath.simplex) {
          try {
            await mobile._post(rid, body, message: m, needed: current);
          } on SxException {
            // No lane accepted the upload.
          }
          if (!valid() || epoch != mobile._epoch) return txFail;
          if (mobile.pending(m, rid)) {
            await mobile._arm(rid, m, path);
            return txFail;
          }
        } else {
          final kind = path == DeliveryPath.nostr
              ? PrivateRoute.nostr
              : PrivateRoute.briar;
          if (await mobile._tryPrivate(
            rid,
            m,
            body,
            current,
            only: kind,
            hedge: hedge != null,
          )) {
            if (current()) await mobile._arm(rid, m, path);
            return txFail;
          }
        }
        mobile._speed.failed(rid, m.id, path, mobile._elapsed);
      }
      if (hedge != null || epoch != mobile._epoch) return txFail;
      if (!valid() || internet.radioOnly) return txFail;
      if (state.settings.maximum) return txFail;
      for (var i = 0; i < 2 && valid(); i++) {
        final n = _localLink(rid);
        if (n == null || !tried.add('${n.node}/${n.medium}')) break;
        final local = await buildPacket(peer, body);
        if (!valid()) return txFail;
        final sent = await direct(local, tm('localAck'), n.node);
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
      if (valid() &&
          _hasRadio &&
          !mobile.pending(m, rid) &&
          (m['smpVia'] is! Map ||
              !(m['smpVia'] as Map).containsKey(rid) ||
              now() - (session.radioAt[rid] ?? 0) > 120000)) {
        // Keep the same cancellation and size checks as a radio-first send.
        return byRadio(failed: tried);
      }
      // Only a Signal-authenticated Messenger receipt confirms delivery.
      return txFail;
    }
    if (state.settings.maximum) return txFail;
    final startOnRadio =
        (radio && !_reachable(rid)) ||
        (!automatic &&
            text &&
            _hasRadio &&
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
    bool usedMesh = false;
    bool usedRadio = startOnRadio;
    // At most two direct paths and one attempt per other transport.
    for (int pass = 0; pass < 5 && active(); pass++) {
      final local = _localLink(rid);
      if (local != null &&
          tried.length < 2 &&
          tried.add('${local.node}/${local.medium}')) {
        final medium = local.medium;
        final timeout = tm('ack');
        result = await direct(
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
      if (!automatic && !usedMesh && tried.isEmpty) {
        usedMesh = true;
        result = await transmit(packet, null, 'local');
        if (result.ok) return result;
        continue;
      }
      if (!automatic && text && !usedRadio && tried.isEmpty && _hasRadio) {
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
