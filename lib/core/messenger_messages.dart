part of 'messenger_core.dart';

final _msgAttIdRe = RegExp(r'^[0-9a-f]{32}$');
final _msgShaRe = RegExp(r'^[0-9a-f]{64}$');
final _msgGroupRe = RegExp(r'^[A-Za-z0-9_-]{6,32}$');
final _msgWaveRe = RegExp(r'^[A-Za-z0-9+/]*={0,2}$');

bool _msgWireId(Object? v) => v is String && wireIdRe.hasMatch(v);

num _msgNum(num v) =>
    v is double && v.isFinite && v == v.truncateToDouble() && v.abs() < 1e15
    ? v.toInt()
    : v;

// One worker per reachable contact. Group messages additionally share an
// in-flight future so two workers never mutate the same recipient list at once.
class _DeliveryQueue {
  final active = <String>{};
  final smsOpening = <String>{};
  final wake = <String>{};
  final timers = <String, Timer>{};
  Timer? radioGrace;
  Set<String> online = {};
  final radioAt = <String, int>{};
  final radioAttempts = <String, bool Function()>{};
  final sending = <String, Future<void>>{};
  final checks = <String, Completer<_TransferReply?>>{};
  bool closed = false;

  void close() {
    closed = true;
    radioGrace?.cancel();
    radioAttempts.clear();
    for (final check in checks.values) {
      if (!check.isCompleted) check.complete(null);
    }
    checks.clear();
    for (final timer in timers.values) {
      timer.cancel();
    }
    timers.clear();
  }
}

mixin _Msgs on _Base {
  Iterable<Msg> _msgAll() sync* {
    for (final l in state.messages.values.toList()) {
      if (l is! List) continue;
      for (final x in l.toList()) {
        if (x is ObsMap) yield Msg(x);
      }
    }
  }

  void _msgFailed(Msg m) {
    m.status = 'failed';
    fire(persistMsg(m));
  }

  @override
  ({Msg m, List<String> recips}) newOutgoing(
    String chatId,
    Map<String, Object?> extra,
  ) {
    final recips = recipientsOf(chatId);
    final m = addMsg({
      'id': hex(random(16)),
      'chatId': chatId,
      'from': 'me',
      'ts': now(),
      'status': 'encrypting',
      'undelivered': [...recips],
      'delivered': 0,
      'total': recips.length,
      ...extra,
    });
    return (m: m, recips: recips);
  }

  @override
  Future<void> fanout(
    Msg m,
    Map<String, Object?> body,
    List<String> recips, {
    bool radio = false,
    bool directOnly = false,
  }) async {
    final session = _delivery;
    if (m.unsent || session.closed) return;
    m.status = 'sending';
    fire(persistMsg(m));
    await Future.wait([
      for (final rid in recips)
        () async {
          TxResult r;
          try {
            r = await _routeMessage(
              m,
              rid,
              body,
              radio: radio,
              automatic: directOnly || radio,
            );
            // A transport ACK can precede assembly or even a failed disk write.
            // Every attachment needs an authenticated storage receipt.
            if (r.ok && body['t'] == 'att') {
              final check = await _checkTransfer(
                m,
                rid,
                body['attId'] as String,
                body['chunks'] as int,
                directOnly: directOnly,
              );
              if (check?.complete != true) r = txFail;
            }
          } catch (_) {
            r = txError;
          }
          if (m.unsent || session.closed) return;
          if (r.ok) {
            m.undelivered = [
              for (final x in m.undelivered ?? const [])
                if (x != rid) x,
            ];
            m.delivered = m.total - (m.undelivered?.length ?? 0);
            m.put('hops', r.hops);
            // Keep each successful group delivery across a restart.
            if (m.total > 1 && m.undelivered!.isNotEmpty) fire(persistMsg(m));
          } else if (r.error) {
            m.errored = true;
          }
          if (!r.ok) {
            final c = contactOf(rid);
            if (c == null) return;
            c.avSent = c.nameSent = c.vfSent = '?';
          }
        }(),
    ]);
    if (m.unsent || session.closed) return;
    m.status = (m.undelivered?.isEmpty ?? true)
        ? 'delivered'
        : m.errored
        ? 'failed'
        : 'out_of_range';
    fire(persistMsg(m));
  }

  @override
  Map<String, Object?> textBody(Msg m, String? group) {
    final re = m.re;
    return {
      't': 'msg',
      'id': m.id,
      'text': m.text,
      'ts': m.ts,
      if (truthy(group)) 'g': group,
      if (re != null) 're': wireRe(re),
    };
  }

  @override
  Map<String, Object?>? localRef(String chatId, String localId) {
    Msg? m;
    for (final x in state.msgs(chatId) ?? const <Msg>[]) {
      if (x.id == localId) {
        m = x;
        break;
      }
    }
    if (m == null || m.from == 'system') return null;
    final mine = m.from == 'me';
    final text = m.text;
    final att = m.att;
    return {
      'id': mine ? m.id : cut(m.id, m.id.indexOf('.') + 1),
      'who': mine ? me.id : m.from,
      'mid': m.id,
      if (truthy(text))
        'text': meshPixels(text) == null
            ? cut(text!, 0, reText)
            : t('meshPhoto'),
      if (att != null) 'kind': att.kind,
    };
  }

  @override
  Map<String, Object?>? parseRe(Object? raw) {
    if (raw is! Map ||
        !_msgWireId(raw['id']) ||
        raw['who'] is! String ||
        !idRe.hasMatch(raw['who'] as String)) {
      return null;
    }
    final id = raw['id'] as String, who = raw['who'] as String;
    final out = <String, Object?>{
      'id': id,
      'who': who,
      'mid': who == me.id ? id : '$who.$id',
    };
    final text = raw['text'];
    if (text is String) out['text'] = cut(text, 0, reText);
    if (kinds.contains(raw['kind'])) out['kind'] = raw['kind'];
    return out;
  }

  @override
  Future<({bool ok, int? hops})> sendDevLog(String to, String text) async {
    final c = contactOf(to);
    if (c == null || truthy(c.request)) throw RipploError('no_chat');
    final body = <String, Object?>{
      't': 'dlog',
      'id': hex(random(16)),
      'ts': now(),
      ...await packLog(text),
    };
    final z = body['z'];
    if (z is String && z.length > dlogBodyMax) throw RipploError('too_big');
    final r = await transmit(await buildPacket(c, body));
    return (ok: r.ok, hops: r.hops);
  }

  @override
  int get pendingLogCount => pendingLogs.length;

  @override
  Future<void> queueDevLog(String to, String text) async {
    final c = contactOf(to);
    if (c == null || truthy(c.request)) throw RipploError('no_chat');
    pendingLogs.add({
      'id': hex(random(8)),
      'to': to,
      'ts': now(),
      'text': text,
    });
    await db.put('kv', 'pendingLogs', pendingLogs);
    fire(flushPendingLogs());
  }

  @override
  Future<void> flushPendingLogs() async {
    if (flushingLogs || pendingLogs.isEmpty) return;
    flushingLogs = true;
    try {
      final keep = <Map<String, Object?>>[];
      final snap = List.of(pendingLogs);
      for (final p in snap) {
        final to = p['to'] as String;
        final ts = (p['ts'] as num?)?.toInt() ?? 0;
        if (now() - ts > 12 * 3600 * 1000) continue;
        final c = contactOf(to);
        if (c == null || truthy(c.request)) continue;
        if (neighborOf(to, null) == null) {
          keep.add(p);
          continue;
        }
        try {
          final r = await sendDevLog(to, p['text'] as String);
          if (!r.ok) keep.add(p);
        } on RipploError {
          continue;
        } catch (_) {
          keep.add(p);
        }
      }
      final done = {for (final x in snap) x['id']};
      pendingLogs = [
        ...keep,
        ...pendingLogs.where((x) => !done.contains(x['id'])),
      ];
      await db.put('kv', 'pendingLogs', pendingLogs);
    } finally {
      flushingLogs = false;
    }
  }

  @override
  void deleteDevLog(String id) {
    state.devLogs = state.devLogs.where((x) => x.id != id).toList();
    fire(
      db.put('kv', 'devLogs', [
        for (final x in state.devLogs) {...x},
      ]),
    );
  }

  @override
  Future<Msg> sendText(String chatId, Object? text, [String? replyTo]) async {
    if (text is! String || text.trim().isEmpty) throw RipploError('empty');
    if (text.length > maxText) throw RipploError('too_long');
    final re = truthy(replyTo) ? localRef(chatId, replyTo!) : null;
    final o = newOutgoing(chatId, {'text': text, 're': ?re});
    touchChat(chatId, meshPixels(text) == null ? text : t('meshPhoto'), o.m.ts);
    await db.waitForMessage(o.m.id);
    if (o.m.unsent) return o.m;
    fire(_track(o.m, fanout(o.m, textBody(o.m, groupOf(chatId)), o.recips)));
    return o.m;
  }

  @override
  Future<Msg> sendAttachment(
    String chatId,
    AttFile file,
    String kind, {
    String? name,
    num? duration,
    List<Object?>? wave,
    Object? caption,
    String? replyTo,
  }) async {
    if (!kinds.contains(kind)) throw RipploError('bad_kind');
    if (file.bytes.length > maxFile) throw RipploError('too_big');
    final peer = contactOf(chatId);
    if (peer != null && peer.addedVia != 'incoming' && !peer.cardAck) {
      throw RipploError('media_locked');
    }
    if (truthy(caption) && captionOf(caption) == null) {
      throw RipploError('too_long');
    }
    final cap = captionOf(caption);
    recipientsOf(chatId);
    final bytes = file.bytes;
    final attId = hex(random(16));
    await db.putBin('blobs', attId, bytes);
    final att = <String, Object?>{
      'kind': kind,
      'mime': kind == 'file' ? 'application/octet-stream' : safeMime(file.type),
      if (kind == 'file') 'name': documentName(name),
      'size': bytes.length,
      'attId': attId,
      if (kind != 'file') 'bytes': bytes,
    };
    final dur = duration ?? file.duration;
    if (dur != null && isFiniteNum(dur) && dur > 0) {
      att['duration'] = _msgNum(dur > 3600 ? 3600 : dur);
    }
    if (wave != null && wave.length <= maxWave) {
      att['wave'] = [for (final v in wave) toInt32(v).clamp(0, 255)];
    }
    final re = truthy(replyTo) ? localRef(chatId, replyTo!) : null;
    final o = newOutgoing(chatId, {
      'att': att,
      'progress': 0,
      'text': ?cap,
      're': ?re,
    });
    touchChat(
      chatId,
      cap ?? (kind == 'file' ? documentName(name) : ''),
      o.m.ts,
      0,
      kind,
    );
    await db.waitForMessage(o.m.id);
    if (o.m.unsent) return o.m;
    fire(_track(o.m, runAttachment(o.m, bytes, o.recips)));
    return o.m;
  }

  @override
  Future<void> runAttachment(
    Msg m,
    Uint8List bytes,
    List<String> recips, {
    bool directOnly = false,
  }) async {
    final session = _delivery;
    if (m.unsent || session.closed) return;
    m.status = 'encrypting';
    m.progress = 0;
    final enc = await _prepare(m, bytes);
    if (enc == null || m.unsent || session.closed) return;
    final ct = enc.ct;
    final attId = enc.id;
    final aid = hex(attId);
    final document = m.att?.kind == 'file';
    m.remove('reusedChunks');
    final total = chunkCount(ct);
    final all = total * recips.length;
    var acked = 0;
    m.status = 'sending';
    final okRecips = <String>[];
    await Future.wait([
      for (final rid in recips)
        () async {
          final dest = tagOf(contactOf(rid)!);
          final check = enc.resumed || document
              ? await _checkTransfer(m, rid, aid, total, directOnly: directOnly)
              : null;
          if (m.unsent || session.closed) return;
          if ((document || enc.resumed) && check == null) return;
          if (check?.complete == true) {
            m.undelivered = [
              for (final x in m.undelivered ?? const [])
                if (x != rid) x,
            ];
            m.delivered = m.total - m.undelivered!.length;
            acked += total;
            m.progress = acked / all;
            if (m.undelivered!.isNotEmpty) fire(persistMsg(m));
            return;
          }
          final stored = check?.stored ?? const <int>{};
          if (stored.isNotEmpty) {
            acked += stored.length;
            m['reusedChunks'] =
                (m['reusedChunks'] as int? ?? 0) + stored.length;
            m.progress = acked / all;
          }
          var next = 0;
          var failed = false;
          Future<bool> sendChunk(int i) async {
            for (var k = 0; k < tm('tries'); k++) {
              if (m.unsent || session.closed || contactOf(rid) == null) {
                return false;
              }
              if (directOnly && !_direct(rid)) return false;
              final r = await transmit(
                encodePacket(
                  type: PacketType.data,
                  dest: dest,
                  payload: chunkPayload(attId, ct, i, total),
                ),
                tm('chunkAck'),
                _localLink(rid)?.node ?? 'local',
              );
              if (r.ok) return true;
              if (k + 1 < tm('tries')) await sleep(tm('retry'));
            }
            return false;
          }

          Future<void> worker() async {
            while (!failed && next < total) {
              final i = next++;
              if (stored.contains(i)) continue;
              if (!await sendChunk(i)) {
                failed = true;
                return;
              }
              acked++;
              m.progress = acked == all ? 1 : acked / all;
            }
          }

          await Future.wait([
            for (
              var w = 0;
              w < (total < chunkWindow ? total : chunkWindow);
              w++
            )
              worker(),
          ]);
          if (!failed) okRecips.add(rid);
        }(),
    ]);
    if (m.unsent || session.closed) return;
    final g = groupOf(m.chatId);
    final att = m.att!;
    final dur = att.duration;
    final aw = att.wave;
    final re = m.re;
    final body = <String, Object?>{
      't': 'att',
      'id': m.id,
      'attId': aid,
      if (document) 'name': att['name'],
      'kind': att.kind,
      'mime': att.mime,
      'size': att.size,
      'sha256': hex(enc.sha256),
      'key': b64(enc.key),
      'chunks': total,
      'ts': m.ts,
      'g': ?g,
      if (truthy(dur)) 'duration': dur,
      if (aw != null)
        'wave': b64(
          Uint8List.fromList([for (final v in aw) (v as num).toInt()]),
        ),
      if (truthy(m.text)) 'text': m.text,
      if (re != null) 're': wireRe(re),
    };
    await fanout(m, body, okRecips, directOnly: directOnly);
    if (m.status == 'delivered' && !session.closed) {
      await db.waitForMessage(m.id);
      await db.del('transfers', 'send/${m.id}');
    }
  }

  @override
  Future<void> retry(String msgId) async {
    final m =
        state.outbox[msgId] ??
        _msgAll().where((x) => x.id == msgId).firstOrNull;
    if (m != null) await _retryMessage(m);
  }

  Future<void> _track(Msg m, Future<void> send, {bool automatic = false}) {
    final q = _delivery;
    return q.sending[m.id] = send
        .catchError((Object _) {
          if (!m.unsent && !q.closed) _msgFailed(m);
        })
        .whenComplete(() {
          q.sending.remove(m.id);
          if (!automatic && !q.closed && m.waiting && !m.unsent) {
            for (final id in (m.undelivered ?? const []).whereType<String>()) {
              if (!q.active.contains(id)) _retryLater(id, 0);
            }
          }
        });
  }

  // The Android composer reports only that it opened. Keep the encrypted
  // original pending, and undo only a pause introduced by a failed launch.
  Future<bool> openPendingSms(
    Contact peer,
    Msg m,
    String preview,
    Future<bool> Function(String) compose,
  ) async {
    final q = _delivery;
    bool available() =>
        !q.closed &&
        identical(contactOf(m.chatId), peer) &&
        !peer.conflict &&
        !truthy(peer.request) &&
        chatOf(m.chatId)?.type == 'direct' &&
        identical(state.outbox[m.id], m) &&
        !q.sending.containsKey(m.id) &&
        m.waiting &&
        !m.unsent &&
        m.from == 'me' &&
        m.total == 1 &&
        m.delivered == 0 &&
        m.undelivered?.length == 1 &&
        m.undelivered?.first == peer.id &&
        m['manualRetryOnly'] != true &&
        _canRelay(m) &&
        preview == m.text &&
        preview.trim().isNotEmpty;
    if (!available() || !q.smsOpening.add(m.id)) return false;
    final wasPaused = m.retryPaused;
    var opened = false;
    try {
      if (!wasPaused) await setRetryPaused(m.id, true);
      if (!await db.isQueued(m.id) || !available() || !m.retryPaused) {
        return false;
      }
      opened = await compose(preview);
      return opened;
    } finally {
      q.smsOpening.remove(m.id);
      if (!opened &&
          !wasPaused &&
          !q.closed &&
          identical(state.outbox[m.id], m) &&
          m.retryPaused &&
          m.waiting &&
          !m.unsent) {
        await setRetryPaused(m.id, false);
      }
    }
  }

  Future<void> setRetryPaused(String msgId, bool paused) async {
    final m = state.outbox[msgId];
    if (m == null || m.unsent || !m.waiting || m.retryPaused == paused) return;
    m.put('retryPaused', paused ? true : null);
    await persistMsg(m);
    if (!paused && !m.unsent && !m.retryPaused) {
      _considerRadio();
      for (final id in (m.undelivered ?? const []).whereType<String>()) {
        if (_reachable(id)) resendFor(id);
      }
    }
  }

  Future<void> _retryMessage(Msg m, {String? only, bool radio = false}) async {
    if (m.unsent ||
        m.from != 'me' ||
        !m.waiting ||
        _delivery.closed ||
        _delivery.smsOpening.contains(m.id)) {
      return;
    }
    final allowed = recipientsOf(m.chatId);
    final missing = m.undelivered;
    final recips = [
      for (final id in allowed)
        if ((only == null || only == id) &&
            (missing == null || missing.contains(id)) &&
            contactOf(id) != null &&
            !truthy(contactOf(id)?.request))
          id,
    ];
    if (recips.isEmpty) return;
    m.remove('manualRetryOnly');
    m.errored = false;
    final att = m.att;
    final session = _delivery;
    Future<void> attachment() async {
      m.status = 'encrypting';
      final key = att!.attId;
      Uint8List? bytes;
      try {
        if (key != null) bytes = await db.getBin('blobs', key);
      } catch (_) {
        // A local read or decryption error says nothing about the route.
      }
      if (m.unsent || session.closed) return;
      if (bytes == null || bytes.length != att.size || bytes.length > maxFile) {
        m['attachmentMissing'] = true;
        return _msgFailed(m);
      }
      m.remove('attachmentMissing');
      await runAttachment(m, bytes, recips, directOnly: only != null);
    }

    await _track(
      m,
      att == null
          ? fanout(
              m,
              textBody(m, groupOf(m.chatId)),
              recips,
              radio: radio,
              directOnly: only != null && !radio,
            )
          : attachment(),
      automatic: only != null,
    );
  }

  bool _eligible(Msg m, String id, bool radio) =>
      !m.unsent &&
      !m.retryPaused &&
      m['manualRetryOnly'] != true &&
      identical(state.outbox[m.id], m) &&
      (m.undelivered?.contains(id) ?? false) &&
      (!radio ||
          (m.att == null && m.text != null && meshPixels(m.text!) == null));

  void _retryLater(String id, int step) {
    final q = _delivery;
    if (q.closed ||
        step >= 3 ||
        q.timers.containsKey(id) ||
        !_reachable(id) ||
        !state.outbox.values.any(
          (m) =>
              !m.attachmentMissing &&
              _eligible(m, id, false) &&
              (_direct(id) || _canRelay(m)),
        )) {
      return;
    }
    q.timers[id] = Timer(Duration(milliseconds: tm('resend') << step), () {
      q.timers.remove(id);
      if (!q.closed && _reachable(id)) _startRetry(id, false, step + 1);
    });
  }

  @override
  void resendFor(String id, {bool radio = false}) {
    final q = _delivery;
    if (!radio && q.radioAttempts.isNotEmpty) _resumeRadioAttempts();
    if (q.closed || !state.outbox.values.any((m) => _eligible(m, id, radio))) {
      return;
    }
    if (radio) {
      if (q.active.contains(id) ||
          now() - (q.radioAt[id] ?? 0) < tm('resend')) {
        return;
      }
      q.radioAt[id] = now();
    } else {
      if (!_reachable(id)) return;
      // A fresh hello can arrive before an earlier send times out.
      q.timers.remove(id)?.cancel();
      if (q.active.contains(id)) {
        q.wake.add(id);
        return;
      }
    }
    _startRetry(id, radio, 0);
  }

  void _startRetry(String id, bool radio, int step) {
    final q = _delivery;
    if (!q.active.add(id)) return;
    fire(
      _drain(q, id, radio).whenComplete(() {
        q.active.remove(id);
        if (q.closed) return;
        if (q.wake.remove(id) && _reachable(id)) {
          resendFor(id);
        } else if (!radio) {
          if (_reachable(id)) {
            _retryLater(id, step);
          } else if (contactOf(id) case final peer? when _recent(peer)) {
            // The previous grace timer may have fired while still sending.
            _considerRadio();
          }
        }
      }),
    );
  }

  Future<void> _drain(_DeliveryQueue q, String id, bool radio) async {
    bool reachable() {
      final c = contactOf(id);
      return !q.closed &&
          c != null &&
          !truthy(c.request) &&
          (radio ? c.cardAck : _reachable(id));
    }

    final batch =
        state.outbox.values.where((m) => _eligible(m, id, radio)).toList()
          ..sort((a, b) => a.ts.compareTo(b.ts));
    for (final m in batch) {
      if (!reachable()) return;
      if (!radio && !_direct(id) && !_canRelay(m)) continue;
      if (!await db.isQueued(m.id)) continue;
      while (q.sending.containsKey(m.id)) {
        await q.sending[m.id];
      }
      if (!reachable()) return;
      if (!m.waiting || !_eligible(m, id, radio)) continue;
      try {
        if (!recipientsOf(m.chatId).contains(id)) continue;
        await _retryMessage(m, only: id, radio: radio);
      } on RipploError {
        // A group may have switched to announcements or been deleted.
        continue;
      }
      // Keep local failures queued for a manual retry or the next reconnect.
      // Other messages can still use this connection.
      if (m.attachmentMissing && !radio) continue;
      // Never use a radio ACK to replay the whole queue. Stop on a failed
      // route instead of making every queued item time out in turn.
      if (radio || (_eligible(m, id, false) && (_direct(id) || _canRelay(m)))) {
        return;
      }
      if (!identical(m, batch.last)) await sleep(tm('resendGap'));
    }
  }

  @override
  void clearTyping(String chatId, String from) {
    final k = '$chatId/$from';
    typingTimers.remove(k)?.cancel();
    final l = state.typing[chatId];
    if (l is List && l.contains(from)) {
      state.typing = {
        ...state.typing,
        chatId: [
          for (final x in l)
            if (x != from) x,
        ],
      };
    }
  }

  @override
  void onTyping(Contact c, Map<String, Object?> msg) {
    final ts = msg['ts'];
    if (isFiniteNum(ts) && now() - (ts as num) > tm('typingTtl')) return;
    final chatId = routeChat(c.id, msg);
    if (chatId == null) return;
    final k = '$chatId/${c.id}';
    typingTimers[k]?.cancel();
    final l = state.typing[chatId];
    final list = l is List ? l : const [];
    if (!list.contains(c.id)) {
      state.typing = {
        ...state.typing,
        chatId: [...list, c.id],
      };
    }
    typingTimers[k] = Timer(
      Duration(milliseconds: tm('typingTtl')),
      () => clearTyping(chatId, c.id),
    );
  }

  @override
  Future<void> sendTyping(String chatId) async {
    final ts = now();
    if (ts - (lastTyping[chatId] ?? 0) < tm('typing')) return;
    List<String> recips;
    try {
      recips = recipientsOf(chatId);
    } catch (_) {
      return;
    }
    lastTyping[chatId] = ts;
    final g = groupOf(chatId);
    final body = utf8(jsonEncode({'t': 'typing', 'ts': ts, 'g': ?g}));
    for (final rid in recips) {
      final c = contactOf(rid);
      final nb = c != null && c.cardAck && !truthy(c.request)
          ? neighborOf(rid, c['node'] as String?)
          : null;
      if (nb == null) continue;
      try {
        await mesh.sendApp(
          nb.node,
          concat([
            Uint8List.fromList([typingTag]),
            await mesh.signalSeal(hex(tagOf(c!)), body),
          ]),
        );
      } catch (_) {}
    }
  }

  @override
  Future<void> onAppMessage(String f, Object? msg) async {
    if (msg is! Map) return;
    final m = Map<String, Object?>.from(msg);
    final id = m['id'];
    switch (m['t']) {
      case 'msg':
        final text = m['text'];
        if (!_msgWireId(id) || text is! String || text.length > maxText) return;
        final chatId = routeChat(f, m);
        if (chatId == null) return;
        final re = parseRe(m['re']);
        await receive({
          'id': '$f.$id',
          'chatId': chatId,
          'from': f,
          'text': text,
          're': ?re,
        }, meshPixels(text) == null ? text : t('meshPhoto'));
      case 'att':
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
            chunks > maxChunks) {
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
      case 'unsend':
        if (!_msgWireId(id)) return;
        final chatId = routeChat(f, m);
        if (chatId == null) return;
        final localId = '$f.$id';
        unsent.add(localId);
        if (unsent.length > maxUnsent) unsent.remove(unsent.first);
        await db.put('kv', 'unsent', unsent.toList());
        await removeMessage(chatId, localId);
      case 'dlog':
        final sender = contactOf(f);
        if (sender == null ||
            truthy(sender.request) ||
            id is! String ||
            id.length > 64) {
          return;
        }
        String? text;
        try {
          text = await unpackLog(m);
        } catch (_) {
          text = null;
        }
        if (text == null || text.length > 400000) return;
        state.devLogs = [
          {'id': id, 'from': f, 'name': sender.name, 'ts': now(), 'text': text},
          for (final x in state.devLogs)
            if (x.id != id) x,
        ].take(100).toList();
        fire(
          db.put('kv', 'devLogs', [
            for (final x in state.devLogs) {...x},
          ]),
        );
      case 'group':
        await onGroup(f, m);
      case 'call':
        if (canCall(contactOf(f))) await calls.onSignal(f, m);
    }
  }

  @override
  Future<void> receive(
    Map<String, Object?> m,
    String preview, [
    String? notifyBody,
  ]) async {
    final mid = m['id'] as String;
    if (unsent.contains(mid) || await db.hasMsg(mid)) return;
    final msg = addMsg({...m, 'ts': now(), 'status': 'received'});
    final chatId = m['chatId'] as String, from = m['from'] as String;
    final att = m['att'];
    // The local receipt and attachment cleanup both depend on this write.
    try {
      await db.waitForMessage(mid);
    } catch (_) {
      state.msgs(chatId)?.removeWhere((item) => item.id == mid);
      rethrow;
    }
    clearTyping(chatId, from);
    touchChat(
      chatId,
      preview,
      msg.ts,
      1,
      att is Map ? att['kind'] as String? : null,
    );
    final chat = chatOf(chatId);
    final mode = chat?['alerts'];
    final body = (msg.text ?? '').toLowerCase();
    final mentioned = [
      '@all',
      '@toți',
      '@${me.name.toLowerCase()}',
    ].any(body.contains);
    if (!silentNow && mode != 'off' && (mode != 'mentions' || mentioned)) {
      final who = contactOf(from)?.name ?? '';
      notifier((
        title: chat?.type == 'group' ? '${chat!.name}: $who' : who,
        body: notifyBody ?? preview,
        chatId: chatId,
      ));
    }
  }

  @override
  Future<void> onGroup(String f, Map<String, Object?> msg) async {
    final g = msg['g'], members = msg['members'];
    if (g is! String ||
        !_msgGroupRe.hasMatch(g) ||
        members is! List ||
        members.length < 2 ||
        members.length > maxGroup) {
      return;
    }
    final name = cleanName(msg['name']);
    if (name.isEmpty) return;
    List<ParsedCard> cards;
    try {
      cards = [for (final x in members) checkCard(unb64(x as String))];
    } catch (_) {
      return;
    }
    final ids = [for (final x in cards) x.id];
    if (ids.first != f ||
        !ids.contains(me.id) ||
        ids.toSet().length != ids.length) {
      return;
    }
    final existing = chatOf(g);
    // An invitation must never replace a roster or overwrite local preferences.
    if (existing != null) return;
    for (final v in cards) {
      if (v.id != me.id) await learnCard(v, 'group');
    }
    if (chatOf(g) != null) return;
    final group = ensureChat(g, 'group', name, [
      for (final i in ids)
        if (i != me.id) i,
    ]);
    group['owner'] = f;
    group['announcements'] = msg['announcements'] == true;
    final description = msg['description'];
    if (description is String && description.length <= 160) {
      group['description'] = description.trim();
    }
    await persistChat(group);
  }

  @override
  Future<void> removeMessage(String chatId, String localId) async {
    final list = state.msgs(chatId);
    final i = list == null ? -1 : list.indexWhere((x) => x.id == localId);
    Map<String, Object?>? m;
    if (i >= 0) {
      m = list![i];
    } else {
      for (final x in await db.msgs(chatId)) {
        if (x['id'] == localId) {
          m = x;
          break;
        }
      }
    }
    if (m != null) m['unsent'] = true;
    state.outbox.remove(localId);
    if (i >= 0) list!.removeAt(i);
    final att = m?['att'];
    if (att is Map && att['attId'] is String) {
      await db.del('blobs', att['attId'] as String);
    }
    await db.delMsg(localId);
    for (final x in (list ?? const <Msg>[]).toList()) {
      final re = x.re;
      if (re != null &&
          re['mid'] == localId &&
          (truthy(re['text']) || truthy(re['kind']))) {
        re.remove('text');
        re.remove('kind');
        fire(persistMsg(x));
      }
    }
    final chat = chatOf(chatId);
    if (chat != null) {
      final List<Map<String, Object?>> remaining =
          state.msgs(chatId) ?? await db.msgs(chatId);
      final last = remaining.isEmpty ? null : remaining.last;
      final lastAtt = last?['att'];
      chat.lastText = truthy(last?['text']) ? last!['text'] as String : '';
      chat.lastKind = lastAtt is Map && truthy(lastAtt['kind'])
          ? lastAtt['kind'] as String
          : null;
      chat.lastTs = truthy(last?['ts'])
          ? (last!['ts'] as num).toInt()
          : chat.lastTs;
      fire(persistChat(chat));
    }
  }

  @override
  Future<void> flushUnsends() async {
    if (flushing) return;
    flushing = true;
    try {
      for (final u in List.of(unsends)) {
        final to = List<Object?>.of(u['to'] as List);
        u['to'] = to;
        for (final rid in List.of(to)) {
          final c = contactOf(rid as String);
          if (c == null || truthy(c.request)) {
            to.remove(rid);
            continue;
          }
          TxResult r;
          try {
            final packet = await buildPacket(c, {
              't': 'unsend',
              'id': u['id'],
              if (truthy(u['g'])) 'g': u['g'],
            });
            r = !_direct(rid) && _online(rid)
                ? await _sendInternet(rid, packet)
                : await transmit(packet);
          } catch (_) {
            r = txFail;
          }
          if (r.ok) to.remove(rid);
        }
      }
      unsends = unsends.where((u) => (u['to'] as List).isNotEmpty).toList();
      await db.put('kv', 'unsends', unsends);
    } finally {
      flushing = false;
    }
  }

  @override
  Future<void> unsendMessage(String chatId, String localId) async {
    Msg? m;
    for (final x in state.msgs(chatId) ?? const <Msg>[]) {
      if (x.id == localId && x.from == 'me') {
        m = x;
        break;
      }
    }
    if (m == null) throw RipploError('no_message');
    final recips = recipientsOf(chatId);
    final g = groupOf(chatId);
    await removeMessage(chatId, localId);
    unsends.add({
      'id': localId,
      'g': ?g,
      'to': [...recips],
    });
    await db.put('kv', 'unsends', unsends);
    fire(flushUnsends());
  }

  final _opening = <String, Future<ObsList<Msg>>>{};
  final _mediaReads = <String, Future<Uint8List?>>{};

  Future<Uint8List?> readMedia(Att att) async {
    if (att.bytes != null) return att.bytes;
    final id = att.attId;
    if (id == null) return null;
    return _mediaReads.putIfAbsent(
      id,
      () => db.getBin('blobs', id).whenComplete(() {
        _mediaReads.remove(id);
      }),
    );
  }

  @override
  Future<ObsList<Msg>> loadMessages(String chatId) {
    final current = state.msgs(chatId);
    if (loaded.contains(chatId) && current != null) {
      return Future.value(current);
    }
    return _opening.putIfAbsent(
      chatId,
      () => _readHistory(chatId).whenComplete(() {
        _opening.remove(chatId);
      }),
    );
  }

  Future<ObsList<Msg>> _readHistory(String chatId) async {
    final chat = chatOf(chatId);
    final before = {
      for (final m in state.msgs(chatId) ?? const <Msg>[]) m.id: m,
    };
    final rows = await db.msgs(chatId);
    // Prefetch only small recent images. Large media stays encrypted on disk
    // until the user actually opens it.
    var budget = 4 * 1024 * 1024;
    for (final r in rows.reversed.take(50)) {
      final att = r['att'];
      if (att is! Map || att['kind'] != 'image' || att['attId'] is! String) {
        continue;
      }
      final size = att['size'];
      if (size is! int || size <= 0 || size > budget) continue;
      final bytes = await db.getBin('blobs', att['attId'] as String);
      if (bytes != null) {
        att['bytes'] = bytes;
        budget -= bytes.length;
      }
    }
    if (chat != null && !identical(chat, chatOf(chatId))) {
      return state.list<Msg>();
    }
    final mem = {for (final x in state.msgs(chatId) ?? const <Msg>[]) x.id: x};
    for (final row in rows) {
      final media = row['att'];
      if (media is Map && media['bytes'] is Uint8List) {
        mem[row['id']]?.att?.bytes ??= media['bytes'] as Uint8List;
      }
    }
    loaded.add(chatId);
    final savedIds = rows.map((r) => r['id']).toSet();
    state.messages[chatId] = state.list<Msg>([
      for (final r in rows)
        if (before[r['id']]?.unsent != true && mem[r['id']]?.unsent != true)
          mem[r['id']] ?? r,
      for (final m in state.msgs(chatId) ?? const <Msg>[])
        if (!m.unsent && !savedIds.contains(m.id)) m,
    ]);
    return state.msgs(chatId)!;
  }

  @override
  void markRead(String chatId) {
    final chat = chatOf(chatId);
    if (chat != null && chat.unread != 0) {
      chat.unread = 0;
      fire(persistChat(chat));
    }
  }

  @override
  Future<Chat> createGroup(
    String name,
    List<String> memberIds, {
    String description = '',
    bool announcements = false,
  }) async {
    final clean = cleanName(name);
    final ids = memberIds.toSet().toList();
    if (clean.isEmpty || ids.isEmpty) throw RipploError('bad_group');
    if (ids.length >= maxGroup) throw RipploError('too_many');
    if (description.length > 160 || ids.contains(me.id)) {
      throw RipploError('bad_group');
    }
    if (ids.any((i) {
      final c = contactOf(i);
      return c == null || !truthy(c.card) || truthy(c.request);
    })) {
      throw RipploError('no_contact');
    }
    final g = b64(random(9)).replaceAll('+', '-').replaceAll('/', '_');
    final chat = ensureChat(g, 'group', clean, ids);
    chat['owner'] = me.id;
    chat['description'] = description.trim();
    chat['announcements'] = announcements;
    await persistChat(chat);
    final body = {
      if (announcements) 'announcements': true,
      if (description.trim().isNotEmpty) 'description': description.trim(),
      't': 'group',
      'g': g,
      'name': clean,
      'members': [b64(me.card), for (final i in ids) contactOf(i)!.card],
    };
    await Future.wait([
      for (final i in ids)
        () async {
          try {
            await mesh.send(await buildPacket(contactOf(i)!, body));
          } catch (_) {}
        }(),
    ]);
    return chat;
  }

  @override
  Future<void> dropExpired() async {
    for (final aid in pending.keys.toList()) {
      if ((pending[aid]!['ts'] as num) < now() - pendingTtl) await discard(aid);
    }
  }

  @override
  Future<void> discard(String aid) async {
    for (final k in await db.keysByPrefix('chunks', aid)) {
      await db.del('chunks', k);
    }
    pending.remove(aid);
    await db.put('kv', 'pending', pending);
    await db.del('kv', 'ptr/$aid');
  }

  @override
  int pendingBytes() =>
      pending.values.fold<int>(0, (n, x) => n + (x['bytes'] as num).toInt());

  @override
  Future<void> onChunk(Packet p) async {
    ({Uint8List attId, int index, int total, Uint8List bytes}) ch;
    try {
      ch = parseChunk(p.payload);
    } catch (_) {
      return;
    }
    final index = ch.index, total = ch.total, bytes = ch.bytes;
    final aid = hex(ch.attId);
    if (total < 1 ||
        total > maxChunks ||
        index >= total ||
        bytes.isEmpty ||
        bytes.length > chunkSize) {
      return;
    }
    await dropExpired();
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

  @override
  Future<void> tryFinish(String aid) async {
    final ptr = await db.get('kv', 'ptr/$aid');
    final meta = pending[aid];
    if (ptr is! Map ||
        meta == null ||
        (meta['count'] as num) < (meta['total'] as num)) {
      return;
    }
    final f = ptr['f'] as String;
    final msg = Map<String, Object?>.from(ptr['msg'] as Map);
    final silent = ptr['silent'];
    final mid = '$f.${msg['id']}';
    final chatId = routeChat(f, msg);
    if (meta['total'] != msg['chunks'] ||
        !consented(contactOf(f)) ||
        chatId == null ||
        chatOf(chatId) == null ||
        unsent.contains(mid) ||
        await db.hasMsg(mid)) {
      return discard(aid);
    }
    final parts = <Uint8List>[];
    for (var i = 0; i < (meta['total'] as int); i++) {
      final part = await _readPart(aid, i);
      if (part == null) {
        await _storedParts(aid, meta['total'] as int);
        return;
      }
      parts.add(part);
    }
    final ct = concat(parts);
    if (!equal(c.sha256.convert(ct).bytes, unhex(msg['sha256'] as String))) {
      return discard(aid);
    }
    Uint8List plain;
    try {
      plain = await decryptFile(ct, unb64(msg['key'] as String));
    } on RipploError catch (e) {
      if (e.code == 'decrypt_failed') return discard(aid);
      rethrow;
    }
    if (plain.length != msg['size']) return discard(aid);
    // Keep the pointer and parts on a transient blob/history storage failure.
    if (_delivery.closed) return;
    if (chatOf(chatId) == null ||
        routeChat(f, msg) != chatId ||
        !consented(contactOf(f)) ||
        unsent.contains(mid)) {
      return discard(aid);
    }
    final previousSilent = silentNow;
    try {
      final document = msg['kind'] == 'file';
      final mime = document
          ? 'application/octet-stream'
          : safeMime(msg['mime']);
      await db.putBin('blobs', aid, plain);
      final att = <String, Object?>{
        'kind': msg['kind'],
        'mime': mime,
        'size': plain.length,
        'attId': aid,
        if (!document) 'bytes': plain,
        if (document) 'name': documentName(msg['name']),
      };
      final dur = msg['duration'];
      if (isFiniteNum(dur) && (dur as num) > 0) {
        att['duration'] = _msgNum(dur > 3600 ? 3600 : dur);
      }
      final wave = msg['wave'];
      if (wave is String && wave.length <= 96 && _msgWaveRe.hasMatch(wave)) {
        try {
          att['wave'] = unb64(wave).toList();
        } on FormatException {
          // The optional waveform should not prevent saving the recording.
        }
      }
      final caption = captionOf(msg['text']);
      final re = parseRe(msg['re']);
      silentNow = truthy(silent);
      await receive(
        {
          'id': mid,
          'chatId': chatId,
          'from': f,
          'att': att,
          'text': ?caption,
          're': ?re,
        },
        caption ?? (document ? documentName(msg['name']) : ''),
        '${t(msg['kind'] == 'image' ? 'notifPhoto' : 'notifAttachment')}${caption != null ? ': $caption' : ''}',
      );
    } finally {
      silentNow = previousSilent;
    }
    await discard(aid);
  }
}
