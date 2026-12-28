part of 'messenger_core.dart';

final _jsSpace = RegExp(r'[\s   -     　﻿]+');
final _digits60 = RegExp(r'^\d{60}$');

mixin _Contacts on _Base {
  Iterable<Contact> get _allContacts => [
    for (final v in state.contacts.values) Contact(v as ObsMap),
  ];

  @override
  Future<void> onSealed(Uint8List payload, {bool durable = false}) async {
    final bridge = mesh;
    if (bridge is MeshBridge && Platform.isAndroid) {
      Map<String, Object?> rec;
      try {
        rec = await bridge.openLocalInbox(payload, fromLora);
      } catch (e) {
        if (durable &&
            !(e is MeshError &&
                const {'bad_message', 'no_session'}.contains(e.code))) {
          rethrow;
        }
        return onOpenFailed(e);
      }
      try {
        await handleOpened(rec);
      } catch (_) {
        // The sealed copy has its own durable retry chain. Never open
        // the same Signal packet again just because history is busy.
        if (!durable || rec['inboxReceipt'] is! String) rethrow;
      }
      return;
    }
    Opened r;
    try {
      r = await mesh.signalOpen(payload);
    } catch (e) {
      return onOpenFailed(e);
    }
    await _commitOpened({'fromLora': fromLora}, r, 0);
  }

  @override
  Future<void> handleOpened(Map<String, Object?> rec) async {
    Opened r;
    try {
      r = (
        tag: '${rec['tag']}',
        ik: unb64(rec['ik'] as String),
        plaintext: unb64(rec['plaintext'] as String),
      );
    } catch (_) {
      return;
    }
    await _commitOpened(rec, r, 0);
  }

  Future<void> _commitOpened(
    Map<String, Object?> rec,
    Opened r,
    int attempt, {
    bool committed = false,
  }) async {
    final session = _delivery;
    final token = rec['inboxReceipt'];
    final bridge = mesh;
    final leased =
        token is String && token.isNotEmpty && bridge is InboxReceipts;
    final previous = fromLora;
    try {
      fromLora = previous || rec['fromLora'] == true;
      if (!committed) {
        // Only the locally sealed envelope supplies this timestamp.
        final stamp = rec['localArrivalMs'];
        await processOpened(
          r,
          truthy(rec['notified']),
          localArrival: stamp is int && stamp > 0 && stamp <= now()
              ? stamp
              : null,
        );
        committed = true;
      }
      if (leased) {
        await (bridge as InboxReceipts).confirmInbox(token);
        _inboxRetries.remove(token)?.cancel();
        _pausedInbox.remove(token);
      }
    } catch (_) {
      bool current() => !session.closed && identical(session, _delivery);
      if (!current()) rethrow;
      if (!leased) {
        // Never replay transient call offers or other live control frames.
        Object? data;
        try {
          data = jsonDecode(unutf8(r.plaintext));
        } on FormatException {
          rethrow;
        }
        if (data is! Map ||
            !const {
              'msg',
              'att',
              'savedV1',
              'readV1',
              'savedCheckV1',
              'smpLocalCheck',
              'smpLocalSaved',
              'smpLocalNeeded',
            }.contains(data['t'])) {
          rethrow;
        }
      }
      final key = leased
          ? token
          : 'live:${r.tag}:${c.sha256.convert(r.plaintext)}';
      Future<void> retry(int next) async {
        if (current()) await _commitOpened(rec, r, next, committed: committed);
      }

      if (attempt < 8) {
        _inboxRetries.putIfAbsent(
          key,
          () => Timer(Duration(seconds: 1 << attempt), () {
            _inboxRetries.remove(key);
            enqueue(() => retry(attempt + 1));
          }),
        );
      } else if (leased && bridge is MeshBridge && Platform.isAndroid) {
        // Keep only the sealed copy. Native retry or reattach can lease it.
        await bridge.releaseInbox(token);
      } else {
        _pausedInbox[key] = () => retry(0);
      }
      rethrow;
    } finally {
      fromLora = previous;
    }
  }

  @override
  Future<void> processOpened(
    Opened r,
    bool silent, {
    int? localArrival,
    SealedLink? reply,
  }) async {
    silentNow = silent;
    try {
      await processOpenedInner(r, localArrival: localArrival, reply: reply);
    } finally {
      silentNow = false;
    }
  }

  @override
  Future<void> processOpenedInner(
    Opened r, {
    int? localArrival,
    SealedLink? reply,
  }) async {
    final ids = deriveIds(r.ik);
    final f = ids.ripploId;
    if (hex(ids.tag) != r.tag || f == me.id) return;
    final pinned = contactOf(f)?.ik;
    if (pinned != null && !equal(unb64(pinned), r.ik)) return;
    final msg = jsonDecode(unutf8(r.plaintext));
    final m = msg is Map ? Map<String, Object?>.from(msg) : null;
    if (m?['t'] == 'gc1') {
      if (!fromLora && pinned == b64(r.ik)) groupCalls.signal(f, m!);
      return;
    }
    if (m?['t'] == 'pqUpgrade1') {
      if (!fromLora && pinned != null) _upgradeInput(f, m!);
      return;
    }
    if (m?['t'] == 'readV1') {
      if (!fromLora && !state.settings.maximum && contactOf(f)?.ik == b64(r.ik)) {
        await _acceptReads(f, m!['ids']);
      }
      return;
    }
    if (m?['t'] == 'smpLocalCheck' ||
        m?['t'] == 'smpLocalSaved' ||
        m?['t'] == 'smpLocalNeeded') {
      final mid = m!['id'];
      if (fromLora ||
          internet.radioOnly ||
          !_msgWireId(mid) ||
          contactOf(f)?.ik != b64(r.ik) ||
          !mobile._known(f)) {
        return;
      }
      if (m['t'] == 'smpLocalCheck') {
        fire(mobile._localReceipt(f, mid as String, check: false));
      } else if (m['t'] == 'smpLocalNeeded') {
        fire(mobile._sendMissingLocal(f, mid as String));
      } else {
        await mobile._acceptLocalReceipt(f, mid as String);
      }
      return;
    }
    if (m?['t'] == 'autoRoutes1') {
      if (!fromLora && pinned == b64(r.ik) && mobile._pairLocally(f)) {
        mobile._receiveAuto(f, m!);
      }
      return;
    }
    if (m?['t'] == 'smpRoute') {
      final peer = contactOf(f);
      if (!fromLora && !state.settings.maximum && mobile.enabled &&
          peer?.ik == b64(r.ik)) {
        fire(mobile._pair(f, m!));
      }
      return;
    }
    if (m?['t'] == 'fileOffer' || m?['t'] == 'fileStop') {
      if (mesh.isNative &&
          Platform.isAndroid &&
          !fromLora &&
          contactOf(f)?.ik == b64(r.ik)) {
        documents.receive(f, m!);
      }
      return;
    }
    if (m?['t'] == 'locationAckV1') {
      final token = m!['receipt'];
      if (!fromLora && token is String && pinned == b64(r.ik)) {
        _positionAcks.remove((f, b64(r.ik), token))?.complete();
      }
      return;
    }
    if (m?['t'] == 'locationV1') {
      if (!fromLora && pinned == b64(r.ik)) {
        await _positionInput(f, m!, local: true, reply: reply);
      }
      return;
    }
    if (m?['t'] == 'typing') {
      final peer = contactOf(f);
      if (peer != null && !truthy(peer.request)) onTyping(peer, m!);
      return;
    }
    final kind = m?['t'];
    final previous = contactOf(f);
    if (kind == 'savedCheckV1') {
      final mid = m!['id'];
      if (fromLora ||
          internet.radioOnly ||
          previous == null ||
          !consented(previous) ||
          previous.conflict ||
          previous.ik != b64(r.ik) ||
          !_msgWireId(mid) ||
          _localLink(f) == null) {
        return;
      }
      if (await _hasSavedText(f, mid as String) &&
          identical(contactOf(f), previous) &&
          _localLink(f) != null) {
        fire(_confirmSaved(previous, 'm/$mid'));
      }
      return;
    }
    if (kind == 'savedV1') {
      if (previous != null &&
          !previous.conflict &&
          previous.request == null &&
          previous.ik == b64(r.ik)) {
        await _resolveSaved(
          f,
          m!['key'],
          receiptVia: reply is RelayPeer ? reply.provider : null,
        );
      }
      return;
    }
    // Control traffic cannot resurrect a deleted contact or grant consent.
    if (kind == 'accept' || kind == 'decline') {
      if (previous?.request != 'out') return;
      if (m!.containsKey('inviteId') &&
          m['inviteId'] != previous!['inviteId']) {
        return;
      }
      if (kind == 'decline') {
        await deleteContact(f);
        return;
      }
    }
    if (kind == 'profile' &&
        previous == null &&
        !tokenPending.contains(m?['tk'])) {
      return;
    }
    if (previous?.request == 'out' && kind != 'invite' && kind != 'accept') {
      return;
    }
    if (previous == null) {
      final asking = m?['t'] == 'invite';
      if (asking && state.settings.hidden) return;
      final known = knownName(f);
      await addContact(
        id: f,
        name: truthy(known) ? known! : 'Messenger ${cut(f, 0, 4)}',
        ik: b64(r.ik),
        card: null,
        addedVia: 'incoming',
        request: asking ? 'in' : null,
      );
    }
    final c = contactOf(f);
    if (c == null || (previous != null && !identical(previous, c))) return;
    if (m?['savedV1'] == true && c['savedV1'] != true) {
      c['savedV1'] = true;
      await persistContact(c);
    }
    final incomingId = m?['inviteId'];
    if (kind == 'invite' && incomingId is String && _msgWireId(incomingId)) {
      c['replyInviteId'] = incomingId;
      await persistContact(c);
    }
    if (fromLora) c['loraAt'] = now();
    final fresh = c.request == 'in' && !truthy(c['notified']);
    if (truthy(c.cardSent) && !c.cardAck) {
      c.cardAck = true;
      c.token = null;
      fire(persistContact(c));
    }
    final tk = m?['tk'];
    if (tk is String && tokenRe.hasMatch(tk)) await redeem(f, tk);
    final av = m?['av'];
    if (av is String && validAvatar(av) && (c.avatar ?? '') != av) {
      c.avatar = av;
      await persistContact(c);
    }
    final mc = m?['c'];
    final native = _signalKeys;
    if (native != null &&
        m?['kr'] is int &&
        m?['kr'] == c['keySent'] &&
        c['keyAck'] != m?['kr']) {
      c['keyAck'] = m!['kr'];
      fire(persistContact(c));
    }
    if (mc is String && mc.length <= 2600 && mc != c.card) {
      try {
        final v = checkCard(unb64(mc));
        if (v.id == f && c.ik == b64(v.ik)) {
          if (!truthy(c.card)) {
            if (native == null || await native.signalValidate(v.bundle)) {
              if (!identical(contactOf(f), c)) return;
              await learnCard(v, 'incoming');
            }
          } else if (native != null && !fromLora) {
            final old = checkCard(unb64(c.card!));
            final revision = ByteData.sublistView(v.bundle).getUint32(38);
            if (revision > ByteData.sublistView(old.bundle).getUint32(38) &&
                await native.signalValidate(v.bundle) &&
                identical(contactOf(f), c)) {
              c.card = mc;
              c['keyStored'] = revision;
              await persistContact(c);
            }
          }
        }
      } catch (_) {
        // A bad optional card must not replace the pinned key or hide the text.
      }
    }
    if (!identical(contactOf(f), c)) return;
    if (mc is String && truthy(c.card) && c.cardAck && !truthy(c.request)) {
      c.avSent = null;
      c.nameSent = null;
      c.vfSent = null;
      tellVerified(c);
    }
    final vf = m?['vf'];
    if (vf is String &&
        const ['nearby', 'qr', 'manual'].contains(vf) &&
        c.peerVerified?['level'] != vf) {
      c.peerVerified = {'level': vf, 'at': now()};
      await persistContact(c);
    }
    final nmRaw = m?['nm'];
    final nm = nmRaw is String ? cleanName(nmRaw) : '';
    if (nm.isNotEmpty && nm != c.name) {
      c.name = nm;
      if (!truthy(c.request)) ensureChat(c.id, 'direct', nm);
      markConflicts(nm, c.id);
      await persistContact(c);
    }
    if (c.request == 'in') {
      if (m?['t'] != 'invite') return;
      if (fresh) {
        c['notified'] = true;
        await persistContact(c);
        if (!silentNow) {
          notifier((
            title: t('inviteNotifyTitle'),
            body: t('inviteNotifyBody', {'name': c.name}),
            chatId: null,
          ));
        }
      }
      return;
    }
    if (!identical(contactOf(f), c)) return;
    if (c.request == 'out') {
      if (kind != 'accept' && kind != 'invite') return;
      if (kind == 'invite') c['acceptUntil'] = now() + 600000;
      await becomeContact(c, 'people');
    }
    if (kind == 'invite' && consented(c)) {
      // The other side may have lost the first acceptance.
      c['acceptUntil'] = now() + 600000;
      await persistContact(c);
      _resumeAcceptance(c);
      return;
    }
    if (kind == 'accept') return;
    await onAppMessage(f, msg, localArrival: localArrival);
    if (m?['savedV1'] == true &&
        identical(contactOf(f), c) &&
        c.request == null) {
      final mid = m!['id'];
      final g = m['g'];
      if (kind == 'msg' &&
          mid is String &&
          _msgWireId(mid) &&
          routeChat(f, m) != null &&
          await _hasSavedText(f, mid)) {
        final saved = await db.get('messages', '$f.$mid');
        if (saved is! Map ||
            saved['chatId'] != routeChat(f, m) ||
            saved['text'] != m['text'] ||
            saved['reaction'] != m['reaction']) {
          return;
        }
        fire(_confirmSaved(c, 'm/$mid', reply: reply));
      } else if (kind == 'group' &&
          g is String &&
          chatOf(g)?['owner'] == f &&
          (await db.get('chats', g) as Map?)?['owner'] == f) {
        fire(_confirmSaved(c, 'g/$g', reply: reply));
      }
    }
    if (!fromLora &&
        pinned != null &&
        m?['t'] == 'msg' &&
        m?['pq1'] == true &&
        _msgWireId(m?['id']) &&
        m?['text'] is String &&
        routeChat(f, m!) != null) {
      fire(_upgrade(c, 'hint', Uint8List(0)));
    }
  }

  @override
  Future<void> onOpenFailed(Object e) async {
    if (e is! MeshError) return;
    final data = e.data;
    final raw = data is Map ? data['tag'] : null;
    final tag = raw is String ? raw : null;
    if (!const ['bad_message', 'no_session'].contains(e.code) || !truthy(tag)) {
      return;
    }
    Contact? c;
    for (final x in _allContacts) {
      if (hex(tagOf(x)) == tag) {
        c = x;
        break;
      }
    }
    if (c == null || !(await resetSession(c))) return;
    final text = t('undecryptable', {'name': c.name});
    final m = addMsg({
      'id': hex(random(16)),
      'chatId': c.id,
      'from': 'system',
      'ts': now(),
      'status': 'received',
      'text': text,
    });
    touchChat(c.id, text, m.ts);
  }

  @override
  Future<Contact> addContact({
    required String id,
    required String name,
    required String ik,
    required String? card,
    required String addedVia,
    String? request,
    String? token,
  }) async {
    _delivery.declines.remove(id)?.cancel();
    state.contacts[id] = {
      'id': id,
      'name': name,
      'ik': ik,
      'card': card,
      'verification': 'none',
      'verifiedAt': 0,
      'verifyState': 'idle',
      'addedVia': addedVia,
      'addedAt': now(),
      'conflict': false,
      if (truthy(request)) 'request': request,
      if (truthy(token)) 'token': token,
    };
    final c = contactOf(id)!;
    markConflicts(name, id);
    if (!truthy(request)) ensureChat(id, 'direct', name);
    await persistContact(c);
    if (!truthy(request)) fire(verifyNearby(id));
    return c;
  }

  @override
  Future<Contact> learnCard(ParsedCard v, String via, [String? token]) async {
    final c = contactOf(v.id);
    final card = b64(v.card), ik = b64(v.ik);
    if (c == null) {
      try {
        await mesh.signalAddContact(v.bundle);
      } catch (_) {
        throw RipploError('bad_link', 'invalid prekey bundle');
      }
      return addContact(
        id: v.id,
        name: v.name,
        ik: ik,
        card: card,
        addedVia: via,
        token: token,
      );
    }
    if (truthy(token) && !c.cardAck && !truthy(c.token)) {
      c.token = token;
      await persistContact(c);
    }
    if (!truthy(c.card) && c.ik == ik) {
      c.card = card;
      c.name = v.name;
      if (!truthy(c.request)) ensureChat(c.id, 'direct', c.name);
      markConflicts(c.name, c.id);
      await persistContact(c);
    }
    return c;
  }

  @override
  void markConflicts(String name, String id) {
    final key = jsLowerCase(name);
    final same = _allContacts
        .where((c) => c.id != id && jsLowerCase(c.name) == key)
        .toList();
    if (same.isEmpty) return;
    final self = contactOf(id);
    for (final c in [...same, ?self]) {
      // Only a local QR check can resolve display-name ambiguity.
      // Never reclassify a failed proof or a legacy unknown conflict.
      if (c.conflict ||
          (c.ik != null &&
              c['checkedName'] == key &&
              c['checkedIdentity'] == c.ik)) {
        continue;
      }
      c['nameConflict'] = true;
      c.conflict = true;
      fire(persistContact(c));
    }
  }

  @override
  Future<Contact?> addCard(Uint8List raw, String via, [String? token]) async {
    final v = checkCard(raw);
    if (v.id == me.id) throw RipploError('self');
    final isNew = contactOf(v.id) == null;
    final c = await learnCard(v, via, token);
    if (!isNew) {
      if (c.request == 'in') await acceptRequest(c.id);
      return c;
    }
    for (final p in state.people) {
      if (p.id == v.id) {
        p.isContact = true;
        break;
      }
    }
    if (const ['link', 'qr', 'people'].contains(via)) fire(verifyNearby(v.id));
    if (via == 'qr') {
      await setVerified(c.id, 'qr');
    } else if (via == 'link') {
      tellVerified(c);
    }
    return c;
  }

  @override
  Future<Contact?> addContactFromLink(
    String text, [
    String via = 'link',
  ]) async {
    final remote = parseRemoteInvite(text);
    if (remote != null) {
      final existing = contactOf(remote.id);
      final recover = existing?.identityVerified == true &&
          existing?.ik == b64(remote.ik) && mobile._missingRoute.contains(remote.id);
      return mobile._joinInvite(remote, repair: recover);
    }
    final v = parseLink(text);
    if (v.id == me.id) throw RipploError('self');
    return addCard(v.card, via, v.token);
  }

  @override
  Future<void> becomeContact(Contact c, String via) async {
    if (!identical(contactOf(c.id), c)) return;
    _delivery.expiry.remove(c.id)?.cancel();
    _inviteJobs.remove(c.id);
    c.remove('inviteId');
    c.inviteFailed = false;
    c.request = null;
    c['addedVia'] = via;
    ensureChat(c.id, 'direct', c.name);
    await persistContact(c);
    if (!identical(contactOf(c.id), c)) return;
    for (final p in state.people) {
      if (p.id == c.id) {
        p.isContact = true;
        break;
      }
    }
    // Finish the incoming packet before starting the optional native proof.
    later(100, () {
      if (!_delivery.closed && identical(contactOf(c.id), c)) {
        fire(verifyNearby(c.id));
      }
    });
  }

  @override
  Future<Contact?> invite(Person person) async {
    final v = checkCard(unb64(person.card));
    if (v.id == me.id) throw RipploError('self');
    var c = contactOf(v.id);
    if (c?.request == 'in') return acceptRequest(c!.id);
    if (c != null && c.request != 'out') return c;
    if (c == null) {
      try {
        await mesh.signalAddContact(v.bundle);
      } catch (_) {
        throw RipploError('bad_link', 'invalid prekey bundle');
      }
      final concurrent = contactOf(v.id);
      if (concurrent != null) {
        if (concurrent.request == 'in') return acceptRequest(v.id);
        return concurrent;
      }
      c = await addContact(
        id: v.id,
        name: v.name,
        ik: b64(v.ik),
        card: b64(v.card),
        addedVia: 'people',
        request: 'out',
      );
    }
    final target = c;
    if (!identical(contactOf(c.id), c) || c.request != 'out') return null;
    final job = Object();
    _inviteJobs[c.id] = job;
    bool active() =>
        identical(_inviteJobs[target.id], job) &&
        identical(contactOf(target.id), target) &&
        target.request == 'out';
    target.inviteFailed = false;
    target['invitedAt'] = now();
    _expireInvite(target);
    target['inviteId'] ??= hex(random(16));
    await persistContact(target);
    fire(() async {
      try {
        if (!active()) return;
        final packet = await buildPacket(target, {
          't': 'invite',
          'inviteId': target['inviteId'],
        });
        if (!active() || (await transmit(packet)).ok) return;
      } catch (e) {
        diagLog('invitation send failed ${e.runtimeType}');
      }
      if (!active()) return;
      target.inviteFailed = true;
      await persistContact(target);
    }());
    return target;
  }

  @override
  void _resumeAcceptance(Contact c) {
    final id = c.id;
    final session = _delivery;
    bool current() =>
        !session.closed &&
        identical(session, _delivery) &&
        identical(contactOf(id), c) &&
        c.request == null &&
        c['acceptUntil'] is int;
    if (!current() || !_acceptSending.add(id)) return;
    _acceptTimers.remove(id)?.cancel();
    fire(() async {
      final reply = c['replyInviteId'];
      var delivered = false;
      try {
        if ((c['acceptUntil'] as int) > now()) {
          final packet = await buildPacket(c, {
            't': 'accept',
            if (reply is String) 'inviteId': reply,
          });
          if (current()) delivered = (await transmit(packet)).ok;
        }
      } catch (e) {
        diagLog('invitation response failed ${e.runtimeType}');
      } finally {
        _acceptSending.remove(id);
      }
      if (!current()) return;
      if ((delivered && reply == c['replyInviteId']) ||
          (c['acceptUntil'] as int) <= now()) {
        c.remove('acceptUntil');
        c.remove('replyInviteId');
        await persistContact(c);
      } else {
        _acceptTimers[id] = Timer(const Duration(seconds: 5), () {
          _acceptTimers.remove(id);
          _resumeAcceptance(c);
        });
      }
    }());
  }

  @override
  Future<Contact?> acceptRequest(String id) async {
    final c = contactOf(id);
    if (c == null || c.request != 'in') return null;
    c['acceptUntil'] = now() + 600000;
    await becomeContact(c, 'people');
    _resumeAcceptance(c);
    return c;
  }

  @override
  Future<void> declineRequest(String id) async {
    final c = contactOf(id);
    if (c == null || c.request != 'in') return;
    final pkt = await buildPacket(c, {
      't': 'decline',
      if (c['replyInviteId'] is String) 'inviteId': c['replyInviteId'],
    }, true);
    if (!identical(contactOf(id), c) || c.request != 'in') return;
    await deleteContact(id);
    fire(() async {
      final session = _delivery;
      if (!(await transmit(pkt)).ok && !session.closed) {
        _retryDecline(id, pkt, 20);
      }
    }());
  }

  @override
  Future<void> onApp(Packet p, String from) async {
    if (p.payload.isNotEmpty && p.payload.first == _groupTag) {
      return groupCalls.media(from, p.payload);
    }
    if (isFrame(p.payload)) return calls.onMedia(p.payload, from);
    if (p.payload.isNotEmpty && p.payload[0] == typingTag) {
      final inner = Uint8List.sublistView(p.payload, 1);
      enqueue(() => onSealed(inner));
      return;
    }
    final Object? raw;
    try {
      raw = jsonDecode(unutf8(p.payload));
    } catch (_) {
      diagLog('app bad payload ${cut(from, 0, 8)} ${p.payload.length}B');
      return;
    }
    final nb = state.neighbors.where((n) => n.node == from).firstOrNull;
    if (raw is! Map) return;
    final msg = Map<String, Object?>.from(raw);
    final t = msg['t'];
    final kind = switch (t) {
      'hello' || 'bye' || 'bridge' || 'challenge' || 'proof' => t,
      _ => 'other',
    };
    diagLog(
      'app in ${cut(from, 0, 8)} $kind${nb == null ? ' (no neighbor)' : ''}',
    );
    if (t == 'bridge') {
      bridges.add(from);
      if (nb != null) nb['bridge'] = true;
      return;
    }
    if (t == 'hello') {
      ParsedCard v;
      try {
        v = checkCard(unb64(msg['card'] as String));
      } catch (_) {
        diagLog('hello rejected ${cut(from, 0, 8)}');
        if (nb != null) nb['unsupported'] = true;
        return;
      }
      diagLog(
        'hello in ${cut(from, 0, 8)}${nb != null ? '' : ' (no neighbor)'}',
      );
      if (nb != null) nb['unsupported'] = false;
      if (v.id == me.id) return;
      final card = <String, Object?>{
        'id': v.id,
        'name': v.name,
        'ik': b64(v.ik),
        'card': b64(v.card),
      };
      if (helloCards.length >= maxHellos && !helloCards.containsKey(from)) {
        helloCards.remove(helloCards.keys.first);
      }
      helloCards[from] = card;
      byed.remove(from);
      if (nb != null) nb['card'] = card;
      markConflicts(v.name, v.id);
      if (contactOf(v.id) != null) await learnCard(v, 'link');
      final known = contactOf(v.id);
      if (known != null && known['node'] != from) {
        known['node'] = from;
        fire(persistContact(known));
      }
      if (known != null && !truthy(known.request)) resendFor(known.id);
      if (known != null &&
          !truthy(known.request) &&
          known.verification == 'none' &&
          known.verifyState != 'checking' &&
          now() - ((known['verifyTried'] as num?) ?? 0) > 30000) {
        known['verifyTried'] = now();
        fire(verifyNearby(v.id));
      }
      if (truthy(msg['r']) ||
          (state.settings.hidden && !greeted.contains(from))) {
        sendHello(from, false);
      }
    } else if (nb == null) {
      return;
    } else if (t == 'bye') {
      diagLog('bye in ${cut(from, 0, 8)}');
      byed.add(from);
      helloCards.remove(from);
      greeted.remove(from);
      final nc = nb['card'];
      final known = nc is Map ? contactOf(nc['id'] as String?) : null;
      if (known == null || truthy(known.request)) nb.remove('card');
    } else if (t == 'challenge') {
      final n = unb64(msg['n'] as String);
      final nc = nb['card'];
      final fromId = msg['from'];
      Uint8List? ik;
      if (nc is Map && nc['id'] == fromId) {
        ik = unb64(nc['ik'] as String);
      } else {
        final cc = fromId is String ? contactOf(fromId) : null;
        if (cc != null) ik = unb64(cc.ik!);
      }
      if (n.length != 32 || ik == null || deriveIds(ik).ripploId != fromId) {
        return;
      }
      final mac = await mesh.signalProof(ik, n, deriveIds(ik).tag, me.tag);
      await mesh.sendApp(
        from,
        utf8(jsonEncode({'t': 'proof', 'n': msg['n'], 'mac': b64(mac)})),
      );
    } else if (t == 'proof') {
      final w = proofs['${msg['n']}'];
      if (w == null || w.node != from) return;
      proofs.remove('${msg['n']}');
      w.resolve(unb64('${msg['mac']}'));
    }
  }

  @override
  Future<String> proveOnce(Contact c, String node) async {
    final n = random(32);
    final key = b64(n);
    final answer = Completer<Uint8List?>();
    final timer = Timer(Duration(milliseconds: tm('proof')), () {
      proofs.remove(key);
      if (!answer.isCompleted) answer.complete(null);
    });
    proofs[key] = (
      node: node,
      resolve: (mac) {
        timer.cancel();
        if (!answer.isCompleted) answer.complete(mac);
      },
    );
    try {
      await mesh.sendApp(
        node,
        utf8(jsonEncode({'t': 'challenge', 'n': key, 'from': me.id})),
      );
    } catch (_) {
      return 'timeout';
    }
    final mac = await answer.future;
    if (mac == null) return 'timeout';
    final ik = unb64(c.ik!);
    return equal(mac, await mesh.signalProof(ik, n, me.tag, deriveIds(ik).tag))
        ? 'ok'
        : 'bad';
  }

  Future<bool> _verifyJob(String id) async {
    final c = contactOf(id);
    if (c == null) return false;
    if (c.conflict && c['nameConflict'] != true && c.verifyState == 'failed') {
      c['proofConflict'] = true;
    }
    c.verifyState = 'checking';
    final end = now() + tm('verify');
    var ok = false;
    while (now() < end && !_delivery.closed && identical(contactOf(id), c)) {
      final nb = state.neighbors.where((n) {
        final card = n['card'];
        return card is Map && card['id'] == id;
      }).firstOrNull;
      if (nb != null) {
        final r = await proveOnce(c, nb.node);
        if (r == 'ok') {
          ok = true;
          break;
        }
        if (r == 'bad') {
          c['proofConflict'] = true;
          c.remove('nameConflict');
          c.conflict = true;
          break;
        }
      }
      await sleep(tm('poll'));
    }
    final cur = contactOf(id);
    if (cur == null || !identical(cur, c) || _delivery.closed) return false;
    // Proof of key possession does not resolve a conflicting identity.
    if (cur.conflict && ok) {
      cur.verifyState = 'idle';
      await persistContact(cur);
      return false;
    }
    if (ok) {
      if (cur.verification == 'none' || cur.verification == 'nearby') {
        cur.verification = cur.addedVia == 'qr' ? 'qr' : 'nearby';
      }
      cur.verifiedAt = now();
      cur.verifyState = 'idle';
    } else {
      cur.verifyState = 'failed';
    }
    await persistContact(cur);
    if (ok) tellVerified(cur);
    return ok;
  }

  @override
  Future<bool> verifyNearby(String id) {
    final existing = running[id];
    if (existing != null) return existing;
    late final Future<bool> job;
    job = _verifyJob(id)
        .catchError((Object e) {
          diagLog('nearby proof failed ${e.runtimeType}');
          if (identical(running[id], job)) {
            contactOf(id)?.verifyState = 'failed';
          }
          return false;
        })
        .whenComplete(() {
          if (identical(running[id], job)) running.remove(id);
        });
    running[id] = job;
    return job;
  }

  @override
  Future<bool> setVerified(String id, String level) =>
      _recordVerification(id, level);

  Future<bool> _recordVerification(
    String id,
    String level, {
    bool explicitQr = false,
  }) async {
    final c = contactOf(id);
    if (c == null) return false;
    // Before 141 there was no reason field. Require an explicit match
    // against the stored identity, never an automatic scan or manual tap.
    final legacy =
        explicitQr &&
        c['nameConflict'] == null &&
        c['proofConflict'] == null &&
        c.verification == 'qr' &&
        c.verifyState != 'failed';
    if (c.conflict &&
        (level != 'qr' ||
            c['proofConflict'] == true ||
            (c['nameConflict'] != true && !legacy))) {
      return false;
    }
    if (level == 'qr' && c.conflict) {
      c['checkedName'] = jsLowerCase(c.name);
      c['checkedIdentity'] = c.ik;
      c.remove('nameConflict');
      c.conflict = false;
    }
    c.verification = level;
    c.verifiedAt = now();
    c.verifyState = 'idle';
    await persistContact(c);
    tellVerified(c);
    if (level == 'qr') fire(mobile.sync());
    return true;
  }

  @override
  Future<bool> verifyByQr(String id, Object? scanned) async {
    final c = contactOf(id);
    if (c == null || c.ik == null) return false;
    try {
      if (deriveIds(unb64(c.ik!)).ripploId != id) return false;
    } on FormatException {
      return false;
    }
    final text = '$scanned';
    final digits = text.replaceAll(_jsSpace, '');
    if (_digits60.hasMatch(digits)) {
      return digits == await safetyNumber(id) &&
          identical(contactOf(id), c) &&
          await _recordVerification(id, 'qr', explicitQr: true);
    }
    try {
      final v = parseLink(text);
      return b64(v.ik) == c.ik &&
          await _recordVerification(id, 'qr', explicitQr: true);
    } catch (_) {
      return false;
    }
  }

  @override
  Future<void> markVerified(String id) async {
    await setVerified(id, 'manual');
  }

  @override
  Future<String> safetyNumber(String id) async {
    final c = contactOf(id);
    if (c == null) throw RipploError('no_contact');
    return mesh.signalSafetyNumber(unb64(c.ik!));
  }

  @override
  Future<void> discoverRound({
    required Map<String, Object?> payload,
    required int timeout,
    required int quiet,
  }) {
    final done = Completer<void>();
    final id = newId();
    Timer? timer;
    late final DiscoverRound d;
    void finish() {
      timer?.cancel();
      d.quietTimer?.cancel();
      discover = null;
      if (!done.isCompleted) done.complete();
    }

    d = DiscoverRound(hex(id), quiet, finish);
    timer = Timer(Duration(milliseconds: timeout), finish);
    discover = d;
    mesh
        .send(
          encodePacket(
            type: PacketType.discover,
            id: id,
            payload: utf8(jsonEncode(payload)),
          ),
        )
        .then<void>((r) {
          if (r == 0) finish();
        }, onError: (Object _) => finish());
    return done.future;
  }

  @override
  Future<void> refreshPeople() async {
    if (state.peopleRefreshing) return;
    state.peopleRefreshing = true;
    state.peopleQuery = '';
    searchText = '';
    peopleBase = null;
    state.people = <Object?>[];
    try {
      var lo = 0;
      for (final h in rings) {
        final last = h == rings.last;
        await discoverRound(
          payload: {'t': 'who', if (!last) 'h': h, if (lo != 0) 'lo': lo},
          timeout: last ? tm('discover') : tm('ring'),
          quiet: last ? tm('quiet') : tm('quietRing'),
        );
        if (state.people.length >= maxScan) break;
        lo = h;
      }
    } finally {
      state.peopleRefreshing = false;
      state.peopleRefreshedAt = now();
      fire(db.put('kv', 'peopleRefreshedAt', state.peopleRefreshedAt));
    }
  }

  @override
  Future<void> searchPeople(Object? raw) async {
    final text = cut('${raw ?? ''}'.trim(), 0, 40);
    if (state.peopleRefreshing) return;
    if (text.isEmpty) {
      final base = peopleBase;
      if (base != null) {
        state.people = base;
        peopleBase = null;
      }
      state.peopleQuery = '';
      searchText = '';
      return;
    }
    if (state.peopleQuery.isEmpty) peopleBase = state.people;
    state.peopleQuery = searchText = text;
    state.people = <Object?>[];
    state.peopleRefreshing = true;
    try {
      await discoverRound(
        payload: {'t': 'who', 'q': findKey(text)},
        timeout: tm('discover'),
        quiet: tm('quiet'),
      );
    } finally {
      state.peopleRefreshing = false;
    }
  }

  @override
  void onReply(Packet p) {
    final d = discover;
    if (d == null || hex(p.dest) != d.id) return;
    ParsedCard v;
    try {
      v = checkCard(p.payload);
    } catch (_) {
      return;
    }
    if (v.id == me.id) return;
    if (searchText.isNotEmpty && !matchesQuery(searchText, v.name)) return;
    markConflicts(v.name, v.id);
    Person mk() => Person(
      state.map({
        'id': v.id,
        'name': v.name,
        'card': b64(v.card),
        'hops': p.hops,
        'seenAt': now(),
        'isContact': contactOf(v.id) != null,
      }),
    );
    final person = mk();
    final limit = searchText.isNotEmpty ? maxSearch : maxScan;
    final list = state.people;
    final i = list.indexWhere((x) => x.id == v.id);
    if (i >= 0) {
      if (person.hops < list[i].hops) list[i] = person;
    } else if (list.length < limit) {
      list.add(person);
    } else {
      var far = 0;
      for (var k = 1; k < list.length; k++) {
        if (list[k].hops > list[far].hops) far = k;
      }
      if (person.hops < list[far].hops) list[far] = person;
    }
    list.sort((a, b) => a.hops - b.hops);
    d.bump();
  }

  @override
  void onDiscover(Packet p) {
    if (state.settings.hidden) return;
    final cur = discover;
    if (cur != null && hex(p.id) == cur.id) return;
    Object? q;
    try {
      q = jsonDecode(unutf8(p.payload));
    } catch (_) {
      return;
    }
    if (q is! Map || q['t'] != 'who') return;
    final d = p.hops + 1;
    final h = q['h'], lo = q['lo'];
    if (isFiniteNum(h) && d > (h as num)) return;
    if (isFiniteNum(lo) && d <= (lo as num)) return;
    if (q.containsKey('q') && q['q'] != findHash(normName(me.name))) return;
    fire(
      mesh.send(
        encodePacket(type: PacketType.reply, dest: p.id, payload: me.card),
      ),
    );
  }
}
