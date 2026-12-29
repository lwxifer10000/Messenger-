part of 'messenger_core.dart';

// Each invitation is bound to ONE local SimpleX connection. Only a digest of
// the shared invitation is needed for the proof, never the invitation itself.
// This state is encrypted by the vault and excluded from backup with SMP state.
extension _RemotePairing on MobileFallback {
  SignalPreKeys? get _preKeys {
    final native = _core.mesh;
    return native is SignalPreKeys ? native as SignalPreKeys : null;
  }

  String get _inviteRoot => '$_setting/invites';
  bool _joining(String id) => _invites.values.any((v) => v['peer'] == id);
  String _hashJoin(String frame) => b64url(c.sha256.convert(utf8(frame)).bytes);

  Iterable<int> get _unusedInvites => _invites.keys.where((conn) {
    final row = _invites[conn]!;
    return row['peer'] == null &&
        !_accepting.contains(conn) &&
        row['expires'] > now();
  });

  // Drop the local authorization, even while offline. A late SimpleX packet
  // cannot install a route without this ticket. Existing routes are separate.
  Future<void> _revokeInvites(String? ticket) async {
    final unused = _unusedInvites
        .where((conn) => ticket == null || _invites[conn]!['ticket'] == ticket)
        .toList();
    await Future.wait(unused.map(_discardInvite));
  }

  Future<void> _recordInvite(int conn, Map<String, dynamic> row) async {
    await _core.db.put('kv', '$_inviteRoot/$conn', row);
    if (!enabled || _closed) {
      if (!enabled) await _core.db.del('kv', '$_inviteRoot/$conn');
      throw RipploError('invite_network');
    }
    _invites[conn] = row;
    _core.state.touch();
    _lastSync = 0;
  }

  Future<void> _discardInvite(int conn) async {
    final removed = _invites.remove(conn);
    if (removed != null) _core.state.touch();
    _joinDelay.remove(conn);
    _retryJoin.remove(conn);
    await _core.db.del('kv', '$_inviteRoot/$conn');
  }

  Future<void> _restoreInvites() async {
    for (final key in await _core.db.keysByPrefix('kv', _inviteRoot)) {
      final conn = int.tryParse(key.split('/').last);
      final v = await _core.db.get('kv', key);
      if (conn != null &&
          v is Map &&
          v['ticket'] is String &&
          v['expires'] is int &&
          v['expires'] > now() &&
          _invites.length < maxTokens) {
        _invites[conn] = Map<String, dynamic>.from(v);
      } else {
        await _core.db.del('kv', key);
      }
    }
  }

  Future<SimplexChat> _inviteEngine() async {
    if (!_allowed || offline) throw RipploError('invite_network');
    await sync();
    final engine = _client;
    if (engine == null ||
        (_tor && !torReady) ||
        !engine.running ||
        !_allowed ||
        offline ||
        _invites.length >= maxTokens) {
      throw RipploError('invite_network');
    }
    return engine;
  }

  Future<String> _createInvite({String? target}) async {
    final identity = target == null ? null : _core.contactOf(target)?.ik;
    final engine = await _inviteEngine();
    final pending = await engine.invite();
    final url = encodeRemoteInvite(
      checkCard(_core.me.card),
      pending.link,
      singleUse: _preKeys != null,
    );
    final offer = parseRemoteInvite(url)!;
    await _recordInvite(pending.connection, {
      if (target != null) ...{'target': target, 'expectedKey': identity},
      'ticket': offer.ticket,
      'singleUse': offer.singleUse,
      'expires': offer.expires,
    });
    return url;
  }

  // Distinct domains for each direction. This challenges the Signal identity
  // with the exact ticket and bundle. Nearby verification uses a 32-byte
  // nonce, so those proofs cannot be reused in this exchange.
  Future<Uint8List> _mac(
    String type,
    String ticket,
    Uint8List other,
    Uint8List card, {
    required bool sending,
  }) {
    final tags = deriveIds(other).tag;
    final mine = _core.me.tag;
    final n = concat([
      utf8('Messenger/SMP/invite/$type/'),
      unb64url(ticket),
      c.sha256.convert(card).bytes,
    ]);
    return _core.mesh.signalProof(
      other,
      n,
      sending ? tags : mine,
      sending ? mine : tags,
    );
  }

  Future<String> _proof(String type, String ticket, Uint8List other) async {
    var card = _core.me.card;
    if (type == 'J2' || type == 'A2') {
      final keys = await _preKeys!.signalInvite(other);
      card = concat([encodeCard(_core.me.name, keys.card), keys.single]);
    }
    final mac = await _mac(type, ticket, other, card, sending: true);
    return '$type.${b64url(mac)}.${b64url(card)}';
  }

  bool _eligible(String id, Uint8List ik) {
    final peer = _core.contactOf(id);
    return _allowed &&
        id != _core.me.id &&
        (peer == null
            ? !_all || selected(id)
            : _known(id) && peer.ik == b64(ik));
  }

  Future<void> _enroll(String id) async {
    if (!_all && !selected(id)) {
      await _saveSelection(false, {..._exceptions, id});
    }
  }

  Future<Contact> _joinInvite(RemoteInvite offer, {bool repair = false}) async {
    final id = offer.id;
    if (id == _core.me.id) throw RipploError('self');
    if (!_busy.add(id)) throw RipploError('invite_network');
    try {
      if (!_eligible(id, offer.ik)) throw RipploError('invite_network');
      final existing = _core.contactOf(id);
      if (existing != null &&
          ((paired(id) && !repair) ||
              _invites.values.any(
                (r) => r['peer'] == id && r['ticket'] == offer.ticket,
              ))) {
        return existing;
      }
      final row = await _core.db.get('kv', _key(id));
      if (row is Map && row['ticketHash'] == offer.ticket && existing != null) {
        return existing;
      }
      final repaired = _spares[id]?[MobileFallback._repairLane];
      if (existing != null && repaired != null) {
        final saved = await _core.db.get('kv', '${_key(id)}/$repaired');
        if (saved is Map && saved['ticketHash'] == offer.ticket) return existing;
      }
      if ((row != null && !repair) || _joining(id)) {
        throw RipploError('invite_used');
      }
      final engine = await _inviteEngine();
      final singleUse = offer.singleUse && _preKeys != null;
      final frame = await _proof(
        singleUse ? 'J2' : 'J1',
        offer.ticket,
        offer.ik,
      );
      if (!_eligible(id, offer.ik) || offline) {
        throw RipploError('invite_network');
      }
      final conn = await engine.join(offer.link);
      if (!_eligible(id, offer.ik) ||
          !identical(existing, _core.contactOf(id))) {
        throw RipploError('invite_network');
      }
      await _enroll(id);
      await _recordInvite(conn, {
        'ticket': offer.ticket,
        'expires': offer.expires,
        'peer': id,
        if (repair) 'repair': true,
        'ik': b64(offer.ik),
        'frame': frame,
        'singleUse': singleUse,
      });
      // Do not open a route or install a Signal session before confirmation.
      return existing ??
          await _core.addContact(
            id: id,
            name: offer.name,
            ik: b64(offer.ik),
            card: null,
            addedVia: 'link',
          );
    } on SxException catch (e) {
      throw RipploError(
        e.code == 'sxBadLink' ? 'invite_used' : 'invite_network',
      );
    } finally {
      _busy.remove(id);
      fire(sync());
    }
  }

  Future<void> _processInvites(
    SimplexChat engine,
    Map<int, SxContact> links,
    bool Function() current,
  ) async {
    for (final entry in _invites.entries.toList()) {
      if (!current()) return;
      final conn = entry.key, row = entry.value;
      final peer = links[conn];
      if (row['expires'] <= now()) {
        await _discardInvite(conn);
        continue;
      }
      if (peer == null) continue;
      // Do not fetch an unchanged chat on every unrelated SMP event.
      if (row['checked'] == peer.latest &&
          (row['peer'] == null || (_retryJoin[conn] ?? 0) > now())) {
        continue;
      }
      final joining = row['peer'] != null;
      if (joining && (!_known(row['peer']) || _busy.contains(row['peer']))) {
        continue;
      }
      bool active() =>
          current() && identical(_invites[conn], row) && row['expires'] > now();
      try {
        final page = await engine.packets(peer.id, row['cursor'] ?? 0);
        if (!active()) continue;
        for (final frame in page.frames) {
          if (!active()) break;
          // A J2 request only accepts an authenticated A2. Old readers
          // can still place a J1 request on a new single-use connection.
          final enhanced = joining
              ? row['singleUse'] == true
              : frame.startsWith('J2.');
          if (enhanced && (row['singleUse'] != true || _preKeys == null)) {
            continue;
          }
          final type = joining
              ? (enhanced ? 'A2' : 'A1')
              : (enhanced ? 'J2' : 'J1');
          if (!frame.startsWith('$type.')) continue;
          final parts = frame.split('.');
          if (parts.length != 3 ||
              parts[1].length != 43 ||
              parts[2].length > (enhanced ? 5000 : 2600)) {
            continue;
          }
          ParsedCard card;
          Uint8List? single;
          try {
            final payload = unb64url(parts[2]);
            if (enhanced) {
              final offset = payload.length - _core.own.bundle.length;
              if (offset <= 0) continue;
              card = checkCard(payload.sublist(0, offset));
              single = payload.sublist(offset);
            } else {
              card = checkCard(payload);
            }
            if (joining &&
                (row['ik'] != b64(card.ik) || row['peer'] != card.id)) {
              continue;
            }
            if (row['target'] != null &&
                (row['target'] != card.id || row['expectedKey'] != b64(card.ik) ||
                    !_known(card.id))) {
              continue;
            }
            if (!_eligible(card.id, card.ik)) continue;
            final expected = await _mac(
              type,
              row['ticket'],
              card.ik,
              payload,
              sending: false,
            );
            if (!equal(expected, unb64url(parts[1]))) continue;
          } on FormatException {
            continue;
          } on RipploError {
            continue;
          }
          if (!active() || !_busy.add(card.id)) {
            throw StateError('pairing busy');
          }
          _accepting.add(conn);
          try {
            await _completeInvite(peer, row, card, single, frame, active);
          } finally {
            _accepting.remove(conn);
            _busy.remove(card.id);
          }
          break;
        }
        if (!active()) continue;
        if (page.cursor > (row['cursor'] ?? 0)) {
          row['cursor'] = page.cursor;
          if (page.cursor >= peer.latest) row['checked'] = peer.latest;
          await _core.db.put('kv', '$_inviteRoot/$conn', row);
        }
        if (joining &&
            active() &&
            _known(row['peer']) &&
            (_retryJoin[conn] ?? 0) <= now()) {
          // SMP queues an accepted request while the inviter is away.
          // Back off duplicates, but allow a quicker retry on reconnect.
          final delay = _joinDelay[conn] ?? 10000;
          _retryJoin[conn] = now() + delay;
          _joinDelay[conn] = (delay * 3).clamp(10000, 900000);
          await engine
              .send(peer.id, row['frame'])
              .timeout(Duration(milliseconds: _core.tm('smpHandoff')));
        }
      } catch (_) {
        // A temporary failure on one invitation must not block other chats.
        // Leave the cursor before a failed handshake for the next sync.
      }
    }
  }

  Future<void> _sendConfirmation(
    SimplexChat engine,
    SxContact peer,
    Map row,
  ) async {
    if (row['until'] <= now()) return;
    try {
      await engine
          .send(peer.id, row['reply'] as String)
          .timeout(Duration(milliseconds: _core.tm('smpHandoff')));
      row.remove('replyPending');
      row['confirmedAt'] = now();
      _retryReply.remove(peer.connection);
    } on Exception {
      _retryReply[peer.connection] = now() + 5000;
    }
  }

  Future<void> _completeInvite(
    SxContact peer,
    Map row,
    ParsedCard card,
    Uint8List? single,
    String frame,
    bool Function() active,
  ) async {
    final id = card.id, conn = peer.connection;
    final key = _key(id);
    final prior = await _core.db.get('kv', key);
    if (!active() || !_eligible(id, card.ik)) return;
    // An ordinary Messenger invitation can also restore a missing route.
    // The verified card proof above must match the pinned identity on file.
    // A verified, freshly authenticated invitation can repair a one-sided
    // association even when our local native contact still reports ready.
    // On the first successful scan after a sync failure, torReady is
    // published only at the end of the scan. Keep this proof for replay.
    if (prior != null && _tor && !torReady) {
      throw StateError('pairing route recovering');
    }
    final restore = _verifiedForRepair(id) && !_core.state.hidesChat(id) &&
        _core.contactOf(id)?.ik == b64(card.ik);
    final parallel = restore && paired(id) && prior is Map &&
        prior['conn'] is int && prior['conn'] != conn;
    if (parallel && (_slots.containsValue(conn) ||
        _spares.values.any((lanes) => lanes.containsValue(conn)))) {
      await _discardInvite(conn);
      return;
    }
    final replacing = (row['target'] == id || row['repair'] == true || restore) &&
        _known(id) && !paired(id) && prior is Map &&
        prior['conn'] is int &&
        (prior['replyPending'] != true ||
            (prior['until'] is int && prior['until'] <= now()));
    if (!parallel && !replacing && prior != null && (prior is! Map || prior['conn'] != conn)) {
      await _discardInvite(conn);
      return;
    }
    final existing = _core.contactOf(id);
    if (single != null && !truthy(existing?.card)) {
      if (await _preKeys!.signalAccept(card.bundle, single) != hex(card.tag)) {
        return;
      }
    } else if (existing != null && !truthy(existing.card)) {
      if (await _core.mesh.signalAddContact(card.bundle) != hex(card.tag)) {
        return;
      }
    }
    if (!active()) return;
    final reply = row['peer'] == null
        ? await _proof(single == null ? 'A1' : 'A2', row['ticket'], card.ik)
        : null;
    if (!active() || !_eligible(id, card.ik)) return;
    await _enroll(id);
    if (!active()) return;
    if (single != null && _core.contactOf(id) == null) {
      // Only the reusable, signed card can be saved, forwarded to group
      // members or used for recovery. Never reinstall the one-time session.
      await _core.addContact(
        id: id,
        name: card.name,
        ik: b64(card.ik),
        card: b64(card.card),
        addedVia: 'link',
      );
    } else {
      await _core.learnCard(card, 'link');
    }
    if (!active() || !_known(id) || (replacing && paired(id))) return;
    bool authorized() => active() && _known(id) &&
        _core.contactOf(id)?.ik == b64(card.ik) &&
        (!parallel || (_verifiedForRepair(id) && !_core.state.hidesChat(id)));
    if (!authorized()) return;
    // Keep the original route and cursor intact until the new lane is
    // durably installed. Its own journal handles lost confirmations.
    await _core.db.put('kv', parallel ? '$key/$conn' : key, {
      'conn': conn,
      'ticketHash': row['ticket'],
      if (reply != null) ...{
        'reply': reply,
        'until': row['expires'],
        'requestHash': _hashJoin(frame),
        'replyPending': true,
      },
    });
    if (!authorized()) {
      _loaded.remove(id);
      return;
    }
    if (parallel) {
      final lanes = {...?_spares[id], MobileFallback._repairLane: conn};
      await _core.db.put('kv', '$key/spares', lanes);
      if (!authorized()) {
        _loaded.remove(id);
        return;
      }
      _spares[id] = lanes;
      _resumeReceiptChecks(id);
      _preferred[id] = peer.id;
      _penaltyUntil.remove(peer.id);
    } else {
      _slots[id] = conn;
    }
    _lastSync = 0;
    _loaded.add(id);
    await _discardInvite(conn);
  }
}
