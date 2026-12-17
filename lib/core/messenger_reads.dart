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

  void _chatVisible(Chat chat) {
    final ids = _ids(chat, 'unseenIds');
    chat.remove('unseenIds');
    if (ids.isEmpty || !_readsAllowed(chat.id)) return;
    final visible = {
      for (final m in state.msgs(chat.id) ?? const <Msg>[])
        if (m.from == chat.id &&
            m.status == 'received' &&
            !m.unsent &&
            m['askRead'] == true)
          m.id,
    };
    final pending = {
      ..._ids(chat, 'pendingReads'),
      for (final id in ids)
        if (visible.contains('${chat.id}.$id')) id,
    };
    if (pending.isEmpty) return;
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
        var sent = false;
        if (mobile.available(peer)) {
          try {
            await mobile._post(
              peer,
              body,
              needed: current,
              submitted: (_, _) => sent = true,
            );
          } catch (_) {
            // A direct path may still be reachable.
          }
        }
        final link = _localLink(peer);
        if (!sent && link != null && current()) {
          final pkt = await buildPacket(c, body, true);
          if (!current() || _localLink(peer)?.node != link.node) return;
          sent = (await transmit(pkt, 5000, link.node)).ok;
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
          msg.status.startsWith('sms') ||
          msg['deliveryRoute'] == 'sms') {
        continue;
      }
      // An authenticated read can overtake a delivery ACK on another lane.
      msg['readByPeer'] = true;
      msg.status = 'delivered';
      msg.undelivered = [];
      msg.delivered = 1;
      msg.remove('smpAt');
      msg.remove('smpItems');
      msg.remove('smpVia');
      await persistMsg(msg);
      if (!current()) return;
      final open = live();
      if (open != null && !open.unsent && !identical(open, msg)) {
        open['readByPeer'] = true;
      }
    }
  }
}
