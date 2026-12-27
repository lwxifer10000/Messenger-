part of 'messenger_core.dart';

// A transport ACK can precede both decryption and the database commit.
// Only the authenticated peer can finish its own pending operation.
extension _SavedDelivery on _Base {
  // Recover only received rows left behind by older versions after a local
  // chat deletion. A deleted conversation with no new messages stays deleted.
  Future<void> _recoverUnlistedChats() async {
    final q = _delivery;
    for (final id in state.contacts.keys.toList()) {
      if (q.closed) return;
      final peer = contactOf(id);
      if (peer == null || !consented(peer) || chatOf(id) != null) continue;
      try {
        final rows = (await db.msgs(id))
            .where(
              (row) =>
                  row['from'] == id &&
                  row['chatId'] == id &&
                  row['status'] == 'received' &&
                  row['reaction'] == null &&
                  row['unsent'] != true,
            )
            .toList();
        if (q.closed ||
            rows.isEmpty ||
            !identical(contactOf(id), peer) ||
            chatOf(id) != null ||
            !consented(peer)) {
          continue;
        }
        final chat = ensureChat(id, 'direct', peer.name);
        _restoreMessagePreview(chat, rows);
        chat.unread = rows.length;
        await persistChat(chat);
      } catch (_) {
        diagLog('unlisted chat recovery failed');
      }
    }
  }

  Future<void> _resolveSaved(
    String peer,
    Object? key, {
    String? receiptVia,
  }) async {
    if (key is! String) return;
    final session = _delivery;
    final wait = session.saved[(peer, key)];
    // A successful waiter also advances fanout. Keep it pending on disk
    // failure so a replay can commit the receipt before the queue changes.
    await _storeSaved(peer, key, receiptVia);
    // Private mailboxes can deliver the proof after the initial waiter timed out.
    if (!session.closed && key.startsWith('g/')) {
      final chat = chatOf(key.substring(2));
      if (chat != null &&
          chat.type == 'group' &&
          chat['owner'] == me.id &&
          !_rosterKnown(chat, peer) &&
          chat.members?.contains(peer) == true &&
          contactOf(peer)?.conflict == false) {
        await _confirmRoster(chat, peer);
        if (wait == null && !session.closed) resendFor(peer);
      }
    }
    if (!session.closed && wait != null && !wait.isCompleted) {
      wait.complete(true);
    }
  }

  Future<void> _storeSaved(String peer, String key, String? receiptVia) async {
    // A genuine receipt may arrive after the transport timeout or after
    // restart. Do not lose it just because the per-attempt timer expired.
    if (_delivery.closed || !key.startsWith('m/')) return;
    final id = key.substring(2);
    if (!_msgWireId(id)) return;
    final msg = state.outbox[id];
    if (msg == null ||
        msg.from != 'me' ||
        msg.unsent ||
        msg.att != null ||
        msg.text == null ||
        msg['manualRetryOnly'] == true ||
        !(msg.undelivered?.contains(peer) ?? false)) {
      return;
    }
    await _commitReceipt(
      msg,
      peer,
      relayReceipt: receiptVia,
      route: receiptVia == null ? null : 'mqttRelay',
    );
    _delivery.savedReceipts++;
  }

  Future<void> _confirmSaved(
    Contact peer,
    String key, {
    SealedLink? reply,
  }) async {
    final session = _delivery;
    if (session.closed || !consented(peer) || peer.conflict) return;
    if (reply != null &&
        await _peerSend(
          peer,
          {'t': 'savedV1', 'key': key},
          () => !session.closed,
          selected: reply,
        )) {
      return;
    }
    final local = fromLora ? null : _localLink(peer.id);
    final via = fromLora ? 'radio' : local?.node;
    final packet = await buildPacket(peer, {'t': 'savedV1', 'key': key}, true);
    if (!session.closed &&
        identical(contactOf(peer.id), peer) &&
        consented(peer) &&
        !peer.conflict) {
      final result = await transmit(packet, null, via);
      // A stale local first hop is not a storage failure. Build a fresh
      // Signal packet on a new direct route, never replay a consumed key.
      if (!result.ok &&
          local != null &&
          !session.closed &&
          identical(contactOf(peer.id), peer) &&
          consented(peer) &&
          !peer.conflict &&
          !internet.radioOnly) {
        final next = _localLink(peer.id);
        if (next == null) return;
        final retry = await buildPacket(peer, {
          't': 'savedV1',
          'key': key,
        }, true);
        if (!session.closed &&
            identical(contactOf(peer.id), peer) &&
            consented(peer) &&
            !peer.conflict &&
            _localLink(peer.id)?.node == next.node) {
          await transmit(retry, tm('localAck'), next.node);
        }
      }
    }
  }

  // Query only an outstanding local delivery. An ACK to this request never
  // resolves the waiter. The original, authenticated savedV1 reply does.
  Future<void> _askSaved(Contact peer, String key, Completer<bool> done) async {
    final session = _delivery;
    final hop = _localLink(peer.id);
    if (hop == null || !key.startsWith('m/')) return;
    bool valid() =>
        !session.closed &&
        !done.isCompleted &&
        !internet.radioOnly &&
        !state.settings.nearbyOff &&
        state.outbox[key.substring(2)]?.retryPaused == false &&
        identical(session.saved[(peer.id, key)], done) &&
        identical(contactOf(peer.id), peer) &&
        consented(peer) &&
        !peer.conflict &&
        _localLink(peer.id)?.node == hop.node &&
        state.outbox[key.substring(2)]?.undelivered?.contains(peer.id) == true;
    if (!valid()) return;
    final packet = await buildPacket(peer, {
      't': 'savedCheckV1',
      'id': key.substring(2),
    }, true);
    if (valid()) {
      session.localChecks++;
      await transmit(packet, tm('localAck'), hop.node);
    }
  }

  Future<TxResult> _withSaved(
    Contact peer,
    String key,
    Future<TxResult> Function() send, {
    required bool Function() active,
    bool retry = false,
    bool probe = true,
    SealedLink? connection,
  }) async {
    final q = _delivery;
    final k = (peer.id, key);
    if (q.saved.containsKey(k)) return txFail;
    final done = q.saved[k] = Completer<bool>();
    if (connection != null) {
      (q.peerReceipts[connection] ??= {}).add(done);
    }
    try {
      for (var attempt = 0; attempt < (retry ? 2 : 1); attempt++) {
        if (q.closed || !active()) return txFail;
        final result = await send();
        if (q.closed || !active()) return txFail;
        if (!result.ok) return result;
        final local =
            probe && key.startsWith('m/') && _localLink(peer.id) != null;
        if (local && attempt == 0) {
          // Bluetooth can acknowledge a packet before the reverse channel
          // is writable. Request proof before retrying the whole message.
          for (final delay in [400, 950]) {
            if (await done.future.timeout(
              Duration(milliseconds: delay),
              onTimeout: () => false,
            )) {
              return result;
            }
            if (q.closed || !active()) return txFail;
            if (_localLink(peer.id) == null) break;
            fire(_askSaved(peer, key, done));
          }
        }
        final timeout = retry && attempt == 0 && !local
            ? 400
            : min(8000, tm('ack'));
        if (await done.future.timeout(
          Duration(milliseconds: timeout),
          onTimeout: () => false,
        )) {
          return result;
        }
      }
      return txFail;
    } finally {
      q.saved.remove(k);
      final waits = q.peerReceipts[connection];
      if (waits != null && waits.remove(done) && waits.isEmpty) {
        q.peerReceipts.remove(connection);
      }
    }
  }

  // The membership update must precede the first group message and
  // follow the same pinned connections, including during a handover.
  Future<TxResult> _routePeerPacket(
    Contact c,
    String key,
    Map<String, Object?> body,
    bool Function() active, {
    Msg? msg,
  }) async {
    final to = c.id;
    final session = _delivery;
    bool valid() =>
        active() &&
        !session.closed &&
        !_suspendTraffic &&
        !c.conflict &&
        consented(c) &&
        (msg == null ? true : msg.undelivered?.contains(to) == true);

    // Re-read the live paths after each unsuccessful attempt. Android may
    // switch networks or add a second medium for the same mesh node.
    final used = <Object>{};
    (String, String?, SealedLink?)? nextRoute() {
      final local = state.settings.nearbyOff ? null : _localLink(to);
      final node = local?.node;
      final links = local?['links'];
      final media = {
        if (local != null) local.medium,
        if (links is List)
          for (final link in links)
            if (link is Map) link['medium'],
      };
      DirectPeer? next(bool cellular) => _peers[to]
          ?.where(
            (p) => p.connected && p.cellular == cellular && !used.contains(p),
          )
          .firstOrNull;
      final wifiPeer = next(false);
      final mobilePeer = next(true);
      final relay = _relayFor(to, used);
      final path = messagePaths(
        relay: relay != null,
        wifiPeer: wifiPeer != null,
        mobilePeer: mobilePeer != null,
        localWifi: media.any(wifiMedia.contains),
        bluetooth: media.any(bluetoothMedia.contains),
        radio:
            _hasRadio &&
            !state.settings.nearbyOff &&
            !state.settings.directMesh,
        radioOnly: internet.radioOnly,
      ).where((path) => !used.contains(path)).firstOrNull;
      if (path == null) return null;
      final selected = path == 'mqttRelay'
          ? relay
          : path == 'p2pMobile'
          ? mobilePeer
          : path == 'p2pWifi'
          ? wifiPeer
          : null;
      return (path, node, selected);
    }

    while (valid() && used.length < 5 + relayServers.length) {
      final route = nextRoute();
      if (route == null) return txFail;
      final (path, node, selected) = route;
      used.add(selected ?? path);
      final wireless = path == 'meshtastic';
      final direct = selected != null;
      Future<TxResult> attempt() async {
        if (!valid()) return txFail;
        if (direct) {
          final peer = selected;
          if (!peer.connected) return txFail;
          final sent = await _peerSend(
            c,
            {...body, 'savedV1': true},
            valid,
            selected: peer,
          );
          return (ok: sent, hops: null, error: false);
        }
        if (!wireless && (_localLink(to)?.node != node || internet.radioOnly)) {
          return txFail;
        }
        final packet = await buildPacket(c, {
          ...body,
          if (c['savedV1'] == true) 'savedV1': true,
        }, wireless && c.cardAck);
        if (!valid() ||
            wireless &&
                (packet.length > _radioLimit || state.settings.directMesh)) {
          return txFail;
        }
        final id = pktId(packet);
        // The authenticated storage receipt can arrive before (or instead
        // of) the mesh ACK. Release only this attempt, never another peer's.
        final proof = session.saved[(to, key)];
        if (proof != null) {
          unawaited(
            proof.future.then((stored) {
              if (stored &&
                  !session.closed &&
                  identical(session.saved[(to, key)], proof)) {
                settle(id, (ok: true, hops: null, error: false));
              }
            }),
          );
        }
        if (wireless) {
          // A new connection can arrive during sealing or while waiting for
          // the station ACK. Only an untried route for this peer can preempt.
          bool fasterRoute() =>
              valid() && !internet.radioOnly && nextRoute() != null;
          if (!_hasRadio || fasterRoute()) return txFail;
          session.radioAt[to] = now();
          session.radioAttempts[id] = fasterRoute;
          try {
            return await transmit(packet, null, 'radio');
          } finally {
            session.radioAttempts.remove(id);
          }
        }
        if (internet.radioOnly || _localLink(to)?.node != node) return txFail;
        return transmit(packet, tm('localAck'), '$path/$node');
      }

      final result = direct || c['savedV1'] == true
          ? await _withSaved(
              c,
              key,
              attempt,
              active: active,
              probe: false,
              connection: selected,
            )
          : await attempt();
      if (selected is RelayPeer) selected.deliveryResult(result.ok);
      if (result.ok) {
        if (msg == null) return result;
        // A late proof may have committed the original route while we were
        // waiting on another broker or Bluetooth.
        final groupRoutes = msg['groupRoutes'];
        final proof = msg.chatId == to
            ? msg['relayReceipt']
            : groupRoutes is Map && groupRoutes[to] is Map
            ? groupRoutes[to]['relayReceipt']
            : null;
        if (proof != null) return result;
        msg['deliveryRoute'] = path;
        if (msg.chatId != to) {
          final previous = msg['groupRoutes'];
          msg['groupRoutes'] = {
            if (previous is Map) ...previous,
            to: {'route': path},
          };
        }
        return result;
      }
    }
    return txFail;
  }

  Future<TxResult> _sendSavedText(
    Msg msg,
    String to,
    Map<String, Object?> body, {
    required bool radio,
    required bool automatic,
  }) async {
    final c = contactOf(to);
    if (c == null) return txFail;
    final group = chatOf(msg.chatId);
    if (group != null &&
        !_rosterKnown(group, to) &&
        !await _sendRoster(group, to)) {
      return txFail;
    }
    bool active() =>
        !msg.unsent &&
        identical(contactOf(to), c) &&
        c.request == null &&
        identical(chatOf(msg.chatId), group) &&
        _currentRecipient(msg, to) &&
        (!automatic || !msg.retryPaused);
    if (!active()) return txFail;
    final direct = _quic[to]?.link;
    if (direct != null && direct.connected && !radio && msg.chatId == to &&
        group != null && group.type == 'direct' && !group.vaultHidden &&
        body['t'] == 'msg' && _canRelay(msg) && msg['deliveryRoute'] == null) {
      final result = await _withSaved(
        c,
        'm/${msg.id}',
        () async {
          final sent = await _peerSend(
            c, {...body, 'savedV1': true}, active, selected: direct,
          );
          return (ok: sent, hops: null, error: false);
        },
        active: active,
        probe: false,
        connection: direct,
      );
      if (result.ok) {
        msg['deliveryRoute'] = 'iroh';
        return result;
      }
      if (!active() || msg.undelivered?.contains(to) != true) return txFail;
    }
    if (!mobile.supported && mesh.isNative && body['t'] == 'msg') {
      return _routePeerPacket(c, 'm/${msg.id}', body, active, msg: msg);
    }
    // SMP has its own persistent receipt protocol. A local fallback still
    // negotiates savedV1. Compact radio frames carry only the receipt flag.
    final ask = c['savedV1'] == true && body['t'] == 'msg';
    Future<TxResult> send() =>
        _routeMessage(msg, to, body, radio: radio, automatic: automatic);
    if (!ask) return send();
    return _withSaved(
      c,
      'm/${msg.id}',
      send,
      active: active,
      retry:
          !msg.retryPaused &&
          !mobile.selected(to) &&
          !radio &&
          !internet.radioOnly,
    );
  }

  bool _rosterKnown(Chat chat, String id) =>
      chat['pendingRoster'] is! List ||
      !(chat['pendingRoster'] as List).contains(id);

  Future<void> _confirmRoster(Chat chat, String id) async {
    if (_rosterKnown(chat, id)) return;
    final previous = chat['pendingRoster'] as List;
    final packet = chat['rosterPacket'];
    final left = previous.where((peer) => peer != id).toList();
    chat.put('pendingRoster', left.isEmpty ? null : left);
    if (left.isEmpty) chat.remove('rosterPacket');
    try {
      await persistChat(chat);
    } catch (_) {
      if (identical(chatOf(chat.id), chat)) {
        chat['pendingRoster'] = [...?(chat['pendingRoster'] as List?), id];
        chat['rosterPacket'] = packet;
      }
      rethrow;
    }
    _resumeModeration(id);
  }

  Future<bool> _sendRoster(Chat chat, String id) {
    if (chat.recoveringAuthority) return Future.value(false);
    if (_rosterKnown(chat, id)) return Future.value(true);
    final q = _delivery;
    final key = (chat.id, id);
    return q.rosters.putIfAbsent(
      key,
      () =>
          Future<bool>.microtask(() async {
            final peer = contactOf(id);
            final body = chat['rosterPacket'];
            if (peer == null || body is! Map || chat['owner'] != me.id) {
              return false;
            }
            bool active() =>
                !q.closed &&
                identical(chatOf(chat.id), chat) &&
                identical(contactOf(id), peer) &&
                peer.request == null &&
                (chat.members?.contains(id) ?? false);
            if (!active()) return false;
            Future<TxResult> send() async {
              if (mobile.allOff || _suspendTraffic) return txFail;
              if (await _peerSend(peer, {
                ...Map<String, Object?>.from(body),
                'savedV1': true,
              }, active)) {
                return (ok: true, hops: null, error: false);
              }
              if (state.settings.maximum ||
                  !_direct(id) &&
                      (mobile.available(id) || mobile._canUsePrivate(id))) {
                if (peer['savedV1'] != true) return txFail;
                final sent = await mobile._postGroup(id, {
                  ...Map<String, Object?>.from(body),
                  'savedV1': true,
                }, active);
                return (ok: sent, hops: null, error: false);
              }
              final packet = await buildPacket(
                peer,
                Map<String, Object?>.from(body),
              );
              if (!active() ||
                  state.settings.maximum ||
                  mobile.allOff ||
                  _suspendTraffic) {
                return txFail;
              }
              return transmit(packet);
            }

            try {
              final result = !mobile.supported && mesh.isNative
                  ? await _routePeerPacket(
                      peer,
                      'g/${chat.id}',
                      Map<String, Object?>.from(body),
                      active,
                    )
                  : _onlinePeer(id) || peer['savedV1'] == true
                  ? await _withSaved(peer, 'g/${chat.id}', send, active: active)
                  : await send();
              if (!active() || !result.ok) return false;
              await _confirmRoster(chat, id);
              return true;
            } catch (_) {
              return false;
            }
          }).whenComplete(() {
            q.rosters.remove(key);
          }),
    );
  }

  void _resumeRosters(String id) {
    for (final chat in state.chats.toList()) {
      if (!_rosterKnown(chat, id)) fire(_sendRoster(chat, id));
    }
  }

  // The expiry also covers a device that never reconnects after declining.
  void _expireInvite(Contact peer) {
    final q = _delivery;
    q.expiry.remove(peer.id)?.cancel();
    if (peer.request != 'out' || peer.inviteFailed || q.closed) return;
    final start = peer['invitedAt'];
    final ms = start is int ? (start + 600000 - now()).clamp(0, 600000) : 0;
    q.expiry[peer.id] = Timer(Duration(milliseconds: ms), () {
      q.expiry.remove(peer.id);
      if (q.closed ||
          !identical(contactOf(peer.id), peer) ||
          peer.request != 'out') {
        return;
      }
      peer.inviteFailed = true;
      fire(persistContact(peer));
    });
  }

  // Keep only the sealed refusal for a short time. Never recreate the contact.
  void _retryDecline(String id, Uint8List packet, int remaining) {
    final q = _delivery;
    if (q.closed || contactOf(id) != null || remaining <= 0) return;
    q.declines.remove(id)?.cancel();
    q.declines[id] = Timer(const Duration(seconds: 3), () async {
      q.declines.remove(id);
      if (q.closed || contactOf(id) != null) return;
      final r = await transmit(_freshPacket(packet));
      if (!r.ok && !q.closed) _retryDecline(id, packet, remaining - 1);
    });
  }
}
