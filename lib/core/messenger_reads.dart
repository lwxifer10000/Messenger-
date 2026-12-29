part of 'messenger_core.dart';

// Delivery and reading have separate lifecycles. Never infer reading from
// a transport ACK, a SimpleX notification, or another device's clock.
extension _Reads on _Base {
  static const _window = 256;
  static const _batch = 24;

  bool _readsAllowed(String peer) {
    final c = contactOf(peer);
    return !_delivery.closed &&
        state.settings.readReceipts &&
        c != null &&
        c.ik != null &&
        !c.conflict &&
        consented(c) &&
        chatOf(peer)?.type == 'direct';
  }

  List<String> _ids(Chat chat, String key) {
    final list = chat[key];
    return list is List
        ? list.whereType<String>().where(_msgWireId).toList()
        : [];
  }

  void _awaitVisibility(Msg m) {
    final peer = m.chatId;
    if (m.from != peer ||
        m['askRead'] != true ||
        !_readsAllowed(peer) ||
        !m.id.startsWith('$peer.')) {
      return;
    }
    final id = m.id.substring(peer.length + 1);
    if (!_msgWireId(id)) return;
    final chat = chatOf(peer)!;
    final ids = _ids(chat, 'unseenIds')..add(id);
    chat['unseenIds'] = ids.skip(max(0, ids.length - _window)).toList();
  }

  bool _chatVisible(Chat chat, Set<String>? visibleIds) {
    final ids = _ids(chat, 'unseenIds');
    if (ids.isEmpty) return false;
    if (!_readsAllowed(chat.id)) {
      chat.remove('unseenIds');
      return true;
    }
    final visible = {
      for (final m in state.msgs(chat.id) ?? const <Msg>[])
        if ((visibleIds == null || visibleIds.contains(m.id)) &&
            m.from == chat.id &&
            m.status == 'received' &&
            (m['deliveryRoute'] != 'xftp' ||
                (m['xfSaved'] == true && m['xfReceiptPending'] != true)) &&
            !m.unsent &&
            m['askRead'] == true)
          m.id,
    };
    // A history page can hold extra pinned rows or reply targets. Keep
    // unseen IDs for future pages, even after clearing the local badge.
    final seen = ids.where((id) => visible.contains('${chat.id}.$id')).toSet();
    if (seen.isEmpty) return false;
    final left = ids.where((id) => !seen.contains(id)).toList();
    chat.put('unseenIds', left.isEmpty ? null : left);
    _queueReads(chat, seen);
    return true;
  }

  void _queueReads(Chat chat, Set<String> seen) {
    final pending = {..._ids(chat, 'pendingReads'), ...seen};
    chat['pendingReads'] = pending
        .skip(max(0, pending.length - _window))
        .toList();
    // Keep the first short deadline while scrolling. Only interrupt a
    // long retry timer when new visible IDs become eligible.
    if (_delivery.readBackoff.remove(chat.id)) {
      _delivery.readTimers.remove(chat.id)?.cancel();
    }
    _wakeReads(chat.id);
  }

  void _wakeReads(String peer, {int delayMs = 160}) {
    final q = _delivery;
    if (!_readsAllowed(peer) ||
        chatOf(peer)?['pendingReads'] == null ||
        q.readTimers.containsKey(peer) ||
        q.reading.contains(peer)) {
      return;
    }
    if (delayMs >= 2000) q.readBackoff.add(peer);
    q.readTimers[peer] = Timer(Duration(milliseconds: delayMs), () {
      q.readTimers.remove(peer);
      q.readBackoff.remove(peer);
      if (!q.closed) fire(_sendReads(peer));
    });
  }

  Future<void> _ackReads(String peer, Object? ids) async {
    final chat = chatOf(peer);
    if (chat == null || !_readsAllowed(peer) || ids is! List ||
        ids.length > _batch || !ids.every(_msgWireId)) {
      return;
    }
    final left = _ids(chat, 'pendingReads');
    final before = left.length;
    left.removeWhere((id) =>
        ids.contains(id) && _delivery.readAttempts.remove((peer, id)) != null);
    if (before == left.length) return;
    chat.put('pendingReads', left.isEmpty ? null : left);
    await persistChat(chat);
  }

  Future<void> _sendReads(String peer) async {
    final session = _delivery;
    final chat = chatOf(peer);
    final c = contactOf(peer);
    if (chat == null ||
        c == null ||
        !_readsAllowed(peer) ||
        !session.reading.add(peer)) {
      return;
    }
    final tor = state.settings.maximum;
    final rev = session.readRevision;
    bool active() =>
        !session.closed &&
        rev == session.readRevision &&
        !_suspendTraffic &&
        tor == state.settings.maximum &&
        (!tor || mobile.torReady) &&
        identical(chatOf(peer), chat) &&
        identical(contactOf(peer), c) &&
        _readsAllowed(peer) &&
        !internet.radioOnly;
    try {
      while (active()) {
        final pending = _ids(chat, 'pendingReads');
        final time = now();
        final attempts = session.readAttempts;
        attempts.removeWhere((key, _) => key.$1 == peer && !pending.contains(key.$2));
        // Never mix replay IDs with fresh reads. A mixed batch would
        // discard the fresh IDs without requesting an acknowledgement.
        final fresh = pending.where((id) => !attempts.containsKey((peer, id)));
        final ids = (fresh.isNotEmpty ? fresh :
            pending.where((id) => (attempts[(peer, id)] ?? 0) <= time))
            .take(_batch).toList();
        if (ids.isEmpty) return;
        bool current() =>
            active() && _ids(chat, 'pendingReads').toSet().containsAll(ids);
        final body = <String, Object?>{'t': 'readV1', 'ids': ids};
        var sent = !tor && await _peerSend(c, body, current);
        // A peer reachable over BLE can have no Internet at all. Use the
        // authenticated direct path before queueing a read on its SMP inbox.
        final link = _localLink(peer);
        if (!tor && !sent && link != null && current()) {
          final pkt = await buildPacket(c, body, true);
          if (current() && _localLink(peer)?.node == link.node) {
            sent = (await transmit(pkt, 5000, link.node)).ok;
          }
        }
        final relay = _relayFor(peer);
        if (!tor && !sent && current() && relay != null) {
          sent = await _peerSend(c, body, current, selected: relay);
        }
        var waitForAck = false;
        if (!sent && current() && mobile.available(peer)) {
          // A successful submission is not proof of receipt. Keep one
          // bounded replay for an interrupted SMP session or an older peer.
          waitForAck = ids.every((id) => !attempts.containsKey((peer, id)));
          if (waitForAck) {
            for (final id in ids) {
              attempts[(peer, id)] = time + 15000;
            }
          }
          try {
            await mobile._post(
              peer,
              {...body, if (waitForAck) 'ack': true},
              needed: current,
              submitted: (_, _) => sent = true,
            );
          } catch (_) {
            // Keep pendingReads for a later route.
          }
        }
        if (!sent && waitForAck) {
          for (final id in ids) {
            if (attempts[(peer, id)] == time + 15000) {
              attempts.remove((peer, id));
            }
          }
        }
        if (!sent || !current()) return;
        if (waitForAck) continue;
        for (final id in ids) {
          attempts.remove((peer, id));
        }
        final left = _ids(chat, 'pendingReads')..removeWhere(ids.contains);
        chat.put('pendingReads', left.isEmpty ? null : left);
        await persistChat(chat);
      }
    } finally {
      session.reading.remove(peer);
      if (active() && (mobile.available(peer) || (!tor && _localLink(peer) != null))) {
        final pending = _ids(chat, 'pendingReads');
        if (pending.isNotEmpty) {
          final time = now();
          final due = pending.map((id) => session.readAttempts[(peer, id)] ?? time)
              .reduce(min);
          _wakeReads(peer, delayMs: (due - time).clamp(2000, 15000));
        }
      }
    }
  }

  Future<void> _acceptReads(String peer, Object? ids) async {
    if (ids is! List ||
        ids.isEmpty ||
        ids.length > _batch ||
        !ids.every(_msgWireId) ||
        !_readsAllowed(peer)) {
      return;
    }
    final chat = chatOf(peer);
    final session = _delivery;
    final rev = session.readRevision;
    bool current() =>
        !session.closed &&
        rev == session.readRevision &&
        identical(chat, chatOf(peer)) &&
        _readsAllowed(peer);
    for (final id in ids.toSet().cast<String>()) {
      if (!current()) return;
      documents.acceptRead(peer, id);
      Msg? live() =>
          state.msgs(peer)?.where((m) => m.id == id).firstOrNull ??
          state.outbox[id];
      var msg = live();
      if (msg == null) {
        await db.waitForMessage(id);
        if (!current()) return;
        final row = await db.get('messages', id);
        if (!current() ||
            row is! Map ||
            row['id'] != id ||
            row['chatId'] != peer) {
          continue;
        }
        msg = live() ?? Msg(state.map(Map<String, Object?>.from(row)));
      }
      if (msg.from != 'me' ||
          msg.chatId != peer ||
          msg.total != 1 ||
          msg.unsent ||
          msg['askRead'] != true ||
          msg['readByPeer'] == true ||
          msg.externalCopy) {
        continue;
      }
      // An authenticated read can overtake a delivery ACK on another lane.
      await _commitReceipt(msg, peer, read: true);
      if (!current()) return;
      final open = live();
      if (open != null && !open.unsent && !identical(open, msg)) {
        open.addAll({
          'readByPeer': true,
          'status': 'delivered',
          'undelivered': <String>[],
          'delivered': 1,
        });
        state.touch();
      }
    }
  }
}
