part of 'messenger_core.dart';

// Control frames are Signal-sealed. Like chunks, the outer tag prevents
// automatic forwarding over the slow LoRa bridge.
const _transferTag = 3;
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
    final box = await mesh.signalSeal(hex(tag), utf8(jsonEncode(body)));
    return encodePacket(
      type: PacketType.data,
      dest: tag,
      payload: concat([
        [_transferTag],
        box,
      ]),
    );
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
    if (q.closed || m.unsent || peer == null || truthy(peer.request)) {
      return null;
    }
    final challenge = hex(random(16));
    final key = '$rid/$aid/$challenge';
    final answer = Completer<_TransferReply?>();
    q.checks[key] = answer;
    try {
      final packet = await _control(peer, {
        't': 'fileCheck',
        'id': m.id,
        'aid': aid,
        'q': challenge,
        'n': total,
        'g': ?groupOf(m.chatId),
      });
      if (q.closed ||
          m.unsent ||
          !identical(contactOf(rid), peer) ||
          (directOnly && !_direct(rid))) {
        return null;
      }
      final r = await transmit(
        packet,
        tm('fileCheck'),
        _localLink(rid)?.node ?? 'local',
      );
      if (!r.ok && !answer.isCompleted) return null;
      final result = await answer.future.timeout(
        Duration(milliseconds: tm('fileCheck')),
        onTimeout: () => null,
      );
      if (result == null || result.stored.any((i) => i >= total)) return null;
      return result;
    } catch (_) {
      return null;
    } finally {
      q.checks.remove(key);
    }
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
      if (waiter == null || waiter.isCompleted) return;
      final bits = raw['bits'];
      if (bits is! String || bits.length > 128) return;
      final flags = unb64(bits);
      final stored = <int>{
        for (int i = 0; i < flags.length * 8; i++)
          if ((flags[i >> 3] & (1 << (i & 7))) != 0) i,
      };
      waiter.complete((complete: raw['complete'] == true, stored: stored));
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
        record['status'] == 'received';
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
    if (!q.closed && identical(contactOf(f), peer)) {
      fire(transmit(response, tm('fileCheck'), _localLink(f)?.node ?? 'local'));
    }
  }
}
