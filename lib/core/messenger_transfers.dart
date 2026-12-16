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
  bool _direct(String id) {
    final n = neighborOf(id, nodeOf(id));
    return n != null &&
        !n.bridge &&
        n.medium != 'lora' &&
        !bridges.contains(n.node);
  }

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
      final r = await transmit(packet, tm('fileCheck'));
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
      // A shutdown may have interrupted the two writes in onChunk.
      // Never advertise parts that can no longer be reassembled.
      final meta = pending[aid];
      final paths = await db.keysByPrefix('chunks', aid);
      if (meta != null &&
          meta['total'] == total &&
          meta['count'] == paths.length) {
        for (final path in paths) {
          final index = int.tryParse(path.substring(aid.length + 1));
          if (index != null && index >= 0 && index < total) {
            flags[index >> 3] |= 1 << (index & 7);
          }
        }
      } else if (meta == null ? paths.isNotEmpty : meta['total'] == total) {
        await discard(aid);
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
      fire(transmit(response, tm('fileCheck')));
    }
  }
}
