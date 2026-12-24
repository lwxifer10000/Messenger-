part of 'messenger_core.dart';

extension _Membership on _Base {
  bool _currentRecipient(Msg m, String peer) {
    final g = chatOf(m.chatId);
    if (g == null) return false;
    if (g.type != 'group') return m.chatId == peer;
    return g.canPost(me.id) &&
        g.members?.contains(peer) == true &&
        g.acceptsEpoch(me.id, peer, m['epoch']);
  }

  ParsedCard? _memberCard(String id, Object? encoded) {
    if (encoded is! String || encoded.length > 8192) return null;
    try {
      final card = checkCard(unb64(encoded));
      final pinned = id == me.id ? b64(me.ik) : contactOf(id)?.ik;
      return card.id == id && (pinned == null || pinned == b64(card.ik))
          ? card
          : null;
    } catch (_) {
      return null;
    }
  }

  // Never copy the chat record into an invitation. In particular no drafts,
  // earlier edits, bans, pending operations or moderation history.
  Map<String, Object?> _snapshot(Chat next) {
    final cards = <String, String>{me.id: b64(me.card)};
    for (final id in next.members!.cast<String>()) {
      final raw = contactOf(id)?.card;
      if (_memberCard(id, raw) == null) throw RipploError('no_contact');
      cards[id] = raw!;
    }
    return {
      'op': 'welcome',
      'base': next.revision - 1,
      'name': next.name,
      'description': next['description'],
      if (validGroupPhoto(next.groupPhoto)) 'groupPhoto': next.groupPhoto,
      'posting': next.posting,
      'staffInvite': next['staffInvite'] == true,
      'cards': cards,
      for (final field in ['roles', 'muteUntil', 'joined'])
        field: {
          for (final id in cards.keys)
            if (next[field] is Map && (next[field] as Map).containsKey(id))
              id: (next[field] as Map)[id],
        },
    };
  }

  void _retireMember(Chat next, String target, List pending) {
    // Remove only this destination, including from queued invitations.
    for (int i = pending.length - 1; i >= 0; i--) {
      final item = pending[i];
      final to = [...item['to'] as List]..remove(target);
      if (to.isEmpty) {
        pending.removeAt(i);
      } else {
        pending[i] = {'event': item['event'], 'to': to};
      }
    }
    final roster = [...?next['pendingRoster'] as List?]..remove(target);
    next.put('pendingRoster', roster.isEmpty ? null : roster);
    if (roster.isEmpty) next.remove('rosterPacket');
  }

  Future<void> _welcome(String id, String from, Chat? existing, Map cmd) async {
    final base = cmd['base'],
        raw = cmd['cards'],
        roles = cmd['roles'],
        mute = cmd['muteUntil'],
        joined = cmd['joined'];
    if (base is! int || base < 0 || base >= 0x7fffffff) return;
    final rev = base + 1;
    if (existing == null && rev <= _revokedBefore(from, id)) return;
    if (existing != null) {
      if (existing.type != 'group' || existing['owner'] != from) return;
      if (existing.revision >= rev) {
        if (!existing.excluded && existing.joined(me.id) == rev) {
          fire(_sendControl(existing, from, {'ack': rev}));
        }
        return;
      }
      if (!existing.excluded) return;
    }
    if (raw is! Map ||
        raw.length < 2 ||
        raw.length > maxGroup ||
        !raw.containsKey(me.id) ||
        !raw.containsKey(from) ||
        roles is! Map ||
        mute is! Map ||
        joined is! Map ||
        joined[me.id] != rev ||
        !const ['all', 'staff', 'admin'].contains(cmd['posting'])) {
      return;
    }
    final name = cleanName(cmd['name']);
    if (name.isEmpty) return;
    for (final map in [roles, mute, joined]) {
      if (map.keys.any(
        (id) => (id == from && !identical(map, joined)) || !raw.containsKey(id),
      )) {
        return;
      }
    }
    if (roles.values.any(
          (r) => !const ['member', 'visitor', 'moderator'].contains(r),
        ) ||
        mute.values.any((v) => v is! int || v < 0) ||
        joined.values.any((v) => v is! int || v < 1 || v > rev)) {
      return;
    }
    final cards = <ParsedCard>[];
    for (final id in raw.keys) {
      if (id is! String) return;
      final card = _memberCard(id, raw[id]);
      if (card == null) return;
      if (id != me.id) cards.add(card);
    }
    final q = _delivery;
    for (final card in cards) {
      if (q.closed) return;
      await learnCard(card, 'group');
    }
    if (q.closed || !identical(existing, chatOf(id))) return;
    final data = Chat(
      state.map({
        'id': id,
        'type': 'group',
        'name': name,
        'owner': from,
        'members': [for (final c in cards) c.id],
        'groupRevision': rev,
        if (validGroupPhoto(cmd['groupPhoto'])) 'groupPhoto': cmd['groupPhoto'],
        'joined': joined,
        'roles': roles,
        'muteUntil': mute,
        'announcements': cmd['posting'] == 'admin',
        'posting': cmd['posting'],
        'staffInvite': cmd['staffInvite'] == true,
        if (cmd['description'] case final String d when d.length <= 160)
          'description': d,
        'lastText': '',
        'lastTs': now(),
        'unread': 0,
      }),
    );
    if (existing == null) {
      await persistChat(data);
      if (q.closed || chatOf(id) != null) return;
      state.chats.add(data);
    } else {
      final next = Chat(state.map(existing))..remove('excluded');
      for (final k in [
        'members',
        'groupPhoto',
        'groupRevision',
        'joined',
        'roles',
        'muteUntil',
        'announcements',
        'posting',
        'staffInvite',
      ]) {
        next[k] = data[k];
      }
      await _saveControl(existing, next);
    }
    if (!q.closed) fire(_sendControl(chatOf(id)!, from, {'ack': rev}));
  }

  int _revokedBefore(String from, String group) {
    final recent = contactOf(from)?['cancelledGroups'];
    return recent is Map && recent[group] is int ? recent[group] as int : 0;
  }

  // A cancellation can beat the invitation when a device reconnects.
  // Never create a visible chat solely to acknowledge such a cancellation.
  Future<void> _cancelWelcome(Contact peer, String id, Map event) async {
    final base = event['base'];
    if (base is! int || base < 0 || base >= 0x7fffffff) return;
    final seen = {...?peer['cancelledGroups'] as Map?};
    seen[id] = max(base + 1, _revokedBefore(peer.id, id));
    while (seen.length > 128) {
      seen.remove(seen.keys.first);
    }
    peer['cancelledGroups'] = seen;
    await persistContact(peer);
    final detached = Chat(state.map({'id': id, 'owner': peer.id}));
    fire(_sendControl(detached, peer.id, {'ack': base + 1}, cancelled: true));
  }

  Future<void> _exclude(Chat g, String from, Map event) async {
    final base = event['base'];
    if (base is! int ||
        base < 0 ||
        base >= 0x7fffffff ||
        base + 1 < g.revision) {
      return;
    }
    if (base + 1 > g.revision) {
      final next = Chat(state.map(g))
        ..['groupRevision'] = base + 1
        ..['excluded'] = true
        ..members = [];
      for (final key in [
        'modLog',
        'requestMod',
        'modRefused',
        'roles',
        'muteUntil',
        'bans',
        'staffInvite',
      ]) {
        next.remove(key);
      }
      await _saveControl(g, next);
    }
    if (g.excluded) fire(_sendControl(g, from, {'ack': base + 1}));
  }
}
