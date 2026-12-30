part of 'messenger_core.dart';

final _msgAttIdRe = RegExp(r'^[0-9a-f]{32}$');
final _msgShaRe = RegExp(r'^[0-9a-f]{64}$');
final _msgGroupRe = RegExp(r'^[A-Za-z0-9_-]{6,32}$');
final _msgWaveRe = RegExp(r'^[A-Za-z0-9+/]*={0,2}$');

bool _validReactionFields(Object? reaction, String text, Map? ref) =>
    reaction == null ||
    (reaction is int &&
        reaction >= 1 &&
        reaction <= 0x7fffffff &&
        ref != null &&
        validReaction(text));

bool _msgWireId(Object? v) => v is String && wireIdRe.hasMatch(v);

num _msgNum(num v) =>
    v is double && v.isFinite && v == v.truncateToDouble() && v.abs() < 1e15
    ? v.toInt()
    : v;

// Reactions are changes to existing messages, including when rebuilding a
// preview after deletion or opening a history written by an older version.
void _restoreMessagePreview(Chat chat, List<Map<String, Object?>> rows) {
  final last = rows.reversed
      .where((row) => row['reaction'] == null && row['unsent'] != true)
      .firstOrNull;
  final att = last?['att'];
  final text = last?['text'];
  chat.lastText = text is! String
      ? ''
      : meshPixels(text) == null
      ? text
      : t('meshPhoto');
  chat.lastKind = att is Map ? att['kind'] as String? : null;
  chat.lastTs = (last?['ts'] as num?)?.toInt() ?? 0;
}

// One worker per reachable contact. Group messages additionally share an
// in-flight future so two workers never mutate the same recipient list at once.
const buzzText = '⚡ Buzz!';
const _buzzCooldownMs = 5000;

class _DeliveryQueue {
  final buzzOut = <String, int>{};
  int? lastBuzz;

  // Retain only local timestamps, scoped to this session and bounded even
  // when the storage layer remains unavailable.
  final failedArrivals = <String, int>{};
  final frames = GroupFrames();
  final recoveryRounds = <String, _RecoveryRound>{};
  final savingAuthority = <String>{};
  final authoritySending = <(String, String, String, String)>{};
  Future<void> moderation = Future.value();
  final syncing = <(String, String)>{};
  final active = <String>{};
  final pendingResets = <String>{};
  final repairing = <String, Future<bool>>{};
  final upgradeAttempts = <(String, String), int>{};
  final readBackoff = <String>{};
  final readTimers = <String, Timer>{};
  final reading = <String>{};
  final readAttempts = <(String, String), int>{};
  int readRevision = 0;
  final wake = <String>{};
  final timers = <String, Timer>{};
  final reviewClock = Stopwatch()..start();
  final reviews = <String, ({int next, int delay})>{};
  // Keep only the most recent encrypted file while successive batches arrive.
  ({String mid, _TransferData enc, Map<String, Object?> body})? mediaBatch;
  final photoRetries = <(String, String), Timer>{};
  Timer? mediaExpiry;
  void clearMedia() {
    mediaExpiry?.cancel();
    mediaExpiry = null;
    mediaBatch = null;
  }

  Timer? radioGrace;
  final radioAt = <String, int>{};
  final radioAttempts = <String, bool Function()>{};
  final sending = <String, Future<void>>{};
  final checks = <String, _TransferCheck>{};
  final saved = <(String, String), Completer<bool>>{};
  final peerReceipts = <SealedLink, Set<Completer<bool>>>{};

  void peerLost(SealedLink link) {
    for (final waiter
        in peerReceipts.remove(link) ?? const <Completer<bool>>{}) {
      if (!waiter.isCompleted) waiter.complete(false);
    }
  }

  int localChecks = 0, savedReceipts = 0;
  final rosters = <(String, String), Future<bool>>{};
  final expiry = <String, Timer>{};
  final declines = <String, Timer>{};
  bool closed = false;

  void close() {
    closed = true;
    clearMedia();
    for (final timer in photoRetries.values) {
      timer.cancel();
    }
    photoRetries.clear();
    frames.clear();
    for (final wait in saved.values) {
      if (!wait.isCompleted) wait.complete(false);
    }
    for (final timer in declines.values) {
      timer.cancel();
    }
    for (final timer in expiry.values) {
      timer.cancel();
    }
    expiry.clear();
    declines.clear();
    saved.clear();
    peerReceipts.clear();
    rosters.clear();
    for (final timer in readTimers.values) {
      timer.cancel();
    }
    readTimers.clear();
    readBackoff.clear();
    radioGrace?.cancel();
    radioAttempts.clear();
    for (final check in checks.values) {
      if (!check.answer.isCompleted) check.answer.complete(null);
    }
    checks.clear();
    for (final timer in timers.values) {
      timer.cancel();
    }
    timers.clear();
    reviews.clear();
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
      if ((chatOf(chatId)?.revision ?? 0) > 0)
        'epoch': chatOf(chatId)!.revision,
      'delivered': 0,
      'total': recips.length,
      if (extra['reaction'] == null && _readsAllowed(chatId)) 'askRead': true,
      ...extra,
      if (state.settings.maximum) 'torRequired': true,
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
    Future<TxResult> Function(String rid)? transfer,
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
            r = transfer != null
                ? await transfer(rid)
                : await _sendSavedText(
                    m,
                    rid,
                    body,
                    radio: radio,
                    automatic: directOnly || radio,
                  );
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
      'epoch': ?m['epoch'],
      if (m['askRead'] == true && state.settings.readReceipts) 'askRead': true,
      'id': m.id,
      'text': m.text,
      if (m['pointFix'] case final int fix) 'pointFix': fix,
      if (m['buzz'] == true && m.text == buzzText) 'buzz': true,
      if (m['reaction'] is int) 'reaction': m['reaction'],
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
    if (m == null || m.unsent || m.from == 'system' || m['reaction'] != null) {
      return null;
    }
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
    return <String, Object?>{
      'id': id,
      'who': who,
      'mid': who == me.id ? id : '$who.$id',
    };
  }

  // The envelope authenticates the reply's author, not the quoted words.
  // Never take an excerpt or a file type from the received reference.
  @override
  Future<Map<String, Object?>?> _verifiedReply(
    String chatId,
    Object? raw, {
    bool reaction = false,
  }) async {
    final ref = parseRe(raw);
    if (ref == null) return null;
    final who = ref['who'] as String;
    final mid = ref['mid'] as String;
    final chat = chatOf(chatId);
    final participant = chat?.type == 'group'
        ? (chat?.members ?? const []).contains(who)
        : who == chatId;
    if (who != me.id && !participant) return null;
    await db.waitForMessage(mid);
    final row = await db.get('messages', mid);
    if (unsent.contains(mid)) return reaction ? null : ref;
    // Allow out-of-order delivery. Display only after the original arrives.
    if (row == null) return ref;
    if (row is! Map ||
        row['chatId'] != chatId ||
        row['id'] != mid ||
        row['from'] != (who == me.id ? 'me' : who) ||
        row['reaction'] != null ||
        row['unsent'] == true) {
      return null;
    }
    if (!reaction) {
      final text = row['text'];
      if (text is String && text.isNotEmpty) {
        ref['text'] = meshPixels(text) == null
            ? cut(text, 0, reText)
            : t('meshPhoto');
      }
      final att = row['att'];
      if (att is Map && kinds.contains(att['kind'])) ref['kind'] = att['kind'];
    }
    return ref;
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

  // The composer restores the draft on error. Until the first encrypted
  // write commits, this item must not become the persisted chat preview.
  Future<void> _commitOutgoing(Msg m, String preview, [String? kind]) async {
    final storage = db;
    final session = _delivery;
    try {
      await storage.waitForMessage(m.id);
    } catch (_) {
      m.unsent = true;
      state.outbox.remove(m.id);
      state.msgs(m.chatId)?.removeWhere((item) => item.id == m.id);
      try {
        // The outbox index is written before the actual row.
        await storage.delMsg(m.id);
      } catch (_) {
        // Startup also removes dangling outbox entries.
      }
      rethrow;
    }
    // Reactions travel through the durable queue, but are metadata on a
    // bubble. Keep the last actual message (including literal emoji) intact.
    if (m.unsent || session.closed || m['reaction'] != null) return;
    final chat = chatOf(m.chatId);
    if (chat != null && chat.lastTs <= m.ts) {
      touchChat(m.chatId, preview, m.ts, 0, kind);
    }
  }

  Future<Msg> react(String chatId, String target, String symbol) async {
    final ref = localRef(chatId, target);
    if (ref == null || !validReaction(symbol)) throw RipploError('no_message');
    ref
      ..remove('text')
      ..remove('kind');
    int seq = 1;
    for (final item in state.msgs(chatId) ?? const <Msg>[]) {
      final old = item['reaction'];
      if (old is int &&
          old >= seq &&
          item.from == 'me' &&
          item.re?['mid'] == target) {
        seq = old + 1;
      }
    }
    return _queueText(chatId, symbol, ref, reaction: seq);
  }

  @override
  Future<Msg> sendText(String chatId, Object? text, [String? replyTo]) async {
    if (text is! String || text.trim().isEmpty) throw RipploError('empty');
    if (text.length > maxText) throw RipploError('too_long');
    final re = truthy(replyTo) ? localRef(chatId, replyTo!) : null;
    return _queueText(chatId, text, re);
  }

  // Keep the original geo: text for older clients. Zero denotes a manual
  // pin, positive values are GPS uncertainty in metres. Absence is unknown.
  Future<Msg> sendLocation(
    String chatId,
    String text,
    int? accuracy,
    String? replyTo,
  ) {
    if (!text.startsWith('geo:') || text.length > 80) {
      throw RipploError('invalidPoint');
    }
    final re = truthy(replyTo) ? localRef(chatId, replyTo!) : null;
    return _queueText(
      chatId,
      text,
      re,
      pointFix: accuracy == null
          ? 0
          : (accuracy > 0 && accuracy <= 100000 ? accuracy : null),
    );
  }

  Future<Msg> sendBuzz(String peer) async {
    final c = contactOf(peer);
    if (!consented(c) ||
        c?.conflict != false ||
        chatOf(peer)?.type != 'direct') {
      throw RipploError('no_chat');
    }
    final at = now();
    final pending = _delivery.buzzOut;
    pending.removeWhere((_, ts) => at - ts >= _buzzCooldownMs || at < ts);
    if (pending.containsKey(peer)) throw RipploError('buzzWait');
    pending[peer] = at;
    try {
      return await _queueText(peer, buzzText, null, buzz: true);
    } catch (_) {
      if (pending[peer] == at) pending.remove(peer);
      rethrow;
    }
  }

  Future<Msg> _queueText(
    String chatId,
    String text,
    Map<String, Object?>? re, {
    int? reaction,
    bool buzz = false,
    int? pointFix,
  }) async {
    final session = _delivery;
    final o = newOutgoing(chatId, {
      'text': text,
      're': ?re,
      if (buzz) 'buzz': true,
      'pointFix': ?pointFix,
      'reaction': ?reaction,
    });
    await _commitOutgoing(
      o.m,
      meshPixels(text) == null ? text : t('meshPhoto'),
    );
    if (o.m.unsent || session.closed) return o.m;
    if (reaction != null && reaction > 1) {
      await _compactPendingReactions([o.m]);
      if (o.m.unsent || session.closed) return o.m;
    }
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
    String? album,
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
    final chat = chatOf(chatId);
    final session = _delivery;
    final storage = db;
    final torAtSelection = state.settings.maximum;
    // Common boundary for camera, gallery, Android shares and forwarding.
    // Test transports may carry arbitrary test bytes instead of media.
    if (mesh is MeshBridge && (kind == 'image' || kind == 'video')) {
      try {
        const channel = MethodChannel('messenger/documents');
        if (kind == 'image') {
          CompressedImage clean;
          try {
            clean = await compressImage(file.bytes, file.type);
          } on Exception {
            final jpeg = await channel.invokeMethod<Uint8List>(
              'privateImage',
              file.bytes,
            );
            clean = (bytes: jpeg!, type: 'image/jpeg');
          }
          file = (
            bytes: clean.bytes,
            type: clean.type,
            duration: file.duration,
          );
        } else {
          final mp4 = await channel.invokeMethod<Uint8List>(
            'privateVideo',
            file.bytes,
          );
          file = (bytes: mp4!, type: 'video/mp4', duration: file.duration);
        }
      } catch (_) {
        throw RipploError('privateMediaError');
      }
      if (file.bytes.length > maxFile) throw RipploError('too_big');
      if (session.closed || !identical(chat, chatOf(chatId))) {
        throw RipploError('no_chat');
      }
    }
    final bytes = file.bytes;
    final attId = hex(random(16));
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
    final ({Msg m, List<String> recips}) o;
    try {
      await storage.putBin('blobs', attId, bytes);
      if (session.closed || !identical(chat, chatOf(chatId))) {
        throw RipploError('no_chat');
      }
      o = newOutgoing(chatId, {
        if (torAtSelection) 'torRequired': true,
        'album': ?albumTag(album),
        'att': att,
        'progress': 0,
        'text': ?cap,
        're': ?re,
      });
      await _commitOutgoing(
        o.m,
        cap ?? (kind == 'file' ? documentName(name) : ''),
        kind,
      );
    } catch (_) {
      try {
        await storage.del('blobs', attId);
      } catch (_) {
        // Return the original storage error to the composer.
      }
      rethrow;
    }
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
    final g = groupOf(m.chatId);
    final att = m.att!;
    final dur = att.duration;
    final aw = att.wave;
    final re = m.re;
    final body = <String, Object?>{
      't': 'att',
      'album': ?albumTag(m['album']),
      'epoch': ?m['epoch'],
      if (m['askRead'] == true && state.settings.readReceipts) 'askRead': true,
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
    // Each recipient finishes independently, including its storage receipt.
    await fanout(
      m,
      body,
      recips,
      transfer: (rid) async {
        if (!_direct(rid) && mobile._mediaCandidate(rid, m)) {
          await mobile._sendMediaBatch(rid, m, enc, body);
          return txFail;
        }
        final local = await _sendAttachmentTo(
          m,
          rid,
          enc,
          body,
          directOnly: directOnly,
          progress: (delta, reused) {
            acked += delta;
            if (reused > 0) {
              m['reusedChunks'] = (m['reusedChunks'] as int? ?? 0) + reused;
            }
            if (delta != 0) m.progress = acked / all;
          },
        );
        if (!local.ok && mobile._mediaCandidate(rid, m)) {
          await mobile._sendMediaBatch(rid, m, enc, body);
        }
        return local;
      },
    );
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

  Future<void> setRetryPaused(String msgId, bool paused) async {
    final m = state.outbox[msgId];
    if (m == null || m.unsent || !m.waiting || m.retryPaused == paused) return;
    m.put('retryPaused', paused ? true : null);
    await persistMsg(m);
    if (!paused && !m.unsent && !m.retryPaused) {
      _considerRadio();
      for (final id in (m.undelivered ?? const []).whereType<String>()) {
        if (_reachable(id) || mobile._canUsePrivate(id)) resendFor(id);
      }
    }
  }

  Future<void> _retryMessage(Msg m, {String? only, bool radio = false}) async {
    if (m.unsent || m.from != 'me' || !m.waiting || _delivery.closed) {
      return;
    }
    if (_heldForTor(m)) return;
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
    if (only == null && !radio && m.att == null) {
      // Manual retry after the hourly window checks storage first. Preserve
      // any unsent recipients and all genuinely offline delivery options.
      final time = now();
      recips.removeWhere((id) {
        if (!mobile.available(id) || !mobile._lateEligible(id, m, time)) return false;
        mobile._checkLate(id, m, time);
        return true;
      });
      if (recips.isEmpty) return;
    }
    m.errored = false;
    final att = m.att;
    final session = _delivery;
    Future<void> attachment() async {
      final recent = session.mediaBatch;
      if (only != null &&
          recent != null &&
          recent.mid == m.id &&
          !_direct(only) &&
          mobile._mediaCandidate(only, m)) {
        await mobile._sendMediaBatch(only, m, recent.enc, recent.body);
        return;
      }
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
      !_heldForTor(m) &&
      !(radio && _requiresTor(m)) &&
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
              (_onlinePeer(id) ||
                  _direct(id) ||
                  (_canRelay(m) &&
                      !mobile.pending(m, id) &&
                      !mobile._privateWaiting(id, m))),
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
    if (!radio && !q.closed) {
      _resumeRosters(id);
      _resumeModeration(id);
      if (mobile.supported) mobile._probeContact(id);
    }
    if (!radio && state.settings.readReceipts) _wakeReads(id);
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
      if (!_reachable(id) && !mobile._canUsePrivate(id)) return;
      // A fresh hello can arrive before an earlier send times out.
      q.timers.remove(id)?.cancel();
      if (q.active.contains(id)) {
        q.wake.add(id);
        return;
      }
    }
    _startRetry(id, radio, 0);
  }

  // A local link can recover silently after the short retry burst. Reuse
  // the maintenance tick and foreground event, without a new wake timer.
  bool _reviewable(Msg m, String id) =>
      m.waiting &&
      _canRelay(m) &&
      !m.privateSubmitted &&
      _eligible(m, id, false) &&
      !mobile.pending(m, id);

  @override
  void _reviewLocalOutbox() {
    final q = _delivery;
    if (q.closed) return;
    if (state.outbox.isEmpty) {
      q.reviews.clear();
      return;
    }
    final peers = <String>{};
    for (final m in state.outbox.values) {
      for (final id in (m.undelivered ?? const []).whereType<String>()) {
        if (_reviewable(m, id)) peers.add(id);
      }
    }
    q.reviews.removeWhere((id, _) => !peers.contains(id));
    final time = q.reviewClock.elapsedMilliseconds;
    for (final id in peers) {
      final last = q.reviews[id];
      if ((last != null && time < last.next) ||
          q.active.contains(id) ||
          q.timers.containsKey(id) ||
          !_direct(id)) {
        continue;
      }
      final delay = last == null ? 300000 : min(1800000, last.delay * 2);
      q.reviews[id] = (next: time + delay, delay: delay);
      // One pass only. A real route event still preempts this backoff.
      _startRetry(id, false, 0, review: true);
    }
  }

  void _startRetry(String id, bool radio, int step, {bool review = false}) {
    final q = _delivery;
    if (!q.active.add(id)) return;
    fire(
      _drain(q, id, radio, review).whenComplete(() {
        q.active.remove(id);
        if (q.closed) return;
        if (q.wake.remove(id) &&
            (_reachable(id) || mobile._canUsePrivate(id))) {
          resendFor(id);
        } else if (review) {
          if (!state.outbox.values.any((m) => _reviewable(m, id))) {
            q.reviews.remove(id);
          }
        } else if (!radio) {
          if (_reachable(id)) {
            _retryLater(id, step);
          } else if (contactOf(id) case final peer?
              when _radioCandidate(peer)) {
            // The previous grace timer may have fired while still sending.
            _considerRadio();
          }
        }
      }),
    );
  }

  Future<void> _drain(
    _DeliveryQueue q,
    String id,
    bool radio,
    bool review,
  ) async {
    bool reachable() {
      final c = contactOf(id);
      return !q.closed &&
          c != null &&
          !truthy(c.request) &&
          (!review || _direct(id)) &&
          (radio ? c.cardAck : _reachable(id) || mobile._canUsePrivate(id));
    }

    final batch =
        state.outbox.values.where((m) => _eligible(m, id, radio)).toList()
          ..sort((a, b) {
            if (!radio && (a.att == null) != (b.att == null)) {
              return a.att == null ? -1 : 1;
            }
            return a.ts.compareTo(b.ts);
          });
    for (final m in batch) {
      if (!reachable()) return;
      if (!radio &&
          !_reachable(id) &&
          m.chatId != id &&
          !mobile._groupReserve(id, m)) {
        continue;
      }
      if (!radio &&
          !_direct(id) &&
          !_onlinePeer(id) &&
          !_canRelay(m) &&
          !mobile._mediaCandidate(id, m)) {
        continue;
      }
      if (!radio && !_direct(id) && mobile._privateWaiting(id, m)) {
        continue;
      }
      if (review && !_reviewable(m, id)) continue;
      if (!await db.isQueued(m.id)) continue;
      if (!radio && mobile.pending(m, id)) {
        if (review) continue;
        if (!_direct(id)) continue;
        mobile._probeLocal(id, m);
        if (!mobile.offline) continue;
      }
      while (q.sending.containsKey(m.id)) {
        await q.sending[m.id];
      }
      if (!reachable()) return;
      if (!m.waiting || !_eligible(m, id, radio)) continue;
      if (review && !_reviewable(m, id)) continue;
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
      if (!radio && (mobile.pending(m, id) || mobile._privateWaiting(id, m))) {
        continue;
      }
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
    state.data.remove('activity/$k');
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
    if (state.settings['hideActivity'] == true || state.hidesChat(chatId)) {
      return;
    }
    final k = '$chatId/${c.id}';
    state.data['activity/$k'] = switch (msg['activity']) {
      'file' => 'file',
      'voice' => 'voice',
      _ => 'typing',
    };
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
  Future<void> sendTyping(String chatId) => sendActivity(chatId, 'typing');

  Future<void> sendActivity(String chatId, String activity) async {
    if (state.settings['hideActivity'] == true ||
        state.settings.maximum ||
        state.hidesChat(chatId)) {
      return;
    }
    final ts = now();
    if (activity == 'typing' && ts - (lastTyping[chatId] ?? 0) < tm('typing')) {
      return;
    }
    List<String> recips;
    try {
      recips = recipientsOf(chatId);
    } catch (_) {
      return;
    }
    lastTyping[chatId] = ts;
    final g = groupOf(chatId);
    final body = utf8(
      jsonEncode({
        't': 'typing',
        'ts': ts,
        'g': ?g,
        if (activity != 'typing') 'activity': activity,
      }),
    );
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
            await _sealFor(c!, body),
          ]),
        );
      } catch (_) {}
    }
  }

  @override
  Future<void> onAppMessage(String f, Object? msg, {int? localArrival}) async {
    if (msg is! Map) return;
    final m = Map<String, Object?>.from(msg);
    final id = m['id'];
    switch (m['t']) {
      case 'msg':
        final text = m['text'];
        if (!_msgWireId(id) || text is! String || text.length > maxText) return;
        final chatId = routeChat(f, m);
        if (chatId == null) return;
        final reaction = m['reaction'];
        final re = await _verifiedReply(
          chatId,
          m['re'],
          reaction: reaction != null,
        );
        if (!_validReactionFields(reaction, text, re)) {
          return;
        }
        await receive(
          {
            if (m['pointFix'] case final int fix
                when fix >= 0 &&
                    fix <= 100000 &&
                    reaction == null &&
                    text.length <= 80 &&
                    text.startsWith('geo:'))
              'pointFix': fix,
            if (m['buzz'] == true &&
                text == buzzText &&
                reaction == null &&
                m['re'] == null &&
                chatId == f &&
                m['ts'] is int) ...{
              'buzz': true,
              'buzzAt': m['ts'],
            },
            'reaction': ?reaction,
            'id': '$f.$id',
            if (chatId != f && m['epoch'] is int) 'epoch': m['epoch'],
            'chatId': chatId,
            'from': f,
            'text': text,
            if (m['askRead'] == true && chatId == f) 'askRead': true,
            're': ?re,
          },
          meshPixels(text) == null ? text : t('meshPhoto'),
          null,
          localArrival,
        );
      case 'att':
        await _acceptDescriptor(f, m, maxChunks);
      case 'unsend':
        if (!_msgWireId(id)) return;
        final chatId = routeChat(f, m);
        if (chatId == null) return;
        final localId = '$f.$id';
        await db.waitForMessage(localId);
        final stored = await db.get('messages', localId);
        if (stored != null &&
            (stored is! Map ||
                stored['from'] != f ||
                stored['chatId'] != chatId)) {
          return;
        }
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
        if (text == null) return;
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
      case 'groupMod1':
        await _moderationInput(f, m);
      case 'group':
        await onGroup(f, m);
      case 'call':
        if (!state.settings.maximum && canCall(contactOf(f))) {
          await calls.onSignal(f, m);
        }
    }
  }

  @override
  Future<void> receive(
    Map<String, Object?> m,
    String preview, [
    String? notifyBody,
    int? localArrival,
  ]) async {
    final mid = m['id'] as String;
    if (unsent.contains(mid) ||
        await db.hasMsg(mid) ||
        await _deletedText(mid)) {
      return;
    }
    final arrivals = _delivery.failedArrivals;
    final original = arrivals[mid] ?? localArrival;
    final msg = addMsg({...m, 'ts': original ?? now(), 'status': 'received'});
    final chatId = m['chatId'] as String, from = m['from'] as String;
    final att = m['att'];
    // The local receipt and attachment cleanup both depend on this write.
    try {
      await db.waitForMessage(mid);
      arrivals.remove(mid);
      if (original != null) {
        final rows = state.msgs(chatId);
        if (rows != null &&
            rows.length > 1 &&
            rows[rows.length - 2].ts > original &&
            rows.remove(msg)) {
          final index = rows.indexWhere((row) => row.ts > original);
          rows.insert(index < 0 ? rows.length : index, msg);
        }
      }
    } catch (_) {
      arrivals[mid] = msg.ts;
      if (arrivals.length > 4096) arrivals.remove(arrivals.keys.first);
      state.msgs(chatId)?.removeWhere((item) => item.id == mid);
      rethrow;
    }
    final decision = chatOf(chatId)?.change(mid);
    if (decision?['op'] == 'hide') return;
    if (decision?['op'] == 'edit' && decision?['value'] is String) {
      preview = decision!['value'] as String;
      notifyBody = preview;
    }
    if (chatId == from &&
        chatOf(chatId) == null &&
        !msg.unsent &&
        msg['reaction'] == null) {
      final peer = contactOf(from);
      if (peer != null && peer.request == null) {
        final direct = ensureChat(from, 'direct', peer.name);
        await persistChat(direct);
      }
    }
    if (msg['reaction'] case final int seq) {
      // A withdrawal or late duplicate must not ring, create unread messages,
      // or expose the protocol marker in a notification. Keep it in history
      // so an older delivery cannot resurrect a removed reaction.
      if (msg.text == clearReaction) return;
      final target = msg.re?['mid'];
      for (final other in state.msgs(chatId) ?? const <Msg>[]) {
        if (other.from == from &&
            other.re?['mid'] == target &&
            other['reaction'] is int &&
            (other['reaction'] as int) > seq) {
          return;
        }
      }
    } else {
      _awaitVisibility(msg);
      clearTyping(chatId, from);
      final current = chatOf(chatId);
      if (original != null &&
          current != null &&
          current.lastTs > original &&
          (current.lastText.isNotEmpty || current.lastKind != null)) {
        current.unread++;
        fire(_savePreview(current, 0, msg.id));
      } else {
        touchChat(
          chatId,
          preview,
          msg.ts,
          1,
          att is Map ? att['kind'] as String? : null,
          msg.id,
        );
      }
    }
    final chat = chatOf(chatId);
    final mode = chat?.alertMode;
    final body = (msg.text ?? '').toLowerCase();
    final mentioned =
        mode == 'mentions' &&
        body.contains('@') &&
        {'all', 'toți', me.name.trim().toLowerCase()}.any(
          (name) =>
              name.isNotEmpty &&
              RegExp(
                r'(?:^|[^\p{L}\p{M}\p{N}_@])@' +
                    RegExp.escape(name) +
                    r'(?![\p{L}\p{M}\p{N}_])',
                unicode: true,
              ).hasMatch(body),
        );
    if (chat?.vaultHidden != true &&
        !silentNow &&
        mode != 'off' &&
        (mode != 'mentions' || mentioned)) {
      final who = contactOf(from)?.name ?? '';
      final stamp = msg['buzzAt'];
      final at = now();
      final previous = _delivery.lastBuzz;
      final sender = contactOf(from);
      final buzz =
          msg['buzz'] == true &&
          stamp is int &&
          (at - stamp).abs() <= 60000 &&
          chat?.type == 'direct' &&
          chat?.excluded == false &&
          chat?['archived'] != true &&
          chatId == from &&
          consented(sender) &&
          sender?.conflict == false &&
          !msg.unsent &&
          decision == null &&
          state.settings.buzzAlerts &&
          state.call == null &&
          !groupCalls.busy;
      if (msg['buzz'] == true) {
        // A stale or rate-limited nudge is still in history. Do not ring again.
        if (!buzz || (previous != null && at - previous < _buzzCooldownMs)) {
          return;
        }
        _delivery.lastBuzz = at;
      }
      (buzz ? buzzNotifier ?? notifier : notifier)((
        title: state.settings['senderOnlyAlerts'] == true
            ? who
            : chat?.type == 'group' ? '${chat!.name}: $who' : who,
        body: state.settings['senderOnlyAlerts'] == true ? t('newMessage') : notifyBody ?? preview,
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
    if (existing != null || _revokedBefore(f, g) > 0) return;
    for (final v in cards) {
      if (v.id != me.id) await learnCard(v, 'group');
    }
    if (chatOf(g) != null || _revokedBefore(f, g) > 0) return;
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
    if (localId.startsWith('$chatId.')) {
      final owner = chatOf(chatId);
      if (owner != null) {
        for (final field in ['unseenIds', 'pendingReads']) {
          if (owner[field] == null) continue;
          final ids = _ids(owner, field)
            ..remove(localId.substring(chatId.length + 1));
          owner.put(field, ids.isEmpty ? null : ids);
        }
      }
    }
    // Stop retries synchronously, before any history or media read.
    final owner = chatOf(chatId);
    if (owner?['pinnedMessage'] == localId) owner!.remove('pinnedMessage');
    final previous = state.msgs(chatId);
    final sending = state.outbox[localId];
    if (sending != null && sending.chatId == chatId) {
      sending.unsent = true;
      state.outbox.remove(localId);
    }
    // Before the first open, memory may contain only pending messages.
    // Merge the saved replies before redaction so they are not missed.
    final list = loaded.contains(chatId)
        ? state.msgs(chatId)
        : await loadMessages(chatId);
    final i = list == null ? -1 : list.indexWhere((x) => x.id == localId);
    final m = i < 0 ? (sending?.chatId == chatId ? sending : null) : list![i];
    if (owner != null &&
        owner.unread > 0 &&
        i >= 0 &&
        m?.status == 'received' &&
        m?['reaction'] == null) {
      final newer = list!
          .skip(i + 1)
          .where(
            (row) =>
                row.status == 'received' &&
                row['reaction'] == null &&
                !row.unsent,
          )
          .take(owner.unread)
          .length;
      if (newer < owner.unread) owner.unread = owner.unread - 1;
    }
    // A user-deleted incoming row must not be requested again as missing.
    if (m?.status == 'received' && unsent.add(localId)) {
      if (unsent.length > maxUnsent) unsent.remove(unsent.first);
      await db.put('kv', 'unsent', unsent.toList());
    }
    if (m != null) m['unsent'] = true;
    if (i >= 0) list!.removeAt(i);
    if (!identical(previous, list)) {
      previous?.removeWhere((msg) => msg.id == localId);
    }
    final att = m?['att'];
    if (att is Map && att['attId'] is String) {
      await db.del('blobs', att['attId'] as String);
    }
    if (m != null) {
      await xftp._remove(m);
      await db.delMsg(localId);
    }
    for (final x in (list ?? const <Msg>[]).toList()) {
      final re = x.re;
      if (x['reaction'] != null && re?['mid'] == localId) {
        x.unsent = true;
        state.outbox.remove(x.id);
        list!.remove(x);
        await db.delMsg(x.id);
        continue;
      }
      if (re != null &&
          re['mid'] == localId &&
          (truthy(re['text']) || truthy(re['kind']))) {
        re.remove('text');
        re.remove('kind');
        await persistMsg(x);
      }
    }
    final chat = chatOf(chatId);
    if (chat != null) {
      final List<Map<String, Object?>> remaining =
          state.msgs(chatId) ?? await db.msgs(chatId);
      _restoreMessagePreview(chat, remaining);
      await persistChat(chat);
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
          bool permitted() =>
              !_delivery.closed &&
              !_suspendTraffic &&
              to.contains(rid) &&
              (u['torRequired'] != true || state.settings.maximum);
          if (!permitted()) continue;
          final body = <String, Object?>{
            't': 'unsend',
            'id': u['id'],
            if (truthy(u['g'])) 'g': u['g'],
          };
          TxResult r = txFail;
          try {
            if (!state.settings.maximum &&
                (_direct(rid) || _hasRadio || !mobile.available(rid))) {
              final packet = await buildPacket(c, body);
              if (!permitted() || state.settings.maximum) continue;
              r = await transmit(packet);
            }
            if (!r.ok && permitted() && mobile.available(rid)) {
              final last = u['sentAt'];
              final previous = last is Map ? last[rid] : null;
              final elapsed = previous is int ? now() - previous : -1;
              if (elapsed >= 0 && elapsed < tm('smpRetry')) continue;
              try {
                await mobile._post(rid, body, needed: permitted);
                // SMP submission is not a deletion receipt.
                u['sentAt'] = {if (last is Map) ...last, rid: now()};
                continue;
              } on SxException {
                // Keep the withdrawal queued for the next available route.
              }
            }
          } catch (_) {
            r = txFail;
          }
          if (r.ok) to.remove(rid);
        }
      }
      unsends = unsends.where((u) => (u['to'] as List).isNotEmpty).toList();
      await _saveWithdrawals();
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
    if (m == null || m.externalCopy) throw RipploError('no_message');
    final recips = recipientsOf(chatId);
    final g = groupOf(chatId);
    final tor = _requiresTor(m);
    await removeMessage(chatId, localId);
    unsends.add({
      if (tor || state.settings.maximum) 'torRequired': true,
      'id': localId,
      'g': ?g,
      'to': [...recips],
    });
    await _saveWithdrawals();
    fire(flushUnsends());
  }

  Future<void> _recentImages(List<Map<String, Object?>> rows) async {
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
      try {
        final bytes = await db.getBin('blobs', att['attId'] as String);
        if (bytes != null) {
          att['bytes'] = bytes;
          budget -= bytes.length;
        }
      } on RipploError catch (e) {
        if (e.code != 'decrypt_failed') rethrow;
        // Only this optional preview failed authentication. The explicit
        // open path still verifies the blob and reports unavailable media.
        diagLog('Image preview failed authentication');
      }
    }
  }

  void _mergePreview(Msg? live, HistoryRow row) {
    final media = row['att'];
    final att = live?.att;
    if (att == null ||
        live!.unsent ||
        att.kind != 'image' ||
        media is! Map ||
        media['kind'] != 'image' ||
        att.attId == null ||
        media['attId'] != att.attId) {
      return;
    }
    if (media['bytes'] case final Uint8List bytes) att.bytes ??= bytes;
  }

  // Only the conversation screen uses a moving window. Bulk operations
  // (notably redacting replies) explicitly request the complete history.
  bool _keepLive(Msg m) =>
      state.outbox.containsKey(m.id) ||
      m.status == 'xftpSending' ||
      m.status == 'xftpUnknown' ||
      m['xfReceiptPending'] == true ||
      m['xfDownloading'] == true ||
      m.status == 'sending' ||
      m.status == 'encrypting';

  Future<HistorySlice?> showHistory(
    HistoryCursor cursor, {
    String? before,
    String? after,
    String? around,
    required bool Function() current,
    Set<String> keep = const {},
  }) async {
    final id = cursor.chatId;
    final owner = chatOf(id);
    final memory = {for (final m in state.msgs(id) ?? const <Msg>[]) m.id: m};
    final slice = await cursor.read(
      before: before,
      after: after,
      around: around,
      include: {
        ...keep,
        if (owner?['pinnedMessage'] case final String mid) mid,
      },
    );
    if (current() && !cursor.closed) await _recentImages(slice.rows);
    if (!current() || cursor.closed || !identical(owner, chatOf(id))) {
      return null;
    }
    final live = {for (final m in state.msgs(id) ?? const <Msg>[]) m.id: m};
    final window = <String, Object?>{};
    for (final row in slice.rows) {
      final mid = row['id'] as String;
      if (unsent.contains(mid) ||
          memory[mid]?.unsent == true ||
          live[mid]?.unsent == true ||
          !cursor.contains(mid)) {
        continue;
      }
      _mergePreview(live[mid], row);
      window[mid] = live[mid] ?? row;
    }
    for (final m in live.values) {
      // Never discard arrivals during a read or a transfer holding a live reference.
      if (m.unsent || unsent.contains(m.id) || window.containsKey(m.id)) {
        continue;
      }
      final arrived = cursor.arrivedSince(m.id, slice.through);
      if (arrived || _keepLive(m) || keep.contains(m.id)) {
        window[m.id] = m;
      }
    }
    loaded.remove(id);
    state.messages[id] = state.list<Msg>(window.values);
    xftp._resume(state.msgs(id)!);
    return slice;
  }

  void releaseHistory(HistoryCursor cursor) {
    final id = cursor.chatId;
    final rows = state.msgs(id);
    final cold = <String>{
      for (final m in rows ?? const <Msg>[])
        if (cursor.contains(m.id) && !_keepLive(m)) m.id,
    };
    cursor.close();
    if (rows == null || cold.isEmpty) return;
    loaded.remove(id);
    state.messages[id] = state.list<Msg>(
      rows.where((m) => !cold.contains(m.id)),
    );
  }

  final _opening = <String, Future<ObsList<Msg>>>{};
  final _mediaReads = <String, Future<Uint8List?>>{};

  bool localCopyIdle(String id, String blob) =>
      !_delivery.closed && !_delivery.sending.containsKey(id) &&
      !_delivery.checks.containsKey(id) && !_mediaReads.containsKey(blob) &&
      !pending.containsKey(blob) && !state.outbox.containsKey(id) &&
      !xftp.pending.any((item) => item.id == id) &&
      (documents.current?.outcome != null || documents.current == null);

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
    await _recentImages(rows);
    if (chat != null && !identical(chat, chatOf(chatId))) {
      return state.list<Msg>();
    }
    final mem = {for (final x in state.msgs(chatId) ?? const <Msg>[]) x.id: x};
    for (final row in rows) {
      _mergePreview(mem[row['id']], row);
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
    final history = state.msgs(chatId)!;
    final last = history.lastOrNull;
    if (chat != null &&
        last != null &&
        last['reaction'] is int &&
        last.ts == chat.lastTs &&
        last.text == chat.lastText) {
      // Only repair a preview proven to belong to that stored reaction.
      // An ordinary text message can contain the very same emoji.
      _restoreMessagePreview(chat, history);
      state.chats.sort((a, b) => b.lastTs.compareTo(a.lastTs));
      fire(persistChat(chat));
    }
    xftp._resume(history);
    return history;
  }

  @override
  void markRead(
    String chatId, {
    Set<String>? visibleIds,
    bool clearUnread = true,
  }) {
    final chat = chatOf(chatId);
    if (chat == null) return;
    final clear = clearUnread && chat.unread != 0;
    if (!clear && visibleIds == null) return;
    final changed = _chatVisible(chat, visibleIds);
    if (clear) {
      chat.unread = 0;
      chat['readEpoch'] = (chat['readEpoch'] as int? ?? 0) + 1;
    }
    if (clear) {
      fire(_savePreview(chat));
    } else if (changed) {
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
    final body = {
      if (announcements) 'announcements': true,
      if (description.trim().isNotEmpty) 'description': description.trim(),
      't': 'group',
      'g': g,
      'name': clean,
      'members': [b64(me.card), for (final i in ids) contactOf(i)!.card],
    };
    chat['pendingRoster'] = [...ids];
    chat['rosterPacket'] = body;
    await persistChat(chat);
    await Future.wait([for (final id in ids) _sendRoster(chat, id)]);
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
    await _storePart(hex(ch.attId), index, total, bytes, maxChunks);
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
      final re = await _verifiedReply(chatId, msg['re']);
      silentNow = truthy(silent);
      await receive(
        {
          'id': mid,
          'chatId': chatId,
          'from': f,
          'att': att,
          'album': ?albumTag(msg['album']),
          if (msg['askRead'] == true && chatId == f) 'askRead': true,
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
