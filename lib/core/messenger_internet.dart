part of 'messenger_core.dart';

extension _Internet on _Base {
  bool _online(String id) => internet.status(id) == RelayStatus.online;
  bool _canRelay(Msg m) =>
      m.att == null && m.text != null && meshPixels(m.text!) == null;
  bool _reachable(String id) => _direct(id) || _online(id);

  Future<void> _configure(
    String id,
    List<String> addresses, {
    bool restoring = false,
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
    if (names.length > 2 || names.toSet().length != names.length) {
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
        identical(contactOf(id), contact);
    if (seed.length != 32 || !active()) throw StateError('contact');
    if (!restoring) await db.put('relays', id, names);
    if (!active()) return;
    current.configure(id, endpoints, seed, first: first);
  }

  Future<void> _loadRelays(bool restored) async {
    for (final id in await db.keysByPrefix('relays', '')) {
      if (restored || contactOf(id) == null) {
        await db.del('relays', id);
        continue;
      }
      try {
        final list = await db.get('relays', id);
        if (list is List) {
          await _configure(id, list.cast<String>(), restoring: true);
        }
      } catch (_) {
        // Keep local messaging available if a saved route is unusable.
      }
    }
  }

  Future<bool> _relayInput(
    String id,
    Uint8List payload,
    bool Function() active,
  ) async {
    bool accepted = false;
    final session = _delivery;
    bool enabled() =>
        !session.closed &&
        active() &&
        contactOf(id) != null &&
        !truthy(contactOf(id)?.request);
    enqueue(() async {
      if (!enabled() || payload.isEmpty || (!mesh.devCrypto && payload[0] != 1)) {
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
      if (body is! Map<String, dynamic> || !_msgWireId(body['id'])) return;
      final chat = routeChat(id, body);
      if (chat == null) return;
      final local = '$id.${body['id']}';
      if (body['t'] == 'unsend') {
        await processOpened(r, false);
        accepted =
            enabled() && unsent.contains(local) && !await db.hasMsg(local);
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
    });
    await queue;
    return accepted;
  }

  Future<TxResult> _sendInternet(String id, Uint8List packet) async {
    final ok = await internet.send(id, decodePacket(packet).payload);
    return (ok: ok, hops: null, error: false);
  }
}
