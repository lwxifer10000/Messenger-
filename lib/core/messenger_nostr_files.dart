part of 'messenger_core.dart';

extension _FileInbox on _Base {
  Future<void> _acceptDescriptor(
    String f,
    Map<String, Object?> m,
    int limit,
  ) async {
    final id = m['id'];
    final sender = contactOf(f);
    if (sender != null &&
        sender.addedVia == 'incoming' &&
        !truthy(sender['cardSent'])) {
      return;
    }
    final aid = m['attId'],
        sha = m['sha256'],
        size = m['size'],
        chunks = m['chunks'],
        key = m['key'];
    if (!_msgWireId(id) ||
        aid is! String ||
        !_msgAttIdRe.hasMatch(aid) ||
        !kinds.contains(m['kind']) ||
        sha is! String ||
        !_msgShaRe.hasMatch(sha)) {
      return;
    }
    if (!isInt(size) ||
        (size as num) < 0 ||
        size > maxFile ||
        !isInt(chunks) ||
        (chunks as num) < 1 ||
        chunks > limit) {
      return;
    }
    if (key is! String || routeChat(f, m) == null) return;
    try {
      if (unb64(key).length != 32) return;
    } on FormatException {
      // A malformed descriptor cannot be fixed by replaying the inbox.
      return;
    }
    if (unsent.contains('$f.$id') || await db.hasMsg('$f.$id')) {
      if (pending.containsKey(aid)) await discard(aid);
      return;
    }
    await db.put('kv', 'ptr/$aid', {
      'f': f,
      'msg': m,
      'silent': silentNow,
      'ts': now(),
    });
    await tryFinish(aid);
  }

  Future<void> _storePart(
    String aid,
    int index,
    int total,
    Uint8List bytes,
    int limit,
  ) async {
    if (total < 1 ||
        total > limit ||
        index >= total ||
        bytes.isEmpty ||
        bytes.length > chunkSize) {
      return;
    }
    await dropExpired();
    // A packet queued on the old socket can arrive after the new route
    // finished assembly. Do not recreate a transfer for a saved file.
    if (!pending.containsKey(aid) && await db.has('blobs', aid)) return;
    final meta =
        pending[aid] ?? {'ts': now(), 'total': total, 'count': 0, 'bytes': 0};
    final key = '$aid/$index';
    if (meta['total'] != total ||
        await db.has('chunks', key) ||
        pendingBytes() + bytes.length > maxPending) {
      return;
    }
    if (!pending.containsKey(aid)) {
      // Preserve the total and expiry even if the first counter write is lost.
      pending[aid] = meta;
      await db.put('kv', 'pending', pending);
    }
    await db.putBin('chunks', key, bytes);
    meta['count'] = (meta['count'] as int) + 1;
    meta['bytes'] = (meta['bytes'] as int) + bytes.length;
    pending[aid] = meta;
    await db.put('kv', 'pending', pending);
    if (meta['count'] == total) await tryFinish(aid);
  }
}

// A Nostr frame is capped at 14,000 bytes including the Signal envelope.
// Keep the original encrypted attachment and a separate, smaller chunk grid.
const _nrPart = 6144;
const _nrWindow = 4;

// An upgraded receiver advertises support in its authenticated receipt.
// The first batch and legacy transfers keep the original four-part format.
bool _adaptiveAttachment(Object? kind) =>
    kind == 'image' || kind == 'file' || kind == 'video';

int _attachmentSpan(Object? value) => value == 16 ? 16 : value == 8 ? 8 : 4;

int _attachmentWait(int attempt, int? previousMs) {
  final base = previousMs == null ? 20000 : (previousMs * 3 + 4000).clamp(15000, 60000).toInt();
  return min(600000, base << (attempt - 1));
}
int _nrCount(int size) => (size + 28 + _nrPart - 1) ~/ _nrPart;

extension _RoutedFiles on MobileFallback {
  bool _mediaAllowed(String id, String chat, DeliveryPath path) {
    if (!eligible(id, path) ||
        _core.chatOf(chat)?.vaultHidden == true ||
        _core.chatOf(id)?.vaultHidden == true ||
        _core.state.insecureStorage ||
        _core.mesh.devCrypto ||
        (chat != id && _core.groupOf(chat) == null)) {
      return false;
    }
    if (path == DeliveryPath.simplex) return true;
    final route = path == DeliveryPath.nostr
        ? PrivateRoute.nostr
        : PrivateRoute.briar;
    return (path != DeliveryPath.nostr || nostrMedia(id)) &&
        _configuredPrivate(id) &&
        _routeReady(id, route) &&
        (chat == id || _groupAllowed(id, chat, route));
  }

  Future<bool> _sendSealed(
    String id,
    DeliveryPath path,
    Map<String, Object?> frame,
    bool Function() active,
  ) async {
    if (!active()) return false;
    if (path == DeliveryPath.simplex) {
      var sent = false;
      try {
        await _post(
          id,
          frame,
          needed: active,
          submitted: (_, _) => sent = true,
        );
      } on TimeoutException {
        if (!_adaptiveAttachment(frame['kind'])) rethrow;
        return false;
      } on SxException {
        return false;
      }
      return sent;
    }
    final link = _private[id]?.link;
    if (link == null) return false;
    final packet = await _core.buildPacket(_core.contactOf(id)!, frame, true);
    bool current() => active() && identical(link, _private[id]?.link);
    if (!current()) return false;
    final route = path == DeliveryPath.nostr
        ? PrivateRoute.nostr
        : PrivateRoute.briar;
    final sent = await link.submit(
      decodePacket(packet).payload,
      current,
      reply: route,
    );
    if (sent == PrivateRoute.nostr) link.wakeNostr(recovery: true);
    return sent == route;
  }

  bool _mediaCandidate(String id, Msg m) =>
      m.att != null &&
      _automatic(m) &&
      (m.undelivered?.contains(id) ?? false) &&
      DeliveryPath.values.any((path) => _mediaAllowed(id, m.chatId, path)) &&
      _core._currentRecipient(m, id) &&
      _core._rosterKnown(_core.chatOf(m.chatId)!, id);

  Map? _fileState(String id, Msg m) {
    final all = m['nrFiles'];
    return all is Map && all[id] is Map ? all[id] as Map : null;
  }

  void _saveFileState(String id, Msg m, Map<String, Object?> entry) {
    final old = m['nrFiles'];
    m['nrFiles'] = <String, Object?>{
      if (old is Map) ...old.cast<String, Object?>(),
      id: entry,
    };
  }

  int _mediaDelay(String id, Msg m) {
    if (!_mediaCandidate(id, m)) return 0;
    final state = _fileState(id, m);
    final last = DeliveryPath.values
        .where((p) => p.name == state?['path'])
        .firstOrNull;
    if (last != null && !_mediaAllowed(id, m.chatId, last)) return 0;
    final at = state?['due'];
    if (at is! int) return 0;
    final left = at - now();
    return left > 0 && left <= 2000000 ? left : 0;
  }

  Future<void> _sendMediaBatch(
    String id,
    Msg m,
    _TransferData enc,
    Map<String, Object?> body,
  ) async {
    if (!_mediaCandidate(id, m) || _mediaDelay(id, m) > 0) return;

    final epoch = _epoch;
    final session = _core._delivery;
    session.clearMedia();
    session.mediaBatch = (mid: m.id, enc: enc, body: body);
    session.mediaExpiry = Timer(const Duration(minutes: 2), session.clearMedia);
    final sha = body['sha256'] as String;
    final old = _fileState(id, m);
    final resume = old?['sha'] == sha;
    final start = resume ? old!['next'] as int : 0;
    final total = _nrCount(m.att!.size);
    if (start < 0 || start >= total) return;
    final attempt = resume ? min(6, (old!['tries'] as int) + 1) : 1;
    final last = DeliveryPath.values
        .where((p) => p.name == old?['path'])
        .firstOrNull;
    final paths = ranked(
      id,
      m,
      rejected: resume && attempt > 1 ? last : null,
    ).where((p) => _mediaAllowed(id, m.chatId, p)).toList();
    if (resume &&
        attempt == 1 &&
        last != null &&
        !impaired(id, last) &&
        paths.remove(last)) {
      paths.insert(0, last);
    }
    for (final (index, path) in paths.indexed) {
      bool valid() =>
          epoch == _epoch &&
          _mediaCandidate(id, m) &&
          _mediaAllowed(id, m.chatId, path) &&
          identical(_core.state.outbox[m.id], m);
      if (!valid()) continue;
      _attempt(id, m, path, index > 0 || (attempt > 1 && last != path));
      final adaptive = path == DeliveryPath.simplex && _adaptiveAttachment(m.att?.kind);
      final span = adaptive && resume && last == path
          ? _attachmentSpan(old?['span']) : _nrWindow;
      final sentAt = now();
      final wait = adaptive
          ? _attachmentWait(attempt, old?['sampleMs'] as int?) + _jitter.nextInt(1000)
          : (30000 << attempt) + _jitter.nextInt(10000);
      final retryKey = (m.id, id);
      session.photoRetries.remove(retryKey)?.cancel();
      _saveFileState(id, m, {
        if (adaptive) 'span': span,
        if (adaptive) 'sentAt': sentAt,
        if (adaptive && resume && last == path && attempt == 1 &&
            old?['partUs'] is int) 'partUs': old?['partUs'],
        if (adaptive && start > 0) 'parts': total,
        if (adaptive && resume && last == path && attempt == 1 &&
            old?['estimateUntil'] is int) 'estimateUntil': old?['estimateUntil'],
        'sha': sha,
        'next': start,
        'path': path.name,
        'due': sentAt + wait,
        'tries': attempt,
      });
      bool active() =>
          valid() &&
          _fileState(id, m)?['next'] == start &&
          identical(_core.state.outbox[m.id], m);
      await _core.persistMsg(m);
      if (!active()) return;
      if (adaptive) {
        session.photoRetries[retryKey] = Timer(Duration(milliseconds: wait), () {
          session.photoRetries.remove(retryKey);
          if (!session.closed && active() && _fileState(id, m)?['sentAt'] == sentAt) {
            _core.resendFor(id);
          }
        });
      }
      final end = min(start + span, total);
      var cursor = start;
      var failed = false;
      Future<void> worker() async {
        while (!failed && cursor < end && active()) {
          final i = cursor++;
          final bytes = Uint8List.sublistView(
            enc.ct, i * _nrPart, min(enc.ct.length, (i + 1) * _nrPart),
          );
          if (!await _sendSealed(id, path, {
            ...body,
            't': 'nrFile1',
            'i': i,
            if (span > _nrWindow) 'photoBase': start,
            if (span > _nrWindow) 'photoSpan': span,
            'chunks': total,
            'data': b64(bytes),
          }, active)) {
            failed = true;
          }
        }
      }
      // Never bypass the client's per-contact quota or route checks.
      if (adaptive && attempt == 1 && end - start > 1 && !_negotiating) {
        await Future.wait([worker(), worker()]);
      } else {
        await worker();
      }
      if (!failed || epoch != _epoch || _fileState(id, m)?['next'] != start) {
        return;
      }
      _speed.failed(id, m.id, path, _elapsed);
    }
  }

  Future<bool> _receiveMedia(
    String id,
    Map<String, dynamic> frame,
    bool Function() active,
    DeliveryPath path,
  ) async {
    final mid = frame['id'] as String;
    final chat = (frame['g'] as String?) ?? id;
    final sha = frame['sha256'];
    bool allowed() => active() && _mediaAllowed(id, chat, path);
    if (!allowed() ||
        !_msgWireId(mid) ||
        sha is! String ||
        !_msgShaRe.hasMatch(sha)) {
      return false;
    }
    if (frame['t'] == 'nrStored1') {
      final m = _core.state.outbox[mid];
      if (m == null) return true;
      if (m.chatId != chat ||
          m.att == null ||
          !_core._currentRecipient(m, id) ||
          !(m.undelivered?.contains(id) ?? false)) {
        return false;
      }
      final state = _fileState(id, m);
      if (state == null || state['sha'] != sha) return false;
      final next = frame['next'];
      final total = _nrCount(m.att!.size);
      final start = state['next'] as int;
      final adaptive = path == DeliveryPath.simplex && _adaptiveAttachment(m.att?.kind);
      final span = adaptive ? _attachmentSpan(state['span']) : _nrWindow;
      if (next is! int || next < 0 || next > min(total, start + span)) {
        return false;
      }
      if (next == total) {
        _speed.confirmed(id, m.id, path, _elapsed);
        await _core._commitReceipt(
          m,
          id,
          route: path == DeliveryPath.simplex ? 'smp' : path.name,
          viaTor: m[_torMarker(id,m,path)] == true,
        );
        _core._delivery.photoRetries.remove((mid, id))?.cancel();
        if (m.undelivered?.isEmpty == true) {
          if (_core._delivery.mediaBatch?.mid == mid) {
            _core._delivery.clearMedia();
          }
          await _core.db.del('transfers', 'send/$mid');
        }
      } else if (next == start + span ||
          (next == 0 && start > 0 && frame['reset'] == start)) {
        _core._delivery.photoRetries.remove((mid, id))?.cancel();
        final sent = state['sentAt'];
        final elapsed = sent is int ? now() - sent : -1;
        final availableSlots = (_client?.pendingLimit ?? 128) -
          (_controls[id]?.length ?? 0) - (_submitting[id]?.length ?? 0);
        // Normalize by acknowledged parts so changing window sizes do not
        // inflate the estimate. Discard samples after a retry or reset.
        int? partUs;
        if (adaptive && next > start && elapsed > 0 && elapsed <= 60000 &&
            state['tries'] == 1) {
          final sample = elapsed * 1000 ~/ (next - start);
          final prior = state['partUs'];
          partUs = prior is int && prior > 0 && prior <= 60000000
              ? (prior * 3 + sample) ~/ 4 : sample;
        }
        final fast = adaptive && next > start && frame['photoAck'] == 1 &&
            state['tries'] == 1 && elapsed >= 0 && elapsed < 12000;
        _saveFileState(id, m, {
          if (adaptive) 'span': fast && availableSlots >= 40
              ? min(availableSlots >= 80 ? 16 : 8, span * 2) : _nrWindow,
          if (adaptive && elapsed >= 0 && elapsed <= 60000) 'sampleMs': elapsed,
          'sha': sha,
          'next': next,
          if (adaptive) 'parts': total,
          if (partUs != null) 'partUs': partUs,
          if (partUs != null) 'estimateUntil': now() + partUs * (total - next) ~/ 1000,
          'due': 0,
          'tries': 0,
          'path': path.name,
        });
        await _core.persistMsg(m);
        if (allowed() && _automatic(m)) _core.resendFor(id);
      }
      return true;
    }
    final size = frame['size'], index = frame['i'], data = frame['data'];
    if (size is! int ||
        size < 0 ||
        size > maxFile ||
        index is! int ||
        data is! String ||
        data.length > 8192 ||
        !kinds.contains(frame['kind']) ||
        frame['key'] is! String) {
      return false;
    }
    final total = _nrCount(size);
    if (index < 0 || index >= total || frame['chunks'] != total) return false;
    final adaptive = path == DeliveryPath.simplex && _adaptiveAttachment(frame['kind']);
    final span = adaptive ? _attachmentSpan(frame['photoSpan']) : _nrWindow;
    final base = frame['photoBase'];
    if (span > _nrWindow && (base is! int || base < _nrWindow ||
        base % _nrWindow != 0 || index < base || index >= base + span)) {
      return false;
    }
    final start = span == _nrWindow ? index - index % _nrWindow : base as int;
    final end = min(total, start + span);
    // Distinct namespace from LAN transfers, bound to the authenticated sender.
    final aid = c.sha256
        .convert(utf8(jsonEncode(['nrFile1', id, chat, mid, sha])))
        .toString()
        .substring(0, 32);
    final descriptor =
        <String, Object?>{...frame, 'attId': aid, 't': 'att', 'chunks': total}
          ..remove('data')
          ..remove('photoBase')
          ..remove('photoSpan')
          ..remove('i');
    bool valid() =>
        allowed() &&
        _core.routeChat(id, descriptor) == chat &&
        !_core.unsent.contains('$id.$mid');
    if (!valid()) return false;
    final db = _core.db;
    Future<bool> saved() async {
      await db.waitForMessage('$id.$mid');
      final row = await db.get('messages', '$id.$mid');
      if (row is! Map || row['from'] != id || row['chatId'] != chat) {
        return false;
      }
      final att = row['att'];
      return att is Map &&
          att['size'] == size &&
          att['kind'] == frame['kind'] &&
          att['attId'] is String &&
          await db.has('blobs', att['attId'] as String);
    }

    int next = total;
    if (!await saved()) {
      final bytes = unb64(data);
      if (bytes.length != min(_nrPart, size + 28 - index * _nrPart) ||
          !valid()) {
        return false;
      }
      await _core.dropExpired();
      if (start > 0 && !await db.has('chunks', '$aid/${start - 1}')) {
        next = 0;
      } else {
        if (!valid() ||
            await db.has('blobs', aid) && !_core.pending.containsKey(aid)) {
          return false;
        }
        if (!await db.has('kv', 'ptr/$aid')) {
          if (_core.pendingBytes() + bytes.length > maxPending) return false;
          await _core._acceptDescriptor(id, descriptor, _nrCount(maxFile));
          if (!await db.has('kv', 'ptr/$aid')) return false;
        }
        if (!valid()) return false;
        await _core._storePart(aid, index, total, bytes, _nrCount(maxFile));
        if (!await saved()) {
          for (var i = start; i < end; i++) {
            if (!await db.has('chunks', '$aid/$i')) {
              return i != index && await db.has('chunks', '$aid/$index');
            }
          }
          if (end == total) {
            final parts = await _core._storedParts(aid, total);
            if (parts.length == total) {
              await _core.tryFinish(aid);
              if (!await saved()) return false;
            } else {
              next = 0;
            }
          } else {
            next = end;
          }
        }
      }
    }
    if (!valid()) return false;
    final sent = await _sendSealed(id, path, {
      't': 'nrStored1',
      if (adaptive) 'photoAck': 1,
      'id': mid,
      'g': ?frame['g'],
      'sha256': sha,
      'next': next,
      if (next == 0) 'reset': start,
    }, valid);
    if (sent && path == DeliveryPath.nostr && next < total && valid()) {
      _private[id]?.link.expectFileWindow();
    }
    return true;
  }
}
