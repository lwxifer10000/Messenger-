part of 'messenger_core.dart';

// One short-lived reliable lane, separate from media and file transfers.
// Exchange no address until both contacts opt in and answer a fresh challenge.
class _ChatLane {
  _ChatLane(this.peer, this.id, this.caller, this.generation);
  final String peer, id;
  final int generation;
  final bool caller;
  RtcLink? link;
  bool open = false, answered = false;
  Timer? timer;
  final acks = <String, Completer<bool>>{};
}

class _DirectChat {
  _DirectChat(this.core);
  final _Base core;
  _ChatLane? _lane;
  final _retry = <String, int>{};
  bool _enabled(String peer) =>
      core.rtc._canChat(peer) && !core.internet.radioOnly;
  bool _live(_ChatLane l) =>
      identical(l, _lane) &&
      _enabled(l.peer) &&
      l.generation == core.internet.generation;
  bool get fast => core.state.settings.profile == SecurityProfile.performance;
  void close([String? peer]) {
    final l = _lane;
    if (l == null || (peer != null && peer != l.peer)) return;
    _lane = null;
    l.timer?.cancel();
    for (final a in l.acks.values) {
      if (!a.isCompleted) a.complete(false);
    }
    if (l.link != null) fire(l.link!.close());
  }

  void _expire(_ChatLane l) {
    if (!_live(l)) return;
    l.timer?.cancel();
    l.timer = Timer(Duration(seconds: l.open ? (fast ? 120 : 45) : 18), () {
      if (identical(_lane, l)) close();
    });
  }

  Future<void> _post(_ChatLane l, String kind, [String? sdp]) async {
    try {
      if (!_live(l)) return;
      await core.mobile._post(l.peer, {
        't': 'rtcChat1',
        'id': l.id,
        'ts': now(),
        'k': kind,
        'sdp': ?sdp,
      }, needed: () => _live(l));
    } catch (_) {
      if (identical(_lane, l)) close();
    }
  }

  void _connect(String peer) {
    if (_lane != null || !core.mobile.available(peer)) return;
    _retry.removeWhere((_, ts) => ts <= now());
    if (_retry.containsKey(peer)) return;
    _retry[peer] = now() + (fast ? 20000 : 60000);
    final l = _lane = _ChatLane(
      peer,
      hex(random(16)),
      true,
      core.internet.generation,
    );
    _expire(l);
    fire(_post(l, 'invite'));
  }

  Future<void> signal(String peer, Map m) async {
    final ts = m['ts'], id = m['id'], k = m['k'], sdp = m['sdp'];
    if (!_enabled(peer) ||
        ts is! int ||
        (now() - ts).abs() > 20000 ||
        id is! String ||
        !RegExp(r'^[a-f0-9]{32}$').hasMatch(id)) {
      return;
    }
    var l = _lane;
    if (l != null && !_live(l)) {
      close();
      l = null;
    }
    if (k == 'invite') {
      if (l != null) {
        // Resolve simultaneous invitations identically on both phones.
        if (l.peer != peer ||
            l.link != null ||
            !l.caller ||
            l.id.compareTo(id) <= 0) {
          return;
        }
        close();
      }
      final incoming = _lane = _ChatLane(
        peer,
        id,
        false,
        core.internet.generation,
      );
      _expire(incoming);
      await _post(incoming, 'ready');
      return;
    }
    if (l == null || l.peer != peer || l.id != id || !_live(l)) return;
    try {
      if (k == 'ready' && l.caller && l.link == null) {
        await _negotiate(l, null);
      } else if (k == 'offer' &&
          !l.caller &&
          l.link == null &&
          validRtcSdp(sdp, direct: true)) {
        await _negotiate(l, sdp as String);
      } else if (k == 'answer' &&
          l.caller &&
          l.link != null &&
          !l.answered &&
          validRtcSdp(sdp, direct: true)) {
        l.answered = true;
        await l.link!.answer(sdp as String);
      }
    } catch (_) {
      if (identical(l, _lane)) close();
    }
  }

  Future<void> _negotiate(_ChatLane l, String? offer) async {
    final link = l.link = core.rtcFactory?.call() ?? AndroidRtcLink.chat();
    final sdp = await link.start(
      const RtcOptions.direct(),
      offer,
      (bytes) {
        if (_live(l) && l.open && bytes.length <= 60030) fire(_input(l, bytes));
      },
      (connected) {
        if (!identical(l, _lane)) return;
        if (!connected || !_live(l)) {
          close();
          return;
        }
        l.open = true;
        _expire(l);
      },
    );
    if (!_live(l)) return;
    if (!validRtcSdp(sdp, direct: true)) {
      close();
      return;
    }
    await _post(l, offer == null ? 'offer' : 'answer', sdp);
  }

  Future<void> _input(_ChatLane l, Uint8List bytes) async {
    try {
      await core._relayInput(
        l.peer,
        bytes,
        () => _live(l),
        chatLane: l,
        privateSaved: (mid, group) {
          if (_live(l)) fire(_ack(l, mid));
        },
      );
    } catch (_) {
      /* Fall back to SMP on missing durable receipt. */
    }
  }

  Future<void> _ack(_ChatLane l, String mid) async {
    try {
      if (!_live(l)) return;
      _expire(l);
      final data = await core._sealFor(
        core.contactOf(l.peer)!,
        utf8(jsonEncode({'t': 'rtcChatSaved1', 'id': mid, 'sid': l.id})),
      );
      if (_live(l)) await l.link!.send(data);
    } catch (_) {
      /* A retry with the original id is safe. */
    }
  }

  Future<bool> trySend(
    String peer,
    Msg m,
    Map<String, Object?> body,
    bool Function() active,
  ) async {
    if (!_enabled(peer) ||
        !active() ||
        core._requiresTor(m) ||
        body['t'] != 'msg' ||
        body['id'] != m.id ||
        m.att != null ||
        core.chatOf(m.chatId)?.vaultHidden == true) {
      return false;
    }
    final l = _lane;
    if (l != null && !_live(l)) close();
    if (_lane == null) {
      _connect(peer);
      return false;
    }
    if (l == null ||
        l.peer != peer ||
        !l.open ||
        l.acks.containsKey(m.id) ||
        l.acks.length >= 32) {
      return false;
    }
    final ack = l.acks[m.id] = Completer<bool>();
    try {
      _expire(l);
      final data = await core._sealFor(
        core.contactOf(peer)!,
        utf8(jsonEncode({...body, 'sid': l.id})),
      );
      if (!_live(l) || !active() || core._requiresTor(m) || data.length > 60030) {
        return false;
      }
      if (!await l.link!.send(data).timeout(const Duration(seconds: 1))) {
        return false;
      }
      return await ack.future.timeout(
        Duration(milliseconds: fast ? 1500 : 1000),
        onTimeout: () => false,
      );
    } catch (_) {
      return false;
    } finally {
      l.acks.remove(m.id);
    }
  }
}
