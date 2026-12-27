part of 'messenger_core.dart';

// Pairwise Signal envelopes authenticate the sender. The current owner
// serializes moderator requests. No actor supplied by a requester is trusted.
extension _GroupModeration on _Base {
  Future<void> _ordered(Future<void> Function() work) {
    final q = _delivery;
    final result = q.moderation.then((_) async {
      if (q.closed || q != _delivery) return;
      await work();
    });
    q.moderation = result.catchError((Object e) {
      diagLog('group control ${e.runtimeType}');
    });
    return result;
  }

  Future<void> _moderate(
    String group,
    String action,
    String target, {
    Object? value,
    String? message,
  }) => _ordered(() async {
    final g = chatOf(group);
    if (g == null || g.type != 'group' || g['owner'] is! String) {
      throw RipploError('no_chat');
    }
    if (const [
      'transfer',
      'acceptOwner',
      'rejectOwner',
      'cancelOwner',
      'checkOwner',
    ].contains(action)) {
      return _authorityAction(g, action, target, value);
    }
    if (g.frozen) throw RipploError('read_only');
    final cmd = <String, Object?>{
      'op': action,
      'target': target,
      'value': ?value,
      'mid': ?message,
      'base': g.revision,
    };
    if (!await _authorized(g, me.id, cmd, now(), true)) {
      throw RipploError('read_only');
    }
    if (g['owner'] == me.id) {
      await _commitControl(g, me.id, cmd, now());
    } else {
      if (g['requestMod'] != null) throw RipploError('pending');
      final next = Chat(state.map(g))
        ..remove('modRefused')
        ..['requestMod'] = {...cmd, 'request': hex(random(12))};
      await _saveControl(g, next);
    }
    _resumeModeration();
  });

  bool _member(Chat g, Object? id) =>
      id is String && (id == me.id || g.members?.contains(id) == true);

  Future<bool> _authorized(
    Chat g,
    String actor,
    Map cmd,
    int at,
    bool checkRow,
  ) async {
    final target = cmd['target'], v = cmd['value'], op = cmd['op'];
    if (target is! String ||
        g.excluded ||
        g.members == null ||
        (!['add', 'unban'].contains(op) && !_member(g, target)) ||
        !_member(g, actor) ||
        cmd['base'] != g.revision ||
        cmd['base'] is! int) {
      return false;
    }
    final admin = g['owner'] == actor;
    switch (op) {
      case 'groupPhoto':
        return admin && target == actor && validGroupPhoto(v);
      case 'staffInvite':
        return admin && target == actor && v is bool;
      case 'unban':
        return admin && (!checkRow || g.banned(target));
      case 'add':
        if (_member(g, target) ||
            g.banned(target) ||
            g.members!.length >= maxGroup - 1 ||
            !(admin ||
                g.role(actor, at) == 'moderator' && g['staffInvite'] == true)) {
          return false;
        }
        if (!checkRow) return _memberCard(target, cmd['card']) != null;
        final c = contactOf(target);
        return c != null &&
            c.request == null &&
            !c.conflict &&
            _memberCard(target, c.card) != null &&
            !(g['pendingMod'] as List? ?? const []).any(
              (e) => (e['to'] as List).contains(target),
            );
      case 'remove':
        return g.canRemove(actor, target, at);
      case 'ban':
        return admin && actor != target;
      case 'posting':
        return admin &&
            target == actor &&
            const ['all', 'staff', 'admin'].contains(v);
      case 'role':
        return admin &&
            actor != target &&
            const ['member', 'moderator', 'visitor'].contains(v);
      case 'mute':
        return g.canManage(actor, target, at) &&
            v is int &&
            (muteMinutes.contains(v) || v == 0 && admin);
      case 'edit':
      case 'hide':
        final mid = cmd['mid'];
        if (!g.canModerate(actor, target, at) ||
            !_msgWireId(mid) ||
            op == 'edit' &&
                (v is! String ||
                    v.trim().isEmpty ||
                    v.length > maxText ||
                    meshPixels(v) != null)) {
          return false;
        }
        final local = target == me.id ? mid as String : '$target.$mid';
        if (g.change(local)?['op'] == 'hide') return false;
        if (!checkRow) return true;
        await db.waitForMessage(local);
        final row = await db.get('messages', local);
        return row is Map &&
            row['chatId'] == g.id &&
            row['from'] == (target == me.id ? 'me' : target) &&
            row['reaction'] == null &&
            row['att'] == null &&
            row['text'] is String &&
            meshPixels(row['text']) == null;
      default:
        return false;
    }
  }

  Future<void> _commitControl(Chat g, String actor, Map cmd, int at) async {
    if (!identical(chatOf(g.id), g) || _delivery.closed) return;
    final admin = me.id == g['owner'];
    final pending = [...?g['pendingMod'] as List?];
    // An unresponsive peer must not prevent its own removal. The extra
    // events are bounded by the roster size while additions are paused.
    if (admin &&
        pending.length >= 256 &&
        !['remove', 'ban'].contains(cmd['op'])) {
      throw RipploError('pending');
    }
    final op = cmd['op'], v = cmd['value'], target = cmd['target'] as String;
    final event = {
      'actor': actor,
      'op': op,
      'target': target,
      'at': at,
      'base': g.revision,
      if (op == 'add') 'card': admin ? contactOf(target)!.card : cmd['card'],
      if (op == 'staffInvite' ||
          op == 'edit' ||
          op == 'role' ||
          op == 'mute' ||
          op == 'posting')
        'value': v,
      if (op == 'edit' || op == 'hide') 'mid': cmd['mid'],
    };
    final rank = g.role(actor, at);
    final local = target == me.id ? cmd['mid'] : '$target.${cmd['mid']}';
    final row = op == 'edit' || op == 'hide'
        ? await db.get('messages', local as String)
        : null;
    if (op == 'add' && !admin) {
      await learnCard(_memberCard(target, event['card'])!, 'group');
    }
    final next = Chat(state.map(g));
    switch (op) {
      case 'staffInvite':
        next['staffInvite'] = v;
      case 'unban':
        next['bans'] = [...?g['bans'] as List?]..remove(target);
      case 'add':
        next.members = [...g.members!, target];
        next['joined'] = {...?g['joined'] as Map?, target: g.revision + 1};
      case 'ban':
      case 'remove':
        next.members = [...g.members!]..remove(target);
        if (op == 'ban') next['bans'] = [...?g['bans'] as List?, target];
        for (final key in ['muteUntil', 'roles', 'joined']) {
          next[key] = {...?g[key] as Map?}..remove(target);
        }
        if (admin) {
          _retireMember(next, target, pending);
        }

      case 'groupPhoto':
        next.put('groupPhoto', v == '' ? null : v);
      case 'posting':
        next['announcements'] = v == 'admin';
        next['posting'] = v;
      case 'role':
        next['roles'] = {...?g['roles'] as Map?, target: v};
      case 'mute':
        next['muteUntil'] = {
          ...?g['muteUntil'] as Map?,
          target: v == 0 ? 0 : at + (v as int) * 60000,
        };
      case 'edit':
      case 'hide':
        next['groupChanges'] = {
          ...?g['groupChanges'] as Map?,
          local: {...event, 'rank': rank},
        };
        if (row is Map && row['chatId'] == g.id && row['ts'] == g.lastTs) {
          next.lastText = op == 'hide' ? t('modHidden') : v as String;
        }
    }
    next['groupRevision'] = g.revision + 1;
    next.remove('requestMod');
    next.put(
      'modRefused',
      g['requestMod'] != null && actor != me.id ? true : null,
    );
    if (admin) {
      // A late edit must not forward old content to a later admission.
      final skip = <String>{};
      if (op == 'edit' || op == 'hide') {
        for (final peer in next.members!.cast<String>()) {
          if (row is! Map || !g.acceptsEpoch(me.id, peer, row['epoch'])) {
            skip.add(peer);
          }
        }
      }
      next['pendingMod'] = [
        ...pending,
        if (skip.isNotEmpty)
          {
            'event': {'op': 'advance', 'base': g.revision},
            'to': skip.toList(),
          },
        if (next.members!.any(
          (p) => !skip.contains(p) && (p != target || op != 'add'),
        ))
          {
            // Existing clients already acknowledge advance, so an unknown
            // picture cannot block later membership or role changes.
            'event': op == 'groupPhoto'
                ? {'op': 'advance', 'base': g.revision, 'groupPhoto': v}
                : event,
            'to': [
              for (final p in next.members!)
                if (!skip.contains(p) && (op != 'add' || p != target)) p,
            ],
          },
        if (op == 'add')
          {
            'event': _snapshot(next),
            'to': [target],
          },
        if (op == 'remove' || op == 'ban')
          {
            'event': {'op': 'excluded', 'base': g.revision},
            'to': [target],
          },
      ];
    }
    if (['admin', 'moderator'].contains(next.role(me.id))) {
      next['modLog'] = [
        {...event}
          ..remove('value')
          ..remove('card'),
        ...?g['modLog'] as List?,
      ].take(100).toList();
    } else {
      next.remove('modLog');
    }
    await _saveControl(g, next);
  }

  Future<void> _saveControl(Chat g, Chat next) async {
    if (!identical(chatOf(g.id), g) || _delivery.closed) return;
    const keys = [
      'owner',
      'recoverAuthority',
      'handoff',
      'lastHandoff',
      'lastCancelled',
      'members',
      'excluded',
      'joined',
      'staffInvite',
      'bans',
      'pendingRoster',
      'rosterPacket',
      'posting',
      'announcements',
      'roles',
      'muteUntil',
      'groupPhoto',
      'groupChanges',
      'groupRevision',
      'requestMod',
      'modRefused',
      'pendingMod',
      'modLog',
      'lastText',
    ];
    final saving = _delivery.savingAuthority..add(g.id);
    final before = Chat(state.map(g));
    for (final k in keys) {
      g.put(k, next[k]);
    }
    try {
      await persistChat(g);
    } catch (_) {
      for (final k in keys) {
        g.put(k, before[k]);
      }
      rethrow;
    } finally {
      saving.remove(g.id);
    }
  }

  Future<void> _moderationInput(String from, Map body) => _ordered(() async {
    final id = body['g'];
    if (id is! String || !_msgGroupRe.hasMatch(id)) return;
    final g = chatOf(id), peer = contactOf(from);
    if (peer == null || peer.request != null || peer.conflict) return;
    if (body['authority'] case final Map authority) {
      if (g != null &&
          g.type == 'group' &&
          !g.excluded &&
          g.members?.contains(from) == true) {
        await _authorityInput(g, from, authority);
      }
      return;
    }
    if (g?.recoveringAuthority == true) return;
    final cmd = body['event'];
    if (cmd is Map && cmd['op'] == 'welcome') {
      await _welcome(id, from, g, cmd);
      return;
    }
    if (g == null && cmd is Map && cmd['op'] == 'excluded') {
      await _cancelWelcome(peer, id, cmd);
      return;
    }
    if (g == null || g.type != 'group') return;
    final owner = g['owner'];
    if (from == owner && cmd is Map && cmd['op'] == 'excluded') {
      await _exclude(g, from, cmd);
      return;
    }
    if (g.excluded ||
        g.members?.contains(from) != true &&
            !(owner == me.id && body['ack'] is int)) {
      return;
    }
    if (g.handoff != null) return;
    if (me.id == owner) {
      final ack = body['ack'];
      if (ack is int) {
        final pending = [...?g['pendingMod'] as List?];
        final i = pending.indexWhere((e) => (e['to'] as List).contains(from));
        if (i < 0 || pending[i]['event']['base'] != ack - 1) return;
        final to = [...pending[i]['to'] as List]..remove(from);
        if (to.isEmpty) {
          pending.removeAt(i);
        } else {
          pending[i] = {'event': pending[i]['event'], 'to': to};
        }
        final next = Chat(state.map(g))..['pendingMod'] = pending;
        await _saveControl(g, next);
        _resumeModeration(from);
      } else if (cmd is Map && await _authorized(g, from, cmd, now(), true)) {
        await _commitControl(g, from, cmd, now());
        _resumeModeration();
      } else if (cmd is Map && _msgWireId(cmd['request'])) {
        fire(_sendControl(g, from, {'refused': cmd['request']}));
      }
    } else if (from == owner) {
      if (cmd is Map && cmd['op'] == 'advance' && cmd['base'] is int) {
        final base = cmd['base'] as int;
        if (base == g.revision) {
          final next = Chat(state.map(g))
            ..['groupRevision'] = base + 1
            ..remove('requestMod');
          final photo = cmd['groupPhoto'];
          if (validGroupPhoto(photo)) {
            next.put('groupPhoto', photo == '' ? null : photo);
          }
          await _saveControl(g, next);
        }
        if (base >= 0 && base < g.revision) {
          fire(_sendControl(g, from, {'ack': base + 1}));
        }
        return;
      }
      if (body['refused'] is String &&
          g['requestMod'] is Map &&
          body['refused'] == (g['requestMod'] as Map)['request']) {
        final next = Chat(state.map(g))
          ..remove('requestMod')
          ..['modRefused'] = true;
        await _saveControl(g, next);
        return;
      }
      if (cmd is! Map ||
          cmd['base'] is! int ||
          cmd['at'] is! int ||
          cmd['actor'] is! String) {
        return;
      }
      final base = cmd['base'] as int;
      if (base == g.revision &&
          await _authorized(g, cmd['actor'], cmd, cmd['at'], false)) {
        await _commitControl(g, cmd['actor'], cmd, cmd['at']);
      }
      if (base >= 0 && base < g.revision) {
        fire(_sendControl(g, from, {'ack': base + 1}));
      }
    }
  });

  void _resumeModeration([String? only]) {
    final q = _delivery;
    if (q.closed) return;
    _resumeAuthority(only);
    for (final g in state.chats) {
      if (g.type != 'group' || g['owner'] == null || g.frozen) continue;
      final events = <String, Map>{};
      if (g['owner'] == me.id) {
        for (final item in g['pendingMod'] as List? ?? const []) {
          for (final peer in item['to'] as List) {
            events.putIfAbsent(peer, () => item['event']);
          }
        }
      } else if (g['requestMod'] case final Map req) {
        events[g['owner'] as String] = req;
      }
      for (final entry in events.entries) {
        final peer = entry.key, key = (g.id, peer);
        if (only != null && only != peer ||
            !_rosterKnown(g, peer) ||
            !q.syncing.add(key)) {
          continue;
        }
        fire(
          _sendControl(g, peer, {'event': entry.value}).whenComplete(() {
            q.syncing.remove(key);
            if (!q.closed && g['owner'] == me.id && g['pendingMod'] is List) {
              final next = (g['pendingMod'] as List)
                  .where((e) => (e['to'] as List).contains(peer))
                  .firstOrNull;
              if (next != null &&
                  next['event']['base'] != entry.value['base']) {
                _resumeModeration(peer);
              }
            }
          }),
        );
      }
    }
  }

  Future<void> _sendControl(
    Chat g,
    String id,
    Map<String, Object?> fields, {
    bool cancelled = false,
  }) async {
    final q = _delivery, peer = contactOf(id);
    if (peer == null) return;
    bool active() =>
        !q.closed &&
        (cancelled
            ? chatOf(g.id) == null && fields['ack'] is int
            : identical(chatOf(g.id), g)) &&
        identical(contactOf(id), peer) &&
        peer.request == null &&
        !peer.conflict &&
        (g.members?.contains(id) == true ||
            fields['ack'] is int && g['owner'] == id ||
            g['owner'] == me.id &&
                fields['event'] is Map &&
                (fields['event'] as Map)['op'] == 'excluded');
    if (!active() ||
        mobile.allOff ||
        _suspendTraffic ||
        (!_reachable(id) && !mobile._canUsePrivate(id))) {
      return;
    }
    final body = {'t': 'groupMod1', 'g': g.id, ...fields};
    try {
      if (state.settings.maximum || !_direct(id)) {
        await mobile._postGroup(id, body, active);
      } else {
        final packet = await buildPacket(peer, body);
        if (active() &&
            !state.settings.maximum &&
            !mobile.allOff &&
            !_suspendTraffic) {
          await transmit(packet);
        }
      }
    } catch (e) {
      diagLog('group sync ${e.runtimeType}');
    }
  }
}
