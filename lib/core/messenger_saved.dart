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

  Future<void> _resolveSaved(String peer, Object? key) async {
    if (key is! String) return;
    final session = _delivery;
    final wait = session.saved[(peer, key)];
    // A successful waiter also advances fanout. Keep it pending on disk
    // failure so a replay can commit the receipt before the queue changes.
    await _storeSaved(peer, key);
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

  Future<void> _storeSaved(String peer, String key) async {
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
    await _commitReceipt(msg, peer);
    _delivery.savedReceipts++;
  }

  Future<void> _confirmSaved(Contact peer, String key) async {
    final session = _delivery;
    if (session.closed || !consented(peer) || peer.conflict) return;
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
  }) async {
    final q = _delivery;
    final k = (peer.id, key);
    if (q.saved.containsKey(k)) return txFail;
    final done = q.saved[k] = Completer<bool>();
    try {
      for (var attempt = 0; attempt < (retry ? 2 : 1); attempt++) {
        if (q.closed || !active()) return txFail;
        final result = await send();
        if (q.closed || !active()) return txFail;
        if (!result.ok) return result;
        final local = key.startsWith('m/') && _localLink(peer.id) != null;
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
    }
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
              final result = peer['savedV1'] == true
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
