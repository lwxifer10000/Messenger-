part of 'messenger_core.dart';

extension _Internet on _Base {
  bool _canRelay(Msg m) =>
      m.att == null && m.text != null && meshPixels(m.text!) == null;
  bool _reachable(String id) => _direct(id) || mobile.available(id);

  Future<bool> _hasSavedText(String id, String mid) async {
    final local = '$id.$mid';
    await db.waitForMessage(local);
    final row = await db.get('messages', local);
    if (row == null && !unsent.contains(local)) return _deletedText(local);
    return !unsent.contains(local) &&
        row is Map &&
        row['from'] == id &&
        row['status'] == 'received' &&
        row['att'] == null &&
        row['text'] is String;
  }

  Future<bool> _relayInput(
    String id,
    Uint8List payload,
    bool Function() active, {
    int? lane,
    SxFile? xfile,
    void Function(Future<void> Function())? deferOffer,
    void Function()? onBlocked,
    void Function(String)? onionSaved,
    String? onionReceipt,
    PrivateRoute? privateRoute,
    void Function(String, String?)? privateSaved,
  }) async {
    bool accepted = false;
    bool backpressure = false;
    final session = _delivery;
    bool enabled() =>
        !session.closed &&
        active() &&
        contactOf(id) != null &&
        !truthy(contactOf(id)?.request);
    final peer = contactOf(id);
    enqueue(() async {
      if (!enabled() ||
          payload.isEmpty ||
          (!mesh.devCrypto && payload[0] != 1)) {
        return;
      }
      // Look ahead through this SMP page for small signalling packets.
      // Even if it turns out to be data, reserve room before Signal open.
      if (mobile._inboxBlocked(
        reserve: onBlocked != null && xfile == null && payload.length <= 2048,
      )) {
        backpressure = true;
        return;
      }
      final Opened r;
      try {
        r = await mesh.signalOpen(payload);
      } catch (error) {
        // A replay, wrong identity or unreadable packet cannot authorize a reset.
        mobile._openErrors++;
        diagLog('simplex open rejected ${error.runtimeType}');
        return;
      }
      // Signal has consumed this message key. A socket change must not
      // discard the opened packet. Recheck consent, identity and lifecycle
      // separately from the transient network state before local commit.
      if (session.closed ||
          !identical(contactOf(id), peer) ||
          !mobile._known(id)) {
        return;
      }
      final sender = deriveIds(r.ik);
      if (sender.ripploId != id ||
          hex(sender.tag) != r.tag ||
          !equal(r.ik, unb64(contactOf(id)!.ik!))) {
        return;
      }
      final decoded = jsonDecode(unutf8(r.plaintext));
      if (decoded is! Map<String, dynamic>) return;
      if (privateRoute != null) {
        if (decoded['id'] is! String) return;
        final g = decoded['g'];
        if (g != null &&
            (g is! String ||
                privateRoute != PrivateRoute.nostr ||
                !mobile._groupAllowed(id, g))) {
          return;
        }
        if (privateRoute == PrivateRoute.nostr &&
            const {'nrFile1', 'nrStored1'}.contains(decoded['t'])) {
          accepted = await mobile._receiveMedia(id, decoded, enabled);
          return;
        }
        if (decoded['t'] == 'smpReceipt') {
          final mid = decoded['id'] as String;
          if (decoded['privateVia'] != privateRoute.name ||
              state.outbox[mid]?.chatId != (g ?? id) ||
              (g != null && !mobile._groupReserve(id, state.outbox[mid]!))) {
            return;
          }
          await mobile._delivered(id, mid, privateRoute: privateRoute);
          accepted = true;
          return;
        }
        if (decoded['t'] != 'msg' || routeChat(id, decoded) != (g ?? id)) {
          return;
        }
      }
      if (onionSaved != null && decoded['t'] != 'msg') return;
      if (onionReceipt != null &&
          (decoded['t'] != 'smpReceipt' || decoded['id'] != onionReceipt)) {
        return;
      }
      if (enabled() &&
          state.settings.torOnion &&
          (decoded['t'] == 'msg' || decoded['t'] == 'smpReceipt')) {
        mobile._onion?.learn(id, decoded['onionV1']);
      }
      final body = decoded['t'] == 'groupPart1' && xfile == null
          ? session.frames.accept(id, decoded, now())
          : decoded;
      if (body == null) {
        accepted = true;
        return;
      }
      if (xfile != null) {
        if (body['t'] == 'xftpV1' &&
            lane != null &&
            !xfile.outgoing &&
            xfile.caption == 'X1.${b64(payload)}') {
          accepted = await xftp._offer(id, lane, xfile, body);
        }
        return;
      }
      if (body['t'] == 'locationV1') {
        await _positionInput(id, body);
        accepted = true;
        return;
      }
      if (body['t'] == 'pqUpgrade1') {
        _upgradeInput(id, body);
        accepted = true;
        return;
      }
      if (body['t'] == 'savedV1') {
        await _resolveSaved(id, body['key']);
        accepted = true;
        return;
      }
      if (body['t'] == 'group' &&
          body['savedV1'] == true &&
          body['g'] is String) {
        final group = body['g'] as String;
        if (!_msgGroupRe.hasMatch(group)) return;
        await onGroup(id, body);
        if (enabled() &&
            chatOf(group)?['owner'] == id &&
            (await db.get('chats', group) as Map?)?['owner'] == id) {
          accepted = true;
          fire(
            mobile._post(
              id,
              {'t': 'savedV1', 'key': 'g/$group'},
              lane: lane,
              needed: enabled,
            ),
          );
        }
        return;
      }
      if (body['t'] == 'readV1') {
        await _acceptReads(id, body['ids']);
        accepted = true;
        return;
      }
      if (body['t'] == 'rtcFile') {
        documents.receiveInternet(id, body);
        accepted = true;
        return;
      }
      if (body['t'] == 'groupMod1') {
        await _moderationInput(id, body);
        accepted = true;
        return;
      }
      if (body['t'] == 'gcNet1') {
        groupCalls.signal(id, body, online: true);
        accepted = true;
        return;
      }
      if (body['t'] == 'rtcCall') {
        if (body['k'] == 'offer' && deferOffer != null) {
          deferOffer(() async {
            if (!session.closed &&
                identical(contactOf(id), peer) &&
                mobile._known(id) &&
                equal(r.ik, unb64(contactOf(id)!.ik!))) {
              await rtc._receive(id, body);
            }
          });
        } else {
          await rtc._receive(id, body);
        }
        accepted = true;
        return;
      }
      if (body['t'] == 'autoRoutes1') {
        if (lane != null &&
            privateRoute == null &&
            decoded['t'] == 'autoRoutes1' &&
            enabled()) {
          mobile._receiveAuto(id, body);
          accepted = true;
        }
        return;
      }
      if (body['t'] == 'smpStandby') {
        fire(mobile._acceptReserve(id, body));
        accepted = true;
        return;
      }
      if (!_msgWireId(body['id'])) return;
      if (body['t'] == 'withdrawReceipt') {
        await _withdrawn(id, body['id'] as String);
        accepted = true;
        return;
      }
      if (body['t'] == 'smpReceiptCheck') {
        final mid = body['id'] as String;
        final challenge = body['challenge'];
        if (await _hasSavedText(id, mid) && enabled()) {
          await mobile._ack(id, mid, lane);
          accepted = true;
        } else if (challenge is String &&
            RegExp(r'^[0-9a-f]{32}$').hasMatch(challenge) &&
            enabled() &&
            !unsent.contains('$id.$mid') &&
            // A scheduled retry can refer to a journal write that failed.
            // Only a durable envelope or message can suppress a repair.
            !await mobile._journaled(id, mid) &&
            !await db.hasMsg('$id.$mid') &&
            enabled()) {
          fire(
            mobile._post(
              id,
              {'t': 'smpMissingV1', 'id': mid, 'challenge': challenge},
              lane: lane,
              needed: enabled,
            ),
          );
        }
        return;
      }
      if (body['t'] == 'smpMissingV1') {
        mobile._repairMissing(
          id,
          body['id'] as String,
          body['challenge'],
          lane,
        );
        return;
      }
      if (body['t'] == 'smpReceipt') {
        await mobile._delivered(
          id,
          body['id'] as String,
          onion: onionReceipt != null,
        );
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
        if (accepted) {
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
      // Signal has already consumed this message key. Keep the authenticated
      // opened envelope in the encrypted vault until the message is committed.
      // smpFallback/ is device-only and omitted by Android RestorePolicy.
      final mid = body['id'] as String;
      // A full RAM burst must not block control traffic. Use a separate
      // encrypted device-only journal for new data until the burst drains.
      // If storage is unavailable altogether, the last slot applies backpressure.
      final key = mobile._inboxFull
          ? mobile._overflowKey(id, mid)
          : mobile._inboxKey(id, mid);
      if (unsent.contains(local)) return;
      if (await _deletedText(local)) {
        if (enabled() && identical(contactOf(id), peer) && mobile._known(id)) {
          await mobile._ack(id, mid, lane);
          accepted = true;
        }
        return;
      }
      final identity = b64(r.ik);
      bool stillAuthorized() =>
          !session.closed &&
          identical(contactOf(id), peer) &&
          mobile._known(id) &&
          peer?.ik == identity;
      try {
        final arrival = now();
        final row = {
          'ik': identity,
          'data': b64(r.plaintext),
          'localArrivalMs': arrival,
        };
        try {
          await db.put('kv', key, row);
        } catch (error) {
          // A read-back job cannot recover a row that was never written.
          // Retry this idempotent write once while the authenticated envelope
          // is still in scope, without opening the Signal packet a second time.
          mobile._storageErrors++;
          diagLog('simplex inbox write failed ${error.runtimeType}');
          if (!stillAuthorized()) return;
          try {
            await db.put('kv', key, row);
          } catch (retryError) {
            if (!stillAuthorized()) return;
            // Keep the opened envelope across restart even if the primary
            // journal is unavailable. Do not retain it in RAM on success.
            try {
              await db.put('kv', mobile._recoveryKey(id, mid), row);
              mobile._volatileInbox.remove((id, mid));
            } catch (recoveryError) {
              diagLog(
                'inbox recovery unavailable ${recoveryError.runtimeType}',
              );
              if (stillAuthorized()) mobile._rememberWrite(id, mid, row);
            }
            // A durable recovery row owns its normal retry. If all journals
            // failed, try the message store now, even for the first packet.
            if (!mobile._volatileInbox.containsKey((id, mid))) rethrow;
          }
        }
        if (!stillAuthorized()) return;
        accepted = await _commitInbox(
          id,
          r,
          body,
          chat,
          lane,
          localArrival: arrival,
          onionSaved:
              onionSaved ??
              (privateSaved == null
                  ? null
                  : (mid) => privateSaved(mid, body['g'] as String?)),
        );
        if (!accepted && mobile._volatileInbox.containsKey((id, mid))) {
          throw StateError('inbox save unconfirmed');
        }
        await mobile._finishInbox(id, mid);
      } catch (error) {
        mobile._storageErrors++;
        if (!session.closed && mobile._known(id)) mobile._stageRetry(id, mid);
        diagLog('simplex local save failed ${error.runtimeType}');
      }
    });
    await queue;
    // Leave the lane cursor unchanged. Its existing bounded backoff
    // retries the encrypted page after storage recovers.
    if (backpressure && lane != null) {
      if (onBlocked == null) throw StateError('inbox busy');
      onBlocked();
    }
    return accepted;
  }

  Future<bool> _commitInbox(
    String id,
    Opened r,
    Map body,
    String chat,
    int? lane, {
    int? localArrival,
    void Function(String)? onionSaved,
  }) async {
    final session = _delivery;
    final local = '$id.${body['id']}';
    final text = body['text'];
    await processOpened(r, false, localArrival: localArrival);
    await db.waitForMessage(local);
    final saved = await db.get('messages', local);
    final accepted =
        !session.closed &&
        mobile._known(id) &&
        saved is Map &&
        saved['status'] == 'received' &&
        saved['chatId'] == chat &&
        saved['from'] == id &&
        saved['text'] == text &&
        saved['reaction'] == body['reaction'] &&
        (body['reaction'] == null ||
            (body['re'] is Map &&
                saved['re'] is Map &&
                saved['re']['id'] == body['re']['id'] &&
                saved['re']['who'] == body['re']['who']));
    if (accepted) {
      mobile._lastSaved = now();
      if (onionSaved != null) {
        onionSaved(body['id'] as String);
      } else {
        await mobile._ack(id, body['id'] as String, lane);
      }
    }
    return accepted;
  }
}
