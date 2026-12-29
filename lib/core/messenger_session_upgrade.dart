part of 'messenger_core.dart';

// Control packets travel only inside an authenticated one-to-one Signal
// envelope. They have no message ID, notification, read or delivery receipt.
extension _SessionUpgrade on _Base {
  bool _canUpgrade(Contact c) =>
      mesh is SignalSessionUpgrade &&
      !mesh.devCrypto &&
      !state.devCrypto &&
      !_delivery.closed &&
      !_delivery.pendingResets.contains(c.id) &&
      !_delivery.repairing.containsKey(c.id) &&
      !internet.radioOnly &&
      !c.conflict &&
      c.ik != null &&
      consented(c) &&
      (mobile.available(c.id) ||
          (!state.settings.maximum && !state.settings.nearbyOff &&
              _localLink(c.id) != null));

  void _upgradeInput(String id, Map<String, Object?> body) {
    final c = contactOf(id);
    final step = body['step'];
    final data = body['data'];
    if (c == null || !_canUpgrade(c) || step is! String || data is! String) {
      return;
    }
    // 'hint' is local-only. 'ok' is an authenticated reply that lets
    // libsignal stop attaching a prekey header, and needs no further reply.
    final size = switch (step) {
      'ready' || 'finish' => 0,
      'request' => 16,
      'offer' => 16 + 1776,
      _ => -1,
    };
    if (size < 0 || data.length != ((size + 2) ~/ 3) * 4) return;
    try {
      final bytes = unb64(data);
      if (bytes.length == size) fire(_upgrade(c, step, bytes));
    } on FormatException {
      return;
    }
  }

  Future<void> _upgrade(Contact c, String step, Uint8List bytes) async {
    final session = _delivery;
    final id = c.id;
    final ik = c.ik;
    bool active() =>
        !session.closed &&
        identical(session, _delivery) &&
        identical(contactOf(id), c) &&
        ik == c.ik &&
        _canUpgrade(c);
    if (ik == null || !active()) return;
    final key = (id, step);
    final last = session.upgradeAttempts[key];
    final time = now();
    if (last != null && time >= last && time - last < 30000) return;
    session.upgradeAttempts[key] = time;
    try {
      final native = mesh as SignalSessionUpgrade;
      final reply = await native.signalUpgrade(unb64(ik), step, bytes);
      if (reply == null || !active()) return;
      final packet = <String, Object?>{
        't': 'pqUpgrade1',
        'step': reply.step,
        'data': b64(reply.data),
      };
      if (mobile.available(id)) {
        await mobile._post(id, packet, needed: active);
      } else {
        final link = _localLink(id);
        if (link == null) return;
        final sealed = await buildPacket(c, packet, true);
        if (active() && !state.settings.maximum && !state.settings.nearbyOff &&
            _localLink(id)?.node == link.node) {
          await transmit(sealed, 5000, link.node);
        }
      }
    } catch (_) {
      // The next eligible message can retry. A failed control packet must
      // never reset a working session, mark text delivered, or block the chat.
    }
  }
}
