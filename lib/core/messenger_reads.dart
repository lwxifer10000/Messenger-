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
    _wakeReads(chat.id);
  }

  void _wakeReads(String peer) {
    final q = _delivery;
    if (!_readsAllowed(peer) ||
        chatOf(peer)?['pendingReads'] == null ||
        q.readTimers.containsKey(peer) ||
        q.reading.contains(peer)) {
      return;
    }
    q.readTimers[peer] = Timer(const Duration(milliseconds: 250), () {
      q.readTimers.remove(peer);
      if (!q.closed) fire(_sendReads(peer));
    });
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
    final rev = session.readRevision;
    bool active() =>
        !session.closed &&
        rev == session.readRevision &&
        identical(chatOf(peer), chat) &&
        identical(contactOf(peer), c) &&
        _readsAllowed(peer) &&
        !internet.radioOnly;
    try {
      while (active()) {
        final ids = _ids(chat, 'pendingReads').take(_batch).toList();
        if (ids.isEmpty) return;
        bool current() =>
            active() && _ids(chat, 'pendingReads').toSet().containsAll(ids);
        final body = <String, Object?>{'t': 'readV1', 'ids': ids};
        var sent = await _peerSend(c, body, current);
        // A peer reachable over BLE can have no Internet at all. Use the
        // authenticated direct path before queueing a read on its SMP inbox.
        final link = _localLink(peer);
        if (!sent && link != null && current()) {
          final pkt = await buildPacket(c, body, true);
          if (current() && _localLink(peer)?.node == link.node) {
            sent = (await transmit(pkt, 5000, link.node)).ok;
          }
        }
        final relay = _relayFor(peer);
        if (!sent && current() && relay != null) {
          sent = await _peerSend(c, body, current, selected: relay);
        }
        if (!sent && current() && mobile.available(peer)) {
          try {
            await mobile._post(
              peer,
              body,
              needed: current,
              submitted: (_, _) => sent = true,
            );
          } catch (_) {
            // Keep pendingReads for a later route.
          }
        }
        if (!sent || !current()) return;
        final left = _ids(chat, 'pendingReads')..removeWhere(ids.contains);
        chat.put('pendingReads', left.isEmpty ? null : left);
        await persistChat(chat);
      }
    } finally {
      session.reading.remove(peer);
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
        open['readByPeer'] = true;
      }
    }
  }
}
