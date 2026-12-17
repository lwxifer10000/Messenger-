part of 'messenger_core.dart';

extension _Internet on _Base {
  bool _online(String id) => internet.status(id) == RelayStatus.online;
  bool _canRelay(Msg m) =>
      m.att == null && m.text != null && meshPixels(m.text!) == null;
  bool _reachable(String id) =>
      _direct(id) || _online(id) || mobile.available(id);

  Future<void> _configure(
    String id,
    List<String> addresses, {
    bool restoring = false,
    bool Function()? stillWanted,
    bool callsEnabled = false,
  }) async {
    final current = internet;
    final contact = contactOf(id);
    if (_delivery.closed ||
        contact == null ||
        truthy(contact.request) ||
        contact.ik == null ||
        (mesh.devCrypto && relayDial == null)) {
      throw StateError('unavailable');
    }
    if (addresses.isEmpty) {
      current.remove(id);
      await db.del('relays', id);
      return;
    }
    final endpoints = addresses.map(RelayAddress.parse).toList();
    final names = endpoints.map((e) => e.toString()).toList();
    if ((names.length > 2 && !publicMqttPool(names)) ||
        names.toSet().length != names.length) {
      throw const FormatException('relay list');
    }
    final ik = unb64(contact.ik!);
    final peer = deriveIds(ik);
    if (peer.ripploId != id || id == me.id || !truthy(contact.card)) {
      throw StateError('contact');
    }
    final first = hex(me.tag).compareTo(hex(peer.tag)) < 0;
    // The existing Android service derives a MAC from the identity DH secret.
    // Nearby challenges accept exactly 32 bytes. Keep this context disjoint.
    final seed = await mesh.signalProof(
      ik,
      utf8('Messenger internet routes / MQTT / version 1'),
      first ? me.tag : peer.tag,
      first ? peer.tag : me.tag,
    );
    bool active() =>
        !_delivery.closed &&
        internet == current &&
        (stillWanted?.call() ?? true) &&
        identical(contactOf(id), contact);
    if (seed.length != 32 || !active()) throw StateError('contact');
    if (!restoring) {
      // Preserve the text-only record for earlier versions. A new endpoint
      // needs explicit consent before carrying live audio or video.
      await db.put(
        'relays',
        id,
        callsEnabled ? {'addresses': names, 'calls': true} : names,
      );
    }
    if (!active()) return;
    current.configure(id, endpoints, seed, first: first, calls: callsEnabled);
  }

  Future<void> _loadRelays(bool restored) async {
    for (final id in await db.keysByPrefix('relays', '')) {
      if (restored || contactOf(id) == null) {
        await db.del('relays', id);
        continue;
      }
      try {
        final record = await db.get('relays', id);
        final list = record is Map ? record['addresses'] : record;
        if (list is List) {
          await _configure(
            id,
            list.cast<String>(),
            restoring: true,
            callsEnabled: record is Map && record['calls'] == true,
          );
        }
      } catch (_) {
        // Keep local messaging available if a saved route is unusable.
      }
    }
  }

  // Call control uses the contact's Signal identity and an authenticated
  // relay session. A call must never enter chat storage or the offline outbox.
  Future<bool> _relayCall(
    String id,
    Uint8List payload,
    bool Function() active,
  ) async {
    final contact = contactOf(id);
    final owner = internet;
    bool enabled() =>
        !_delivery.closed &&
        owner == internet &&
        active() &&
        owner.callReady(id) &&
        identical(contact, contactOf(id)) &&
        canCall(contact);
    var accepted = false;
    enqueue(() async {
      if (!enabled() ||
          payload.isEmpty ||
          (!mesh.devCrypto && payload.first != 1)) {
        return;
      }
      final r = await mesh.signalOpen(payload);
      if (!enabled() || !equal(r.ik, unb64(contact!.ik!))) return;
      final sender = deriveIds(r.ik);
      if (sender.ripploId != id || hex(sender.tag) != r.tag) return;
      final body = jsonDecode(unutf8(r.plaintext));
      if (body is! Map<String, dynamic> ||
          body['t'] != 'call' ||
          !const {
            'offer',
            'accept',
            'decline',
            'end',
            'switchMqtt',
          }.contains(body['k']) ||
          body['id'] is! String ||
          unb64(body['id'] as String).length != 8) {
        return;
      }
      final callId = body['id'] as String;
      if (body['k'] == 'switchMqtt') {
        final ts = body['ts'];
        accepted =
            ts is int &&
            (now() - ts).abs() <= 45000 &&
            rtc._moveToMqtt(id, callId);
        return;
      }
      if (rtc.owns(id) &&
          !(body['k'] == 'end' && rtc._canEndMqtt(id, callId))) {
        return;
      }
      if (body['k'] == 'offer') {
        final ts = body['ts'];
        if (ts is! int ||
            (now() - ts).abs() > 45000 ||
            body['key'] is! String ||
            unb64(body['key'] as String).length != 32) {
          return;
        }
      }
      // Do not block subsequent audio on microphone permission or startup.
      fire(calls.onSignal(id, body, viaRelay: true));
      accepted = true;
    });
    await queue;
    return accepted;
  }

  Future<void> _relayMedia(
    String id,
    Uint8List packet,
    bool Function() active,
  ) async {
    if (_delivery.closed ||
        !active() ||
        !canCall(contactOf(id)) ||
        !internet.callReady(id)) {
      return;
    }
    await calls.onMedia(
      packet,
      null,
      relayPeer: id,
      active: active,
      onAudio: () => rtc._mqttAudio(id),
    );
  }

  Future<bool> _relayInput(
    String id,
    Uint8List payload,
    bool Function() active, {
    bool smp = false,
    int? lane,
  }) async {
    bool accepted = false;
    final session = _delivery;
    bool enabled() =>
        !session.closed &&
        active() &&
        contactOf(id) != null &&
        !truthy(contactOf(id)?.request);
    enqueue(() async {
      if (!enabled() ||
          payload.isEmpty ||
          (!mesh.devCrypto && payload[0] != 1)) {
        return;
      }
      final r = await mesh.signalOpen(payload);
      if (!enabled()) return;
      final sender = deriveIds(r.ik);
      if (sender.ripploId != id ||
          hex(sender.tag) != r.tag ||
          !equal(r.ik, unb64(contactOf(id)!.ik!))) {
        return;
      }
      final body = jsonDecode(unutf8(r.plaintext));
      if (body is! Map<String, dynamic>) return;
      if (smp && body['t'] == 'rtcFile') {
        documents.receiveInternet(id,body);
        accepted = true;
        return;
      }
      if (smp && body['t'] == 'rtcCall') {
        await rtc._receive(id, body);
        accepted = true;
        return;
      }
      if (smp && body['t'] == 'smpStandby') {
        fire(mobile._acceptReserve(id, body));
        accepted = true;
        return;
      }
      if (!smp && body['t'] == 'smpRoute') {
        if (mobile.enabled) {
          fire(mobile._pair(id, body));
          accepted = true;
        }
        return;
      }
      if (!_msgWireId(body['id'])) return;
      if (smp && body['t'] == 'withdrawReceipt') {
        await _withdrawn(id, body['id'] as String);
        accepted = true;
        return;
      }
      if (smp && body['t'] == 'smpReceipt') {
        await mobile._delivered(id, body['id'] as String);
        accepted = true;
        return;
      }
      final chat = routeChat(id, body);
      if (chat == null) return;
      final local = '$id.${body['id']}';
      if (body['t'] == 'unsend') {
        await processOpened(r, false);
        accepted =
            enabled() && unsent.contains(local) && !await db.hasMsg(local);
        if (smp && accepted) {
          fire(
            mobile._post(id, {
              't': 'withdrawReceipt',
              'id': body['id'],
            }, lane: lane),
          );
        }
        return;
      }
      final text = body['text'];
      if (body['t'] != 'msg' ||
          text is! String ||
          text.length > maxText ||
          meshPixels(text) != null) {
        return;
      }
      await processOpened(r, false);
      await db.waitForMessage(local);
      final saved = await db.get('messages', local);
      accepted =
          enabled() &&
          saved is Map &&
          saved['status'] == 'received' &&
          saved['chatId'] == chat &&
          saved['from'] == id &&
          saved['text'] == text;
      if (smp && accepted) fire(mobile._ack(id, body['id'] as String, lane));
    });
    await queue;
    return accepted;
  }

  Future<TxResult> _sendInternet(String id, Uint8List packet) async {
    final ok = await internet.send(id, decodePacket(packet).payload);
    return (ok: ok, hops: null, error: false);
  }
}
