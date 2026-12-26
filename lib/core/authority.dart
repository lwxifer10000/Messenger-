part of 'messenger_core.dart';

// Recovery votes are intentionally ephemeral. A restart always issues a new
// challenge; neither a backup nor a pending reply can serve as live evidence.
class _RecoveryRound {
  final nonce = hex(random(16));
  final age = Stopwatch()..start();
  final votes = <String, String>{};
}

extension _GroupAuthority on _Base {
  List<String> _roster(Chat g) =>
      ([me.id, ...g.members!.cast<String>()]..sort());
  String _rosterId(Chat g) =>
      c.sha256.convert(utf8(jsonEncode(_roster(g)))).toString();
  bool _trustedRoster(Chat g) => g.members!.cast<String>().every((id) {
    final peer = contactOf(id);
    return peer != null &&
        !peer.conflict &&
        peer.request == null &&
        !_delivery.pendingResets.contains(id);
  });
  bool _eligibleOwner(Chat g, String id) =>
      g.members?.contains(id) == true &&
      g.role(id) != 'visitor' &&
      contactOf(id)?.request == null &&
      contactOf(id)?.conflict == false;

  // Serialize on the same lane as role changes. The previous owner durably
  // relinquishes authority before sending any commit, and cannot undo it.
  Future<void> _authorityAction(
    Chat g,
    String op,
    String target,
    Object? token,
  ) async {
    if (op == 'checkOwner' && g.recoveringAuthority) {
      _delivery.recoveryRounds.remove(g.id);
      _resumeAuthority();
      return;
    }
    if (g.recoveringAuthority || g.excluded) throw RipploError('read_only');
    final h = g.handoff, next = Chat(state.map(g));
    if (op == 'transfer') {
      if (g['owner'] != me.id ||
          h != null ||
          !_eligibleOwner(g, target) ||
          (g['pendingRoster'] as List? ?? []).isNotEmpty ||
          (g['pendingMod'] as List? ?? []).isNotEmpty ||
          !_trustedRoster(g)) {
        throw RipploError('pending');
      }
      next['handoff'] = {
        'phase': 'prepare',
        'waiting': [...g.members!],
        'ticket': hex(random(16)),
        'target': target,
        'base': g.revision,
      };
    } else {
      if (h == null || h['ticket'] != token || h['base'] != g.revision) {
        throw RipploError('read_only');
      }
      if (op == 'cancelOwner' &&
          h['phase'] == 'prepare' &&
          g['owner'] == me.id) {
        next.remove('handoff');
      } else if (op == 'cancelOwner' &&
          h['phase'] == 'offer' &&
          g['owner'] == me.id) {
        next['handoff'] = {...h, 'phase': 'cancel'};
      } else if (h['phase'] == 'invited' &&
          h['target'] == me.id &&
          g['owner'] == target &&
          (op == 'acceptOwner' || op == 'rejectOwner')) {
        if (op == 'acceptOwner' && !_trustedRoster(g)) {
          throw RipploError('pending');
        }
        next['handoff'] = {
          ...h,
          'phase': op == 'acceptOwner' ? 'accept' : 'reject',
        };
      } else {
        throw RipploError('read_only');
      }
    }
    await _saveControl(g, next);
    _resumeAuthority();
  }

  void _signalAuthority(Chat g, String who, Map data) {
    final q = _delivery;
    if (q.closed || q.pendingResets.contains(who) || !_reachable(who)) return;
    final key = (g.id, who, data['phase'] as String, data['ticket'] as String);
    if (!q.authoritySending.add(key)) return;
    fire(
      _sendControl(g, who, {
        'authority': data,
      }).whenComplete(() => q.authoritySending.remove(key)),
    );
  }

  void _resumeAuthority([String? only]) {
    final q = _delivery;
    if (q.closed) return;
    for (final g in state.chats) {
      if (q.savingAuthority.contains(g.id)) continue;
      if (g.type != 'group' ||
          g.excluded ||
          g.members == null ||
          g['owner'] is! String) {
        continue;
      }
      void send(String peer, Map packet) {
        if (only == null || only == peer) _signalAuthority(g, peer, packet);
      }

      if (g.recoveringAuthority) {
        final round = q.recoveryRounds[g.id];
        final active = round == null || round.age.elapsed.inMinutes >= 2
            ? (q.recoveryRounds[g.id] = _RecoveryRound())
            : round;
        for (final peer in g.members!.cast<String>()) {
          send(peer, {'phase': 'probe', 'ticket': active.nonce});
        }
        continue;
      }
      final h = g.handoff;
      if (h == null) continue;
      final target = h['target'] as String;
      final packet = {
        'phase': h['phase'],
        'ticket': h['ticket'],
        'base': h['base'],
        'target': target,
        'roster': _rosterId(g),
      };
      switch (h['phase']) {
        case 'prepare':
          for (final peer in (h['waiting'] as List).cast<String>()) {
            send(peer, packet);
          }
        case 'offer':
        case 'cancel':
          send(target, packet);
        case 'accept':
        case 'reject':
          send(g['owner'] as String, packet);
        case 'commit':
          final waiting = (h['waiting'] as List).cast<String>();
          for (final peer in waiting) {
            if (peer != target || waiting.length == 1) {
              send(peer, {
                ...packet,
                if (peer == target) 'bans': g['bans'] ?? [],
              });
            }
          }
      }
    }
  }

  Chat _succeed(Chat g, String target, String ticket) {
    final next = Chat(state.map(g));
    final previous = g['owner'];
    next['owner'] = target;
    next['groupRevision'] = g.revision + 1;
    next['lastHandoff'] = {
      'old': previous,
      'roster': _rosterId(g),
      'ticket': ticket,
      'base': g.revision,
    };
    for (final field in ['roles', 'muteUntil']) {
      next[field] = {...?g[field] as Map?}
        ..remove(target)
        ..remove(previous);
    }
    for (final field in ['handoff', 'requestMod', 'modRefused', 'pendingMod']) {
      next.remove(field);
    }
    if (next.role(me.id) == 'member' || next.role(me.id) == 'visitor') {
      next.remove('modLog');
    } else {
      next['modLog'] = [
        {'op': 'transfer', 'actor': previous, 'target': target, 'at': now()},
        ...?g['modLog'] as List?,
      ].take(100).toList();
    }
    return next;
  }

  Future<void> _authorityInput(Chat g, String from, Map data) async {
    final ticket = data['ticket'], phase = data['phase'];
    if (ticket is! String || !RegExp(r'^[0-9a-f]{32}$').hasMatch(ticket)) {
      return;
    }
    if (phase == 'recovered') {
      // The first queued event may have arrived while permissions were
      // locked. Retry it normally, never treating a proof as an event ACK.
      if (!g.frozen && g['owner'] == me.id && data['rev'] == g.revision) {
        _resumeModeration(from);
      }
      return;
    }
    if (phase == 'probe') {
      if (!g.frozen) {
        _signalAuthority(g, from, {
          'phase': 'proof',
          'ticket': ticket,
          'policy': _policy(g, from),
        });
      }
      return;
    }
    if (g.recoveringAuthority) {
      if (phase == 'proof') {
        await _recoverPolicy(g, from, ticket, data['policy']);
      }
      return;
    }
    final target = data['target'], base = data['base'], h = g.handoff;
    if (target is! String ||
        base is! int ||
        data['roster'] is! String ||
        !_member(g, target)) {
      return;
    }
    void reply(String kind) => _signalAuthority(g, from, {
      'phase': kind,
      'ticket': ticket,
      'target': target,
      'base': base,
      'roster': data['roster'],
    });
    final last = g['lastHandoff'];
    if (phase == 'commit' &&
        last is Map &&
        last['ticket'] == ticket &&
        last['old'] == from &&
        last['roster'] == data['roster'] &&
        last['base'] == base &&
        g['owner'] == target) {
      reply('done');
      return;
    }
    if (data['roster'] != _rosterId(g)) return;
    final match =
        h != null &&
        h['ticket'] == ticket &&
        h['target'] == target &&
        h['base'] == base;
    if (phase == 'done' &&
        match &&
        h['phase'] == 'commit' &&
        g.revision == base + 1 &&
        g['owner'] == target) {
      final waiting = [...h['waiting'] as List];
      if (!waiting.contains(from) || from == target && waiting.length != 1) {
        return;
      }
      waiting.remove(from);
      final next = Chat(state.map(g))
        ..put('handoff', waiting.isEmpty ? null : {...h, 'waiting': waiting});
      await _saveControl(g, next);
      _resumeAuthority();
      return;
    }
    if (base != g.revision) return;
    if (g['owner'] == me.id) {
      if (!match) return;
      if (phase == 'ready' && h['phase'] == 'prepare') {
        final waiting = [...h['waiting'] as List];
        if (!waiting.remove(from)) return;
        final next = Chat(state.map(g))
          ..['handoff'] = {
            ...h,
            'waiting': waiting,
            'phase': waiting.isEmpty ? 'offer' : 'prepare',
          };
        await _saveControl(g, next);
        if (waiting.isEmpty) _resumeAuthority();
        return;
      }
      if (from != target) return;
      final next = Chat(state.map(g));
      if (phase == 'cancelled' && h['phase'] == 'cancel') {
        next.remove('handoff');
      } else if ((phase == 'reject' || phase == 'accept') &&
          h['phase'] == 'offer') {
        if (phase == 'accept' &&
            _eligibleOwner(g, target) &&
            _trustedRoster(g)) {
          final changed = _succeed(g, target, ticket)
            ..['handoff'] = {
              ...h,
              'phase': 'commit',
              'waiting': [...g.members!],
            };
          await _saveControl(g, changed);
          _resumeAuthority();
          return;
        }
        next['handoff'] = {...h, 'phase': 'cancel'};
      } else {
        return;
      }
      await _saveControl(g, next);
      _resumeAuthority();
      return;
    }
    if (from != g['owner'] || target == from) return;
    if (phase == 'prepare' &&
        h == null &&
        g.role(target) != 'visitor' &&
        (target == me.id ? _trustedRoster(g) : _eligibleOwner(g, target))) {
      reply('ready');
      return;
    }
    if (phase == 'cancel' && target == me.id) {
      if (match || h == null) {
        final next = Chat(state.map(g))
          ..remove('handoff')
          ..['lastCancelled'] = ticket;
        await _saveControl(g, next);
      }
      reply('cancelled');
      return;
    }
    if (phase == 'offer' &&
        target == me.id &&
        h == null &&
        g['lastCancelled'] != ticket &&
        g.role(me.id) != 'visitor') {
      final next = Chat(state.map(g))
        ..['handoff'] = {
          'phase': 'invited',
          'target': target,
          'ticket': ticket,
          'base': base,
        };
      await _saveControl(g, next);
      return;
    }
    if (phase != 'commit' || g.role(target) == 'visitor') return;
    final next = _succeed(g, target, ticket);
    if (target == me.id) {
      final bans = data['bans'];
      if (!match ||
          h['phase'] != 'accept' ||
          bans is! List ||
          bans.any((id) => id is! String || _member(g, id))) {
        return;
      }
      next['bans'] = bans;
    } else if (h != null) {
      return;
    }
    await _saveControl(g, next);
    reply('done');
  }

  // Only permissions and the roster are compared. No messages, contact cards,
  // local settings or keys are exchanged in the recovery protocol.
  Map<String, Object?> _policy(Chat g, String requester) => {
    'owner': g['owner'],
    'rev': g.revision,
    'posting': g.posting,
    'staffInvite': g['staffInvite'] == true,
    'members': [
      for (final p in _roster(g))
        [p, g.baseRole(p), g.mutedUntil(p), g.joined(p)],
    ],
    'bans': requester != g['owner']
        ? <String>[]
        : ([...?g['bans'] as List?].cast<String>()..sort()),
  };

  Future<void> _recoverPolicy(
    Chat g,
    String from,
    String nonce,
    Object? raw,
  ) async {
    final q = _delivery, round = _delivery.recoveryRounds[g.id];
    if (round == null ||
        round.nonce != nonce ||
        round.age.elapsed.inMinutes >= 2 ||
        raw is! Map) {
      return;
    }
    final owner = raw['owner'],
        rev = raw['rev'],
        members = raw['members'],
        bans = raw['bans'];
    if (owner is! String ||
        !_member(g, owner) ||
        rev is! int ||
        rev < g.revision ||
        rev >= 0x7fffffff ||
        members is! List ||
        members.length != g.members!.length + 1 ||
        bans is! List ||
        bans.any((p) => p is! String || _member(g, p)) ||
        raw['staffInvite'] is! bool ||
        !['all', 'admin', 'staff'].contains(raw['posting'])) {
      return;
    }
    final ids = _roster(g);
    final roles = <String, String>{},
        muted = <String, int>{},
        joined = <String, int>{};
    for (final (i, row) in members.indexed) {
      if (row is! List ||
          row.length != 4 ||
          row[0] != ids[i] ||
          row[2] is! int ||
          row[3] is! int ||
          row[2] < 0 ||
          row[3] < 0 ||
          row[3] > rev) {
        return;
      }
      final id = ids[i];
      if (id == owner) {
        if (row[1] != 'admin' || row[2] != 0) return;
      } else if (!['member', 'moderator', 'visitor'].contains(row[1])) {
        return;
      }
      if (id != owner && row[1] != 'member') roles[id] = row[1];
      if (row[2] > 0) muted[id] = row[2];
      if (row[3] > 0) joined[id] = row[3];
    }
    // An ordinary member can refresh from its pinned administrator. A restored
    // owner or a changed authority needs matching independent live witnesses.
    if (owner != g['owner'] || owner == me.id) {
      if (ids.length < 3 || owner != g['owner'] && rev <= g.revision) return;
      // A contact may have changed identity since its vote arrived.
      // Discard the whole challenge rather than combining trust epochs.
      if (!_trustedRoster(g)) {
        q.recoveryRounds.remove(g.id);
        return;
      }
      final vote = jsonEncode([
        owner,
        rev,
        raw['posting'],
        raw['staffInvite'],
        members,
        bans,
      ]);
      round.votes[from] = vote;
      if (!g.members!.every((p) => round.votes[p] == vote)) return;
      if (owner == me.id && g['owner'] != me.id) return;
    } else if (owner != from) {
      return;
    }
    if (q.closed || !identical(chatOf(g.id), g)) return;
    final next = Chat(state.map(g))
      ..remove('recoverAuthority')
      ..['owner'] = owner
      ..['groupRevision'] = rev
      ..['posting'] = raw['posting']
      ..['announcements'] = raw['posting'] == 'admin'
      ..['staffInvite'] = raw['staffInvite']
      ..['roles'] = roles
      ..['muteUntil'] = muted
      ..['joined'] = joined
      ..['bans'] = bans;
    await _saveControl(g, next);
    q.recoveryRounds.remove(g.id);
    if (owner != me.id) {
      _signalAuthority(g, owner, {
        'phase': 'recovered',
        'ticket': nonce,
        'rev': rev,
      });
    }
  }
}
