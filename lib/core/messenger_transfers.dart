part of 'messenger_core.dart';

// Control frames are Signal-sealed. Like chunks, the outer tag prevents
// automatic forwarding over the slow LoRa bridge.
const _transferTag = 3;
typedef _FileRoute = ({String via, String medium});
typedef _TransferCheck = ({
  String via,
  String packet,
  Completer<_TransferReply?> answer,
});
typedef _TransferReply = ({bool complete, Set<int> stored});
typedef _TransferData = ({
  Uint8List id,
  Uint8List key,
  Uint8List ct,
  Uint8List sha256,
  bool resumed,
});

extension _Transfers on _Base {
  bool _direct(String id) => _localLink(id) != null;

  // Store the exact encrypted bytes before sending. Never encrypt new data
  // with an old GCM nonce. Db additionally seals this record with the vault.
  Future<_TransferData?> _prepare(Msg m, Uint8List plain) async {
    final session = _delivery;
    final path = 'send/${m.id}';
    final cached = await db.getBin('transfers', path);
    if (m.unsent || session.closed) return null;
    if (cached != null && cached.length == plain.length + 48 + 28) {
      final ct = Uint8List.sublistView(cached, 48);
      return (
        id: cached.sublist(0, 16),
        key: cached.sublist(16, 48),
        ct: ct,
        sha256: Uint8List.fromList(c.sha256.convert(ct).bytes),
        resumed: true,
      );
    }
    final enc = await encryptFile(plain);
    if (m.unsent || session.closed) return null;
    final id = newId();
    await db.putBin('transfers', path, concat([id, enc.key, enc.ct]));
    if (m.unsent) await db.del('transfers', path);
    if (m.unsent || session.closed) return null;
    return (
      id: id,
      key: enc.key,
      ct: enc.ct,
      sha256: enc.sha256,
      resumed: false,
    );
  }

  Future<Uint8List> _control(Contact peer, Map<String, Object?> body) async {
    final tag = tagOf(peer);
    final box = await _sealFor(peer, utf8(jsonEncode(body)));
    return encodePacket(
      type: PacketType.data,
      dest: tag,
      payload: concat([
        [_transferTag],
        box,
      ]),
    );
  }

  // Take an immutable snapshot. The same Neighbor object changes medium
  // in place, even when the phone keeps its node identifier.
  _FileRoute? _fileRoute(String id, bool directOnly) {
    if (internet.radioOnly ||
        state.settings.maximum ||
        mobile.allOff ||
        _suspendTraffic) {
      return null;
    }
    final n = state.settings.nearbyOff ? null : _localLink(id);
    if (_peer(id, cellular: false) != null) {
      return (via: 'p2pWifi', medium: 'p2pWifi');
    }
    if (n != null &&
        const {
          'wifi',
          'wifi-aware',
          'wifi-direct',
          'aware',
          'lan',
        }.contains(n.medium)) {
      return (via: n.node, medium: n.medium);
    }
    if (_peer(id, cellular: true) != null) {
      return (via: 'p2pMobile', medium: 'p2pMobile');
    }

    if (relayConnected(id)) return (via: 'mqttRelay', medium: 'mqttRelay');
    if (n != null) return (via: n.node, medium: n.medium);
    return directOnly ? null : (via: 'local', medium: 'mesh');
  }

  bool _isPeerRoute(_FileRoute route) =>
      route.via == 'p2pWifi' ||
      route.via == 'p2pMobile' ||
      route.via == 'mqttRelay';

  SealedLink? _filePeer(String id, _FileRoute route) => route.via == 'mqttRelay'
      ? _relayFor(id)
      : _peer(id, cellular: route.via == 'p2pMobile');
  Future<TxResult> _sendFileFrame(
    String id,
    _FileRoute route,
    Uint8List packet,
    int timeout,
  ) async {
    if (!_isPeerRoute(route)) return transmit(packet, timeout, route.via);
    final link = _filePeer(id, route);
    final c = contactOf(id);
    if (link == null || c == null) return txFail;
    final data = decodePacket(packet).payload;
    // Control records are already Signal sealed. Wrap encrypted chunks in
    // Signal too, so no unverified frame can allocate storage on this path.
    final sealed = data.first == _transferTag
        ? data.sublist(1)
        : await _sealFor(
            c,
            utf8(jsonEncode({'t': 'peerChunk1', 'data': b64(data)})),
          );
    final sent = await link.send(sealed);
    return (ok: sent, hops: null, error: false);
  }

  Future<TxResult> _sendAttachmentTo(
    Msg m,
    String rid,
    _TransferData enc,
    Map<String, Object?> body, {
    required bool directOnly,
    required void Function(int delta, int reused) progress,
  }) async {
    final session = _delivery;
    final peer = contactOf(rid);
    if (peer == null) return txFail;
    bool active() =>
        !session.closed &&
        !m.unsent &&
        !m.retryPaused &&
        !peer.conflict &&
        (m.undelivered?.contains(rid) ?? false) &&
        identical(contactOf(rid), peer) &&
        !truthy(peer.request) &&
        _currentRecipient(m, rid) &&
        recipientsOf(m.chatId).contains(rid);
    final dest = tagOf(peer);
    final total = body['chunks'] as int;
    final aid = body['attId'] as String;
    var checkFirst = enc.resumed || body['kind'] == 'file';
    _TransferReply? missing;
    var repaired = false;
    var failures = 0;
    var switches = 0;
    var credited = 0;
    final reused = <int>{};
    void credit(int count, [int saved = 0]) {
      progress(count - credited, saved);
      credited = count;
    }

    while (active()) {
      final path = _fileRoute(rid, directOnly);
      if (path == null) return txFail;
      // Once a direct route is in use, losing it must not broadcast chunks
      // or the decryption descriptor to unrelated neighbors.
      if (path.via != 'local') directOnly = true;
      final check =
          missing ??
          (checkFirst
              ? await _checkTransfer(m, rid, aid, total, directOnly: directOnly)
              : null);
      missing = null;
      if (!active() || (checkFirst && check == null)) return txFail;
      if (check?.complete == true) {
        credit(total);
        return (ok: true, hops: null, error: false);
      }
      final stored = check?.stored ?? const <int>{};
      final previous = reused.length;
      reused.addAll(stored);
      credit(stored.length, reused.length - previous);
      final current = _fileRoute(rid, directOnly);
      if (current == null) return txFail;
      if (current.via != 'local') directOnly = true;
      final window = switch (current.medium) {
        'ble' || 'p2pWifi' || 'p2pMobile' || 'mqttRelay' => 1,
        'l2cap' => 2,
        _ => chunkWindow,
      };
      var next = 0;
      var interrupted = false;
      Future<void> worker() async {
        while (!interrupted && next < total) {
          if (!active() || _fileRoute(rid, directOnly) != current) {
            interrupted = true;
            return;
          }
          final index = next++;
          if (stored.contains(index)) continue;
          final r = await _sendFileFrame(
            rid,
            current,
            encodePacket(
              type: PacketType.data,
              dest: dest,
              payload: chunkPayload(enc.id, enc.ct, index, total),
            ),
            tm('chunkAck'),
          );
          if (!r.ok || !active()) {
            interrupted = true;
            return;
          }
          credit(credited + 1);
          // Keep the receiver's bounded queue and shared relay responsive.
          if (current.via == 'mqttRelay' && next < total) await sleep(150);
        }
      }

      await Future.wait([
        for (var w = 0; w < min(total, window); w++) worker(),
      ]);
      if (!active()) return txFail;
      final after = _fileRoute(rid, directOnly);
      if (after == null) return txFail;
      if (after != current) {
        if (++switches > 4) return txFail;
        // Reconcile all outstanding fragments in one authenticated exchange.
        checkFirst = true;
        continue;
      }
      if (interrupted) {
        if (++failures >= tm('tries')) return txFail;
        await sleep(tm('retry'));
        checkFirst = true;
        continue;
      }

      final TxResult result = _isPeerRoute(current)
          ? (
              ok: await _peerSend(
                peer,
                body,
                active,
                selected: _filePeer(rid, current),
              ),
              hops: null,
              error: false,
            )
          : await _routeMessage(
              m,
              rid,
              body,
              radio: false,
              automatic: directOnly,
            );
      if (!active()) return txFail;
      // The descriptor may have arrived even when its transport ACK was lost.
      // Only a sealed storage receipt can complete this recipient.
      final receipt = await _checkTransfer(
        m,
        rid,
        aid,
        total,
        directOnly: directOnly,
      );
      if (!active() || receipt == null) return txFail;
      if (receipt.complete) {
        if (result.ok && _isPeerRoute(current)) {
          m['deliveryRoute'] = current.via;
        }
        return (ok: true, hops: result.hops, error: false);
      }
      // A transport ACK can precede a failed write on the receiving phone.
      // Repair one partial file, but never loop on an unavailable disk.
      if (repaired ||
          receipt.stored.isEmpty ||
          receipt.stored.length >= total) {
        return txFail;
      }
      repaired = true;
      missing = receipt;
    }
    return txFail;
  }

  Future<_TransferReply?> _checkTransfer(
    Msg m,
    String rid,
    String aid,
    int total, {
    required bool directOnly,
  }) async {
    final q = _delivery;
    final peer = contactOf(rid);
    if (peer == null) return null;
    bool active() =>
        !q.closed &&
        !m.unsent &&
        !m.retryPaused &&
        !peer.conflict &&
        (m.undelivered?.contains(rid) ?? false) &&
        identical(contactOf(rid), peer) &&
        !truthy(peer.request) &&
        _currentRecipient(m, rid);
    for (var attempt = 0; attempt < 3 && active(); attempt++) {
      final challenge = hex(random(16));
      final key = '$rid/$aid/$challenge';
      final answer = Completer<_TransferReply?>();
      final packet = await _control(peer, {
        't': 'fileCheck',
        'id': m.id,
        'aid': aid,
        'q': challenge,
        'n': total,
        'g': ?groupOf(m.chatId),
      });
      if (!active()) return null;
      final route = _fileRoute(rid, directOnly);
      if (route == null) return null;
      if (route.via != 'local') directOnly = true;
      final packetId = pktId(packet);
      q.checks[key] = (via: route.via, packet: packetId, answer: answer);
      try {
        final r = await _sendFileFrame(rid, route, packet, tm('fileCheck'));
        if (r.ok || answer.isCompleted) {
          final result = await answer.future.timeout(
            Duration(milliseconds: tm('fileCheck')),
            onTimeout: () => null,
          );
          if (!active()) return null;
          if (_fileRoute(rid, directOnly) != route) continue;
          if (result != null) {
            if (result.stored.any((i) => i >= total)) return null;
            return result;
          }
        }
        // Do not repeatedly query an incompatible peer on a stable link.
        if (_fileRoute(rid, directOnly) == route) return null;
      } finally {
        q.checks.remove(key);
      }
    }
    return null;
  }

  // The fragment and its counter are separate vault writes. Rebuild stale
  // counters from authenticated rows instead of discarding a whole transfer.
  Future<Set<int>> _storedParts(String aid, int total) async {
    final meta = pending[aid];
    if (meta != null && meta['total'] != total) return {};
    final paths = await db.keysByPrefix('chunks', aid);
    final indices = <int>{};
    for (final path in paths) {
      final i = int.tryParse(path.substring(aid.length + 1));
      if (i != null && i >= 0 && i < total && path == '$aid/$i') {
        indices.add(i);
      }
    }
    if (meta == null && indices.isEmpty) return {};
    if (meta?['count'] == indices.length && indices.length == paths.length) {
      return indices;
    }
    var bytes = 0;
    for (final i in indices.toList()) {
      final row = await _readPart(aid, i);
      if (row == null) {
        indices.remove(i);
      } else {
        bytes += row.length;
      }
    }
    final used = pendingBytes() - (meta?['bytes'] as int? ?? 0);
    if (used + bytes > maxPending) return {};
    pending[aid] = {
      'ts': meta?['ts'] ?? now(),
      'total': total,
      'count': indices.length,
      'bytes': bytes,
    };
    await db.put('kv', 'pending', pending);
    return indices;
  }

  Future<Uint8List?> _readPart(String aid, int index) async {
    final path = '$aid/$index';
    try {
      final bytes = await db.getBin('chunks', path);
      if (bytes == null || (bytes.isNotEmpty && bytes.length <= chunkSize)) {
        return bytes;
      }
    } on RipploError catch (e) {
      if (e.code != 'decrypt_failed') rethrow;
    }
    // A broken vault record must not be offered as a reusable fragment.
    await db.del('chunks', path);
    return null;
  }

  Future<void> _recoverTransfers() async {
    final session = _delivery;
    for (final path in await db.keysByPrefix('kv', 'ptr')) {
      if (session.closed) return;
      final aid = path.substring(4);
      if (!_msgAttIdRe.hasMatch(aid)) continue;
      try {
        final ptr = await db.get('kv', path);
        if (ptr is! Map || ptr['msg'] is! Map) continue;
        final msg = Map<String, Object?>.from(ptr['msg'] as Map);
        final total = msg['chunks'];
        final from = ptr['f'];
        if (from is! String ||
            !consented(contactOf(from)) ||
            msg['attId'] != aid ||
            !_msgWireId(msg['id']) ||
            total is! int ||
            total < 1 ||
            total > maxChunks ||
            (ptr['ts'] is int && (ptr['ts'] as int) < now() - pendingTtl)) {
          await discard(aid);
          continue;
        }
        final chat = routeChat(from, msg);
        final mid = '$from.${msg['id']}';
        if (chat == null ||
            chatOf(chat) == null ||
            unsent.contains(mid) ||
            await db.hasMsg(mid)) {
          await discard(aid);
          continue;
        }
        if ((await _storedParts(aid, total)).length == total &&
            !session.closed) {
          await tryFinish(aid);
        }
      } catch (_) {
        // Leave an unreadable transfer for a later attempt. Others can finish.
      }
    }
  }

  Future<void> _onTransfer(Uint8List payload) async {
    final q = _delivery;
    if (q.closed || payload.length < 2) return;
    final opened = await mesh.signalOpen(Uint8List.sublistView(payload, 1));
    await _transferOpened(opened);
  }

  Future<void> _transferOpened(Opened opened, {SealedLink? reply}) async {
    final q = _delivery;
    final ids = deriveIds(opened.ik);
    final f = ids.ripploId;
    final peer = contactOf(f);
    if (q.closed ||
        hex(ids.tag) != opened.tag ||
        peer == null ||
        truthy(peer.request)) {
      return;
    }
    final raw = jsonDecode(unutf8(opened.plaintext));
    if (raw is! Map<String, dynamic>) return;
    final aid = raw['aid'], challenge = raw['q'];
    if (aid is! String ||
        !_msgAttIdRe.hasMatch(aid) ||
        challenge is! String ||
        !_msgAttIdRe.hasMatch(challenge)) {
      return;
    }
    if (raw['t'] == 'fileState') {
      final waiter = q.checks['$f/$aid/$challenge'];
      if (waiter == null || waiter.answer.isCompleted) return;
      final bits = raw['bits'];
      if (bits is! String || bits.length > 128) return;
      final flags = unb64(bits);
      final stored = <int>{
        for (int i = 0; i < flags.length * 8; i++)
          if ((flags[i >> 3] & (1 << (i & 7))) != 0) i,
      };
      waiter.answer.complete((
        complete: raw['complete'] == true,
        stored: stored,
      ));
      // A sealed answer is stronger evidence than the transport ACK and can
      // arrive first. Release the matching timer without touching a new query.
      settle(waiter.packet, txFail);
      return;
    }
    final id = raw['id'], total = raw['n'];
    if (!consented(peer) ||
        raw['t'] != 'fileCheck' ||
        !_msgWireId(id) ||
        total is! int ||
        total < 1 ||
        total > maxChunks ||
        routeChat(f, raw) == null) {
      return;
    }
    final mid = '$f.$id';
    if (unsent.contains(mid)) return;
    await db.waitForMessage(mid);
    final record = await db.get('messages', mid);
    final complete =
        record is Map &&
        record['att'] is Map &&
        record['att']['attId'] == aid &&
        record['chatId'] == routeChat(f, raw) &&
        record['status'] == 'received' &&
        await db.has('blobs', aid);
    final flags = Uint8List((total + 7) ~/ 8);
    await dropExpired();
    if (!complete) {
      for (final index in await _storedParts(aid, total)) {
        flags[index >> 3] |= 1 << (index & 7);
      }
    }
    if (q.closed || !identical(contactOf(f), peer)) return;
    final response = await _control(peer, {
      't': 'fileState',
      'aid': aid,
      'q': challenge,
      'bits': b64(flags),
      'complete': complete,
    });
    if (!q.closed && !internet.radioOnly && identical(contactOf(f), peer)) {
      if (reply != null) {
        await reply.send(decodePacket(response).payload.sublist(1));
        return;
      }
      fire(transmit(response, tm('fileCheck'), _localLink(f)?.node ?? 'local'));
    }
  }
}
