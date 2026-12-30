part of 'messenger_core.dart';

/// A receive command can outlive its reply. The SDK may still report the
/// original invitation on the first status reads, including after a restart.
/// Count only successful reads of that same row, never network failures.
class XftpInvitationChecks {
  final _seen = Expando<int>();

  int? retrySeconds(Map<String, Object?> row, String status) {
    final count = _seen[row] ?? 0;
    if (status != 'rcvInvitation' || row['xfDownloading'] != true ||
        row['xfSaved'] == true || row['unsent'] == true ||
        row['xfDetached'] == true) {
      if (count != 0) _seen[row] = null;
      return null;
    }
    if (count >= 3) return null;
    _seen[row] = count + 1;
    return 2 << count;
  }
}

/// Native SimpleX file items live on a specific paired lane. A receipt is
/// emitted only after the local encrypted file has been fully authenticated.
class XftpTransfers {
  static int pollingLimit({required bool conserve, required bool call,
      required bool mobile, required bool queued}) {
    if (call || conserve) return 1;
    if (mobile || queued) return 2;
    return 3;
  }

  XftpTransfers._(this._core);
  final _Base _core;
  final _invitations = XftpInvitationChecks();
  final _rates = <String, (int, int, int, int)>{};
  final _clock = Stopwatch()..start();

  // Volatile only. A byte count is never proof of delivery.
  ({int percent, int speed, int? seconds})? progress(Msg m) {
    final sample = _rates[m.id];
    if (sample == null || m.unsent ||
        (m.status != 'xftpSending' && m['xfDownloading'] != true)) {
      return null;
    }
    final (done, total, time, speed) = sample;
    final rate = _clock.elapsedMilliseconds - time <= 10000 ? speed : 0;
    return (percent: min(99, done * 100 ~/ total), speed: rate,
        seconds: rate > 0 ? ((total - done) / rate).ceil() : null);
  }

  void _sample(Msg m, SxFile f) {
    final bytes = f.transferred;
    final old = _rates[m.id];
    if (bytes == null || bytes < 0 || bytes >= f.size) {
      if (_rates.remove(m.id) != null) _core.state.touch();
      return;
    }
    final now = _clock.elapsedMilliseconds;
    final dt = old == null ? 0 : now - old.$3;
    // Do not lose the baseline on repeated native counters. Stalled rates
    // expire in progress() and a restarted transfer starts a new sample.
    if (old != null && old.$2 == f.size && bytes >= old.$1 &&
        (dt < 500 || (bytes == old.$1 && dt < 10000))) {
      return;
    }
    final measured = old != null && old.$2 == f.size && bytes > old.$1 && dt >= 500 && dt <= 10000
        ? (bytes - old.$1) * 1000 ~/ dt : 0;
    final speed = old != null && old.$2 == f.size && old.$4 > 0 && measured > 0
        ? (dt >= 4000 ? measured : (old.$4 * 2 + measured) ~/ 3) : measured;
    _rates[m.id] = (bytes, f.size, now, speed);
    if (old == null || bytes != old.$1 || speed != old.$4) _core.state.touch();
  }

  Iterable<Msg> get pending sync* {
    yield* _parked.values.where((m) => !m.unsent && Db.tracksFile(m));
    for (final entry in _timers.values) {
      final m = entry.$2;
      if (!m.unsent && Db.tracksFile(m)) yield m;
    }
    for (final m in _active.values) {
      if (!_timers.containsKey(m.id) && !_parked.containsKey(m.id) &&
          !m.unsent && Db.tracksFile(m)) {
        yield m;
      }
    }
  }

  final _preparing = <String>{};

  // A transfer is still live between polls. Offline bookkeeping and
  // receipt-only retries do not delay updates indefinitely.
  bool get busyForUpdate =>
      _preparing.isNotEmpty ||
      _active.values.any((m) => !m.unsent && m['xfSaved'] != true &&
          m.status != 'delivered' && !_parked.containsKey(m.id)) ||
      _timers.values.any((entry) {
        final m = entry.$2;
        return !m.unsent && m['xfSaved'] != true &&
            (m.status == 'xftpSending' || m['xfDownloading'] == true);
      });

  final _parked = <String, Msg>{};
  final _active = <String, Msg>{};
  final _timers = <String, (int, Msg)>{};
  Timer? _wake;
  int _nextWake = 0;
  bool _draining = false;

  void _arm(int due) {
    if (_draining || (_wake != null && due >= _nextWake)) return;
    _wake?.cancel();
    _nextWake = due;
    _wake = Timer(Duration(milliseconds: max(0, due - _clock.elapsedMilliseconds)), () {
      _wake = null;
      _draining = true;
      final now = max(due, _clock.elapsedMilliseconds);
      try {
        final ready = _timers.entries.where((e) => e.value.$1 <= now).toList();
        for (final entry in ready) {
          if (_timers[entry.key] != entry.value) continue;
          _timers.remove(entry.key);
          _dispatch(entry.value.$2);
        }
      } finally {
        _draining = false;
        if (_timers.isNotEmpty) _arm(_timers.values.map((e) => e.$1).reduce(min));
      }
    });
  }

  void _cancelCheck(String id) {
    _timers.remove(id);
    if (_timers.isEmpty) {
      _wake?.cancel();
      _wake = null;
    }
  }
  final _failures = <String, int>{};
  MobileFallback get _mobile => _core.mobile;
  SimplexChat? get _engine => _mobile._client;
  bool available(String peer) =>
      !_core.state.settings.maximum &&
      _mobile.available(peer) &&
      _core._filePeer(peer) &&
      _engine?.filesReady == true;

  static String _id(Msg m) => m.id.split('.').last;

  String _path(String id) {
    final dir = _engine?.filesFolder;
    if (dir == null || !xftpId.hasMatch(id)) {
      throw const SxException('xftpError');
    }
    return '$dir/$id.mxf';
  }

  Map<String, Object?> _args(Msg m) => {
    'size': m.att!.size,
    'name': documentName(m.att!['name']),
    'key': unb64(m['xfKey'] as String),
    'path': _path(_id(m)),
  };

  // Used only by an explicit comparison. Read the encrypted row on demand,
  // never retain its key or publish fingerprints to the transport.
  Future<String?> localDigest(String peer, String id, int size,
      bool Function() current) async {
    if (!current()) return null;
    final row = await _core.db.get('messages', id);
    if (!current() || row is! Map || row['chatId'] != peer ||
        row['id'] != id || row['unsent'] == true || row['attachmentMissing'] == true) {
      return null;
    }
    final local = row['localFile'];
    final key = row[local is String ? 'localKey' : 'xfKey'];
    if (key is! String || (local is! String && row['deliveryRoute'] != 'xftp')) return null;
    final digest = await documentChannel.invokeMethod<Uint8List>('xftpDigest', {
      'size': size, 'key': unb64(key),
      if (local is String) 'localId': local else 'path': _path(id.split('.').last),
    });
    return current() && digest?.length == 32 ? hex(digest!) : null;
  }

  static String _captionId(String caption) =>
      c.sha256.convert(utf8(caption)).toString();

  static bool _pendingIntent(Map row) =>
      row['from'] == 'me' &&
      row['xfItem'] == null && row['xfFile'] == null &&
      row['xfIntent'] is String && (row['xfIntent'] as String).length == 64;

  Future<void> send(String peer, String name, int size, String token) async {
    final session = _core._delivery;
    final c = _core.contactOf(peer);
    final chat = _core.chatOf(peer);
    bool current() =>
        !session.closed &&
        identical(c, _core.contactOf(peer)) &&
        identical(chat, _core.chatOf(peer)) &&
        available(peer);
    final id = hex(random(16));
    final engine = _engine;
    File? file;
    Msg? row;
    var submitted = false;
    final db = _core.db;
    _preparing.add(id);
    try {
      if (size < 1 || size > xftpLimit) throw const SxException('xftpLimit');
      if (c == null || chat == null || engine == null || !current()) {
        throw const SxException('xftpError');
      }
      final path = _path(id);
      file = File(path);
      final key = await documentChannel.invokeMethod<Uint8List>('xftpSeal', {
        'token': token,
        'size': size,
        'path': path,
      });
      if (!current() || key == null || key.length != 32) {
        throw const SxException('xftpError');
      }
      final askRead = _core._readsAllowed(peer);
      final packet = await _core.buildPacket(c, {
        if (askRead) 'askRead': true,
        't': 'xftpV1',
        'id': id,
        'size': size,
        'name': documentName(name),
        'key': b64(key),
      }, true);
      if (!current()) throw const SxException('xftpError');
      final lane = _mobile._routes(peer).first;
      final caption = 'X1.${b64(decodePacket(packet).payload)}';
      bool ready() => current() && identical(engine, _engine) &&
          _mobile._routes(peer).contains(lane);
      final sent = await _mobile._submitControl<SxFile>(
        peer, lane, () => engine.sendFile(lane, '$id.mxf', caption,
          beforeSubmit: () async {
            if (!ready()) throw const SxException('xftpOffline');
            final m = _core.addMsg({
              'id': id,
              'chatId': peer,
              'ts': now(),
              'from': 'me',
              'status': 'xftpSending',
              if (askRead) 'askRead': true,
              'total': 1,
              'delivered': 0,
              'undelivered': [peer],
              'xfIntent': _captionId(caption),
              ..._fields(lane, null, name, size, b64(key)),
            });
            row = m;
            _active[id] = m;
            await db.waitForMessage(id);
            if (!ready() || m.unsent || !identical(_active[id], m)) {
              throw const SxException('xftpOffline');
            }
            submitted = true;
          },
        ), (f) => f.item,
      );
      final m = row!;
      if (session.closed) return;
      if (m.unsent || !identical(_active[id], m)) {
        if (identical(engine, _engine)) fire(engine.cancelFile(sent.file));
        return;
      }
      if (sent.size != xftpWireSize(size)) throw const SxException('xftpError');
      m['xfItem'] = sent.item;
      m['xfFile'] = sent.file;
      m.remove('xfIntent');
      await _core.persistMsg(m);
    } catch (_) {
      if (submitted) {
        // A timeout may follow acceptance. Keep the original encrypted
        // source and its durable identity. Only read the SDK history.
        return;
      }
      final m = row;
      if (m != null && !session.closed && identical(_active[id], m)) {
        m.unsent = true;
        _core.state.msgs(peer)?.removeWhere((item) => item.id == id);
        try {
          await db.delMsg(id);
        } catch (_) {}
      }
      if (file != null) {
        try {
          await file.delete();
        } catch (_) {}
      }
      rethrow;
    } finally {
      _preparing.remove(id);
      final m = row;
      if (m != null && identical(_active[id], m)) {
        _active.remove(id);
        if (submitted && !session.closed && !m.unsent &&
            identical(chat, _core.chatOf(peer))) {
          _core.touchChat(peer, documentName(name), m.ts, 0, 'file');
          if (m.status == 'xftpSending') _schedule(m);
        }
      }
      fire(_core.documents.discard(token));
    }
  }

  Map<String, Object?> _fields(
    int lane,
    SxFile? f,
    String name,
    int size,
    String key,
  ) => {
    'deliveryRoute': 'xftp',
    'xfKey': key,
    'xfLane': lane,
    if (f != null) 'xfItem': f.item,
    if (f != null) 'xfFile': f.file,
    'att': {
      'kind': 'file',
      'name': documentName(name),
      'size': size,
      'mime': 'application/octet-stream',
    },
  };

  Future<bool> _offer(String peer, int lane, SxFile file, Map body) async {
    final id = body['id'],
        size = body['size'],
        key = body['key'],
        name = body['name'];
    if (file.outgoing ||
        id is! String ||
        !xftpId.hasMatch(id) ||
        file.name != '$id.mxf' ||
        name is! String ||
        name.length > 200 ||
        size is! int ||
        size <= 0 ||
        size > xftpLimit ||
        file.size != xftpWireSize(size) ||
        key is! String ||
        key.length != 44 ||
        unb64(key).length != 32 ||
        !_core._filePeer(peer)) {
      return false;
    }
    await _core.receive(
      {
        'id': '$peer.$id',
        'chatId': peer,
        'from': peer,
        if (body['askRead'] == true) 'askRead': true,
        ..._fields(lane, file, name, size, key),
      },
      documentName(name),
      t('notifAttachment'),
    );
    final row = _core.state
        .msgs(peer)
        ?.where(
          (m) =>
              m.id == '$peer.$id' &&
              m['xfFile'] == file.file &&
              m['xfLane'] == lane &&
              m['xfKey'] == key &&
              m['xfDownloading'] != true &&
              m['xfSaved'] != true,
        )
        .firstOrNull;
    if (row != null &&
        _core._autoAccept(peer) &&
        autoAttachmentAllowed(name, size)) {
      fire(_poll(row, accept: true, automatic: true).catchError((Object _) {}));
    }
    return true;
  }

  Future<SxFile> _info(Msg m, bool Function() valid) async {
    final lane = m['xfLane'] as int;
    if (!available(m.chatId) || !_mobile._routes(m.chatId).contains(lane)) {
      throw const SxException('xftpOffline');
    }
    if (_pendingIntent(m)) {
      final engine = _engine!;
      bool current() => valid() && m.status == 'xftpSending' &&
          identical(engine, _engine) && available(m.chatId) &&
          _mobile._routes(m.chatId).contains(lane);
      final f = await engine.findSentFile(
        lane, '${_id(m)}.mxf', xftpWireSize(m.att!.size),
        matchesCaption: (caption) => _captionId(caption) == m['xfIntent'],
        current: current,
      );
      if (!current()) throw const SxException('xftpOffline');
      if (f == null) throw const SxException('xftpUnknown');
      m['xfItem'] = f.item;
      m['xfFile'] = f.file;
      m.remove('xfIntent');
      (_mobile._controls[m.chatId] ??= {})[(lane, f.item)] = now();
      await _core.persistMsg(m);
      return f;
    }
    final f = await _engine!.fileInfo(lane, m['xfItem'] as int);
    if (f == null) throw const SxException('xftpPendingInfo');
    if (f.file != m['xfFile'] ||
        f.name != '${_id(m)}.mxf' ||
        f.outgoing != (m.from == 'me') ||
        f.size != xftpWireSize(m.att!.size)) {
      throw const SxException('xftpError');
    }
    return f;
  }

  void _schedule(Msg m, [int seconds = 1]) {
    if (m.unsent || _core._delivery.closed || _timers.containsKey(m.id)) return;
    if (_mobile.offline) {
      _parked[m.id] = m;
      return;
    }
    _parked.remove(m.id);
    // Round up to a shared 100 ms slot. Do not advance backoff deadlines.
    final due = ((_clock.elapsedMilliseconds + seconds * 1000 + 99) ~/ 100) * 100;
    _timers[m.id] = (due, m);
    _arm(due);
  }

  void _dispatch(Msg m) {
    if (m.unsent || _core._delivery.closed) return;
    if (_mobile.offline) {
      _parked[m.id] = m;
    } else {
      // Bound native status reads during a bulk restore. Receipts and
      // explicit user actions bypass the background polling budget.
      final budget = pollingLimit(
        conserve: _mobile._lowPower,
        call: _core.state.call != null || _core.groupCalls.busy,
        mobile: _core.internet.path == InternetPath.mobile,
        queued: _core.state.outbox.isNotEmpty,
      );
      if (_active.length >= budget && m['xfReceiptPending'] != true) {
        _schedule(m, _mobile._lowPower ? 4 : 2);
        return;
      }
      fire(_poll(m));
    }
  }

  bool waitingForNetwork(String id) => _parked.containsKey(id);

  void _parkOffline() {
    _wake?.cancel();
    _wake = null;
    for (final (_, message) in _timers.values) {
      if (!message.unsent && Db.tracksFile(message)) _parked[message.id] = message;
    }
    _timers.clear();
    _rates.clear();
  }

  // Recheck only existing transfers in backoff after verified SMP recovery.
  // Never send the attachment again or accept an invitation on a route event.
  void _routeRestored() {
    var slot = 0;
    for (final m in _parked.values.toList()) {
      _parked.remove(m.id);
      if (!m.unsent && Db.tracksFile(m) && !_active.containsKey(m.id)) {
        // Reset only after verified recovery. Do not assign a second slot
        // to the same transfer in the backoff loop below.
        _failures.remove(m.id);
        _schedule(m, 1 + (slot++ ~/ 4));
      }
    }
    for (final entry in _timers.entries.toList()) {
      final m = entry.value.$2;
      if (!_failures.containsKey(m.id) || _active.containsKey(m.id) ||
          m.unsent || !available(m.chatId) ||
          (m['xfReceiptPending'] != true &&
              (m['xfSaved'] == true ||
                  (m.status != 'xftpSending' && m['xfDownloading'] != true)))) {
        continue;
      }
      _cancelCheck(entry.key);
      _failures.remove(m.id);
      _schedule(m, 1 + (slot++ ~/ 4));
    }
  }

  Future<void>? _migration;
  void _startMigration() {
    final session = _core._delivery;
    final db = _core.db;
    _migration = () async {
      try {
        if (await db.get('kv', 'xfMigration220') == true || session.closed) return;
        final peers = _core.state.chats.where((c) => c.type == 'direct').map((c) => c.id);
        await db.migrateFileChecks(peers, restored: false, stopped: () => session.closed);
        if (!session.closed) await _restoreChecks();
      } catch (_) {
        // Leave the migration marker unset on failure. History remains usable.
        if (!session.closed) diagLog('XFTP recovery scan deferred');
      }
    }();
  }

  Future<void> _restoreChecks() async {
    final session = _core._delivery;
    for (final row in await _core.db.fileChecks(reset: false)) {
      if (session.closed) return;
      final peer = row['chatId'];
      if (peer is! String || _core.chatOf(peer)?.type != 'direct' ||
          row['att'] is! Map || row['id'] is! String ||
          !xftpId.hasMatch((row['id'] as String).split('.').last) ||
          _core.contactOf(peer) == null || row['xfLane'] is! int ||
          (!_pendingIntent(row) &&
              (row['xfFile'] is! int || row['xfItem'] is! int))) {
        continue;
      }
      final state = _core.state;
      state.messages[peer] ??= state.list<Msg>();
      final messages = state.msgs(peer)!;
      final existing = messages.where((m) => m.id == row['id']).firstOrNull;
      final m = existing ?? Msg(state.map(row));
      if (existing == null) messages.add(m);
      _resume([m]);
    }
  }

  void _resume(Iterable<Msg> messages) {
    for (final m in messages) {
      if (m.unsent || _active.containsKey(m.id) || m.externalCopy ||
          m['xfDetached'] == true) {
        continue;
      }
      if (m.status == 'xftpUnknown') {
        _failures.remove(m.id);
        m.status = 'xftpSending';
      }
      if (m.status == 'xftpSending' ||
          m['xfDownloading'] == true ||
          m['xfReceiptPending'] == true) {
        _schedule(m);
      }
    }
  }

  Future<void> _commitReceived(Msg m, bool Function() valid) async {
    if (!valid() ||
        m['deliveryRoute'] != 'xftp' ||
        m.from != m.chatId ||
        m.id != '${m.chatId}.${_id(m)}' ||
        !xftpId.hasMatch(_id(m)) ||
        m['xfLane'] is! int) {
      return;
    }
    try {
      await commitVerifiedXftp(
        m,
        persist: () async {
          if (!valid()) throw const SxException('xftpOffline');
          await _core.persistMsg(m);
        },
        enqueue: () async {
          final lane = m['xfLane'] as int;
          if (!valid() ||
              !available(m.chatId) ||
              !_mobile._known(m.chatId) ||
              !_mobile._routes(m.chatId).contains(lane)) {
            throw const SxException('xftpOffline');
          }
          await _mobile._ack(m.chatId, _id(m), lane);
        },
      );
      if (valid()) {
        _failures.remove(m.id);
        _core.state.touch();
      }
    } catch (_) {
      if (valid()) {
        final failures = min(6, (_failures[m.id] ?? 0) + 1);
        _failures[m.id] = failures;
        _schedule(m, (4 << failures) + Random.secure().nextInt(5));
      }
      rethrow;
    }
  }

  // Persist the recovery marker before the SDK can start receiving bytes.
  // This also keeps the row live when the chat closes during acceptance.
  static Future<void> trackDownload(
    Map<String, Object?> row, {
    required Future<void> Function() persist,
    Future<void> Function()? submit,
  }) async {
    if (row['xfDownloading'] == true) return;
    final failed = row.remove('xfFailed');
    row['xfDownloading'] = true;
    try {
      await persist();
    } catch (_) {
      row.remove('xfDownloading');
      if (failed != null) row['xfFailed'] = failed;
      rethrow;
    }
    if (submit != null) await submit();
  }

  Future<void> _poll(
    Msg m, {
    bool accept = false,
    bool automatic = false,
  }) async {
    if (m.unsent || m['xfInvalid'] == true || m['xfDetached'] == true ||
        _active.containsKey(m.id) || m.status == 'delivered' ||
        (m['xfSaved'] == true && m['xfReceiptPending'] != true)) {
      return;
    }
    final session = _core._delivery;
    final generation = _core.internet.generation;
    bool valid() =>
        !session.closed &&
        identical(_active[m.id], m) &&
        !m.unsent &&
        _core.chatOf(m.chatId)?.type == 'direct' &&
        _core.state.msgs(m.chatId)?.contains(m) == true;
    _active[m.id] = m;
    var committing = false;
    var readingStatus = false;
    var accepting = false;
    try {
      if (!valid()) return;
      if (m['xfSaved'] == true) {
        committing = true;
        await _commitReceived(m, valid);
        return;
      }
      readingStatus = true;
      final f = await _info(m, valid);
      readingStatus = false;
      if (!valid() || m.status == 'delivered') return;
      if (f.status != 'rcvComplete') {
        _failures.remove(m.id);
      }
      _sample(m, f);
      if (f.outgoing) {
        if (m.status != 'xftpSending') return;
        if (f.status == 'sndComplete') {
          m.status = 'xftpSent';
        } else if (f.status == 'sndError' || f.status == 'sndCancelled') {
          m.status = 'xftpFailed';
        } else {
          _schedule(m, 4);
          return;
        }
        await _core.persistMsg(m);
        return;
      }
      // Re-read only an already requested download. Never send /freceive
      // again. If the invitation persists, fall through to manual retry.
      final retry = _invitations.retrySeconds(m, f.status);
      if (retry != null) {
        _schedule(m, retry);
        return;
      }
      if (f.status == 'rcvComplete' && f.path == f.name) {
        final args = _args(m);
        final ok = await documentChannel.invokeMethod<bool>('xftpCheck', args);
        if (!valid()) return;
        if (ok == false) {
          // The SDK already considers this item complete. Re-accepting it
          // cannot restore its contents. Keep the chat entry, not bad bytes.
          m.remove('xfDownloading');
          m['xfFailed'] = true;
          m['xfInvalid'] = true;
          m['attachmentMissing'] = true;
          _cancelCheck(m.id);
          _parked.remove(m.id);
          _failures.remove(m.id);
          await _core.persistMsg(m);
          if (valid()) {
            try {
              await File(args['path'] as String).delete();
            } on FileSystemException {
              // Also retry cleanup when the message is deleted.
            }
          }
          return;
        }
        if (ok != true) throw const SxException('xftpError');
        committing = true;
        await _commitReceived(m, valid);
        return;
      }
      if (f.status == 'rcvInvitation' && accept && m['xfDownloading'] != true) {
        if (await File(_path(_id(m))).exists()) {
          throw const SxException('xftpError');
        }
        if (!valid() || !available(m.chatId)) return;
        if (automatic && !_core._autoAccept(m.chatId)) return;
        final space = await documentChannel.invokeMethod<bool>(
          'xftpCapacity', {'size': m.att!.size},
        );
        if (!valid() || !available(m.chatId)) return;
        if (automatic && !_core._autoAccept(m.chatId)) return;
        if (space != true) throw const SxException('xftpError');
        final engine = _engine!;
        await trackDownload(m, persist: () => _core.persistMsg(m), submit: () async {
          if (!valid()) return;
          if (!identical(_engine, engine) || !available(m.chatId) ||
              !_mobile._routes(m.chatId).contains(m['xfLane']) ||
              (automatic && !_core._autoAccept(m.chatId))) {
            throw const SxException('xftpOffline');
          }
          accepting = true;
          await engine.receiveFile(f);
        });
      } else if (const {'rcvAccepted', 'rcvTransfer'}.contains(f.status)) {
        await trackDownload(m, persist: () => _core.persistMsg(m));
      } else {
        throw const SxException('xftpError');
      }
      if (valid()) _schedule(m, 3);
    } catch (error) {
      if (!valid() || m.status == 'delivered') return;
      if (_rates.remove(m.id) != null) _core.state.touch();
      if (committing) {
        if (accept) rethrow;
        return;
      }
      // Only poll an existing authorized transfer. Never re-submit the
      // source, auto-accept a new invitation, or retry failed verification.
      final polling = m['xfDownloading'] == true || m.status == 'xftpSending';
      final temporary = error is TimeoutException ||
          error is SocketException ||
          (error is SxException && const {
            'xftpOffline', 'xftpPendingInfo', 'sxRequestFailed', 'sxTimeout',
          }.contains(error.code));
      if (accepting && temporary) {
        // A missing reply does not imply the SDK rejected the command.
        // Query this exact item, without submitting another acceptance.
        _schedule(m);
        return;
      }
      if (valid() && readingStatus && polling && temporary && !accept) {
        // The restored-route callback may already have run while the old
        // request was waiting. Its timeout must not delay the new route.
        if (generation != _core.internet.generation && available(m.chatId)) {
          _failures.remove(m.id);
          _schedule(m);
          return;
        }
        final attempts = min(7, (_failures[m.id] ?? 0) + 1);
        _failures[m.id] = attempts;
        if (attempts == 7) {
          // A lost status response says nothing about delivery. Check the
          // existing transfer at low frequency until the route returns.
          _schedule(m, 120 + Random.secure().nextInt(11));
          return;
        }
        _schedule(m, min(60, 2 << (attempts - 1)) + Random.secure().nextInt(3));
        return;
      }
      if (valid() && !available(m.chatId) && !accept && readingStatus) {
        _schedule(m, 20);
      } else if (valid() && m['xfDownloading'] == true) {
        m.remove('xfDownloading');
        m['xfFailed'] = true;
        await _core.persistMsg(m);
      } else if (valid() && m.status == 'xftpSending') {
        final attempts = (_failures[m.id] ?? 0) + 1;
        if (attempts >= 5) {
          _failures.remove(m.id);
          m.status = 'xftpUnknown';
          await _core.persistMsg(m);
        } else {
          _failures[m.id] = attempts;
          _schedule(m, 10 * attempts);
        }
      }
      if (accept) rethrow;
    } finally {
      // A late response from a closed profile must leave a resumed
      // transfer with the same message ID alone.
      if (identical(_active[m.id], m)) _active.remove(m.id);
    }
  }

  Future<bool> open(Msg m) async {
    if (m.unsent || m['xfInvalid'] == true) return false;
    if (m['localFile'] is String && m['localKey'] is String) {
      return await documentChannel.invokeMethod<bool>('xftpSave', {
            'localId': m['localFile'],
            'key': unb64(m['localKey'] as String),
            'name': documentName(m.att!['name']),
            'size': m.att!.size,
          }) ??
          false;
    }
    if (m['deliveryRoute'] != 'xftp' ||
        (m['xfDetached'] == true && m['xfSaved'] != true)) {
      return false;
    }
    if (m.from != 'me' && m['xfSaved'] != true) {
      if (m['xfDownloading'] == true) {
        // Tapping an existing transfer must not submit another acceptance
        // or mark it failed while offline. Preserve its scheduled check.
        _resume([m]);
        return false;
      }
      await _poll(m, accept: true);
      return false;
    }
    if (m.status == 'xftpUnknown') {
      _failures.remove(m.id);
      m.status = 'xftpSending';
      _schedule(m);
      return false;
    }
    if (_engine == null) await _mobile._engine();
    return await documentChannel.invokeMethod<bool>('xftpSave', _args(m)) ??
        false;
  }

  Future<void> _delivered(String peer, String id) async {
    final session = _core._delivery;
    if (!xftpId.hasMatch(id) || !_mobile._known(peer)) return;
    Msg? live() => _core.state.msgs(peer)?.where((m) => m.id == id).firstOrNull;
    var m = live();
    if (m == null) {
      final row = await _core.db.get('messages', id);
      if (row is! Map || row['chatId'] != peer || row['id'] != id) return;
      m = live() ?? Msg(_core.state.map(Map<String, Object?>.from(row)));
    }
    if (session.closed ||
        m.unsent ||
        m.from != 'me' ||
        m.chatId != peer ||
        m['deliveryRoute'] != 'xftp' ||
        m.status == 'delivered') {
      return;
    }
    _rates.remove(m.id);
    _parked.remove(m.id);
    _cancelCheck(m.id);
    _failures.remove(m.id);
    m.remove('xfIntent');
    m.status = 'delivered';
    m.delivered = 1;
    m.undelivered = [];
    await _core.persistMsg(m);
  }

  Future<void> _remove(Map row) async {
    if (row['localFile'] is String) {
      await documentChannel.invokeMethod<void>('deletePrivate', {
        'localId': row['localFile'],
      });
      return;
    }
    if (row['deliveryRoute'] != 'xftp') return;
    final id = row['id'] as String;
    _active.remove(id);
    _rates.remove(id);
    _parked.remove(id);
    _cancelCheck(id);
    _failures.remove(id);
    if (row['xfDetached'] == true && row['xfSaved'] != true) return;
    if (row['from'] != 'me' &&
        row['xfSaved'] != true &&
        row['xfInvalid'] != true &&
        row['xfDownloading'] != true) {
      return;
    }
    if (_engine == null) {
      try {
        await _mobile._engine();
      } catch (_) {
        return;
      }
    }
    if (row['xfFile'] is int &&
        (row['xfDownloading'] == true || const {'xftpSending', 'xftpUnknown'}.contains(row['status']))) {
      fire(_engine!.cancelFile(row['xfFile'] as int));
    }
    try {
      await File(_path(id.split('.').last)).delete();
    } catch (_) {}
  }

  void _close() {
    _wake?.cancel();
    _wake = null;
    _preparing.clear();
    _parked.clear();
    _active.clear();
    _rates.clear();
    _timers.clear();
    _failures.clear();
  }
}
