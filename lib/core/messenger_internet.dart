part of 'messenger_core.dart';

extension _Internet on _Base {
  bool _canRelay(Msg m) =>
      m.att == null && m.text != null && meshPixels(m.text!) == null;
  bool _reachable(String id) =>
      _onlinePeer(id) || _direct(id) || mobile.available(id);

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

  bool _onlineInputAllowed(int? lane) => lane != null && mobile.enabled && mobile._verifiedSmpRoute;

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
    if (!_onlineInputAllowed(lane)) {
      if (lane != null) onBlocked?.call();
      return false;
    }
    bool accepted = false;
    bool backpressure = false;
    final session = _delivery;
    bool enabled() =>
        !session.closed &&
        active() &&
        contactOf(id) != null &&
        !truthy(contactOf(id)?.request);
    bool authorized() => privateRoute == null
        ? mobile._known(id)
        : mobile._privateKnown(id) && enabled();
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
      if (session.closed || !identical(contactOf(id), peer) || !authorized()) {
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
      if (const {'rtcChat1', 'rtcChatSaved1', 'iroh1'}.contains(decoded['t'])) return;
      if (privateRoute != null) {
        if (const {
          'group',
          'groupPart1',
          'groupMod1',
          'savedV1',
        }.contains(decoded['t'])) {
          final g = decoded['g'];
          bool live() =>
              enabled() &&
              mobile._groupChannel(id, privateRoute) &&
              chatOf(g as String)?.vaultHidden != true;
          if (g is! String || !_msgGroupRe.hasMatch(g) || !live()) return;
          final control = decoded['t'] == 'groupPart1'
              ? session.frames.accept(
                  '${privateRoute.name}:$id',
                  decoded,
                  now(),
                )
              : decoded;
          if (control == null) {
            accepted = true;
            return;
          }
          if (control['t'] == 'savedV1' && control['key'] == 'g/$g') {
            await _resolveSaved(id, 'g/$g');
            accepted = true;
          } else if (control['t'] == 'groupMod1') {
            await _moderationInput(id, control);
            accepted = true;
          } else if (control['t'] == 'group' && control['savedV1'] == true) {
            await onGroup(id, control);
            if (live() &&
                chatOf(g)?['owner'] == id &&
                (await db.get('chats', g) as Map?)?['owner'] == id) {
              accepted = true;
              await mobile._sendSealed(
                id,
                privateRoute == PrivateRoute.nostr
                    ? DeliveryPath.nostr
                    : DeliveryPath.briar,
                {'t': 'savedV1', 'g': g, 'key': 'g/$g'},
                live,
              );
            }
          }
          return;
        }
        if (decoded['t'] == 'onionAddress1') return;
        if (decoded['t'] == 'rtcCall') {
          if (enabled() && rtc._privateSignal(id, privateRoute)) {
            await rtc._receive(id, decoded);
          }
          accepted = true;
          return;
        }
        if (decoded['t'] == 'smpRoute' && mobile._known(id) &&
            mobile._configuredPrivate(id) && enabled()) {
          fire(mobile._pair(id, decoded));
          accepted = true;
          return;
        }
        if (decoded['t'] == 'autoRoutes1') {
          accepted = true;
          return;
        }
        if (decoded['id'] is! String) return;
        final g = decoded['g'];
        if (g != null &&
            (g is! String || !mobile._groupAllowed(id, g, privateRoute))) {
          return;
        }
        if (privateRoute != PrivateRoute.session &&
            const {'nrFile1', 'nrStored1'}.contains(decoded['t'])) {
          accepted = await mobile._receiveMedia(
            id,
            decoded,
            enabled,
            privateRoute == PrivateRoute.nostr
                ? DeliveryPath.nostr
                : DeliveryPath.briar,
          );
          return;
        }
        if (decoded['t'] == 'smpReceipt') {
          final mid = decoded['id'] as String;
          if (decoded['privateVia'] != privateRoute.name ||
              state.outbox[mid]?.chatId != (g ?? id) ||
              (g != null &&
                  !mobile._groupReserve(
                    id,
                    state.outbox[mid]!,
                    privateRoute,
                  ))) {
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
      if (lane != null && privateRoute == null && xfile == null && enabled() &&
          const {'msg', 'smpReceipt', 'smpCheck209', 'smpProof209'}.contains(decoded['t']) &&
          decoded['g'] == null && mobile._known(id)) {
        final identity = contactOf(id)?.ik;
        if (decoded['xfSlice231'] == true && identity != null) {
          xftp._slicePeers[id] = identity;
        } else if (decoded['t'] != 'msg') {
          xftp._slicePeers.remove(id);
        }
      }
      if (enabled() &&
          state.settings.torOnion &&
          (decoded['t'] == 'msg' || decoded['t'] == 'smpReceipt')) {
        mobile._onion?.learn(id, decoded['onionV1']);
      }
      final body =
          const {'groupPart1', 'filePart1'}.contains(decoded['t']) &&
              xfile == null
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
      if (const {'nrFile1', 'nrStored1'}.contains(body['t'])) {
        if (lane != null &&
            privateRoute == null &&
            body['id'] is String &&
            (body['g'] == null || body['g'] is String)) {
          accepted = await mobile._receiveMedia(
            id,
            body,
            enabled,
            DeliveryPath.simplex,
          );
        }
        return;
      }
      if (body['t'] == 'iroh1') return;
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
      if (body['t'] == 'readV1' || body['t'] == 'readAckV1') {
        final rev = session.readRevision;
        bool current() => enabled() && _readsAllowed(id) &&
            !_suspendTraffic && rev == session.readRevision &&
            (!state.settings.maximum || (lane != null && mobile.torReady));
        final ids = body['ids'];
        if (current() && body['t'] == 'readAckV1') {
          await _ackReads(id, ids);
        } else if (current()) {
          await _acceptReads(id, ids);
          if (body['ack'] == true && lane != null && ids is List &&
              ids.isNotEmpty && ids.length <= _Reads._batch &&
              ids.every(_msgWireId) && current()) {
            fire(mobile._post(id, {'t': 'readAckV1', 'ids': ids},
                lane: lane, needed: current));
          }
        }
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
      if (body['t'] == 'smpCheck209' || body['t'] == 'smpProof209') {
        if (lane != null && privateRoute == null && enabled()) {
          mobile._diagnosticFrame(id, body, lane);
          if (mobile._known(id) && mobile._verifiedForRepair(id)) {
            await mobile._recoverProofs(id, body['smpSaved229']);
          }
        }
        accepted = true;
        return;
      }
      if (body['t'] == 'rtcCall') {
        if (const {'offer','torOffer200'}.contains(body['k']) && deferOffer != null) {
          deferOffer(() async {
            if (!session.closed &&
                identical(contactOf(id), peer) &&
                mobile._known(id) &&
                equal(r.ik, unb64(contactOf(id)!.ik!))) {
              await rtc._receive(id, body, lane: lane);
            }
          });
        } else {
          await rtc._receive(id, body, lane: lane);
        }
        accepted = true;
        return;
      }
      if (body['t'] == 'autoRoutes1') {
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
        // A one-way conversation can still negotiate an upgrade. Only use
        // the pinned peer's authenticated capability on a live SMP lane.
        if (lane != null && body['pq1'] == true && enabled() &&
            peer != null && identical(contactOf(id), peer) && peer.ik == b64(r.ik)) {
          fire(_upgrade(peer, 'hint', Uint8List(0)));
        }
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
        if (enabled() && identical(contactOf(id), peer) && authorized()) {
          if (privateSaved != null) {
            privateSaved(mid, body['g'] as String?);
          } else {
            await mobile._ack(id, mid, lane);
          }
          accepted = true;
        }
        return;
      }
      final identity = b64(r.ik);
      bool stillAuthorized() =>
          !session.closed &&
          identical(contactOf(id), peer) &&
          authorized() &&
          peer?.ik == identity;
      try {
        final arrival = now();
        final row = {
          'ik': identity,
          'source': ?privateRoute?.name,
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
          privateCheck: privateRoute == null ? null : authorized,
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
        if (!session.closed && authorized()) mobile._stageRetry(id, mid);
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
    bool Function()? privateCheck,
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
        (privateCheck?.call() ?? mobile._known(id)) &&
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
        if (lane != null && privateCheck == null && chat == id &&
            body['g'] == null && body['reaction'] == null) {
          await mobile._recoverProofs(id, body['smpSaved229']);
          if (session.closed || !mobile._known(id)) return accepted;
        }
        await mobile._ack(id, body['id'] as String, lane);
        if (lane != null && privateCheck == null) mobile._wakeExhausted(id);
      }
    }
    return accepted;
  }
}
