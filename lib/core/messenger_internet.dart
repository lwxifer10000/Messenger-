part of 'messenger_core.dart';

extension _Internet on _Base {
  bool _canRelay(Msg m) =>
      m.att == null && m.text != null && meshPixels(m.text!) == null;
  bool _reachable(String id) => _direct(id) || mobile.available(id);

  Future<bool> _hasSavedText(String id, String mid) async {
    final local = '$id.$mid';
    await db.waitForMessage(local);
    final row = await db.get('messages', local);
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
  }) async {
    bool accepted = false;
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
      final r = await mesh.signalOpen(payload);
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
      final body = jsonDecode(unutf8(r.plaintext));
      if (body is! Map<String, dynamic>) return;
      if (xfile != null) {
        if (body['t'] == 'xftpV1' &&
            lane != null &&
            !xfile.outgoing &&
            xfile.caption == 'X1.${b64(payload)}') {
          accepted = await xftp._offer(id, lane, xfile, body);
        }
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
      if (body['t'] == 'rtcCall') {
        await rtc._receive(id, body);
        accepted = true;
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
        if (await _hasSavedText(id, mid) && enabled()) {
          await mobile._ack(id, mid, lane);
          accepted = true;
        }
        return;
      }
      if (body['t'] == 'smpReceipt') {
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
      await processOpened(r, false);
      await db.waitForMessage(local);
      final saved = await db.get('messages', local);
      accepted =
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
      if (accepted) await mobile._ack(id, body['id'] as String, lane);
    });
    await queue;
    return accepted;
  }
}
