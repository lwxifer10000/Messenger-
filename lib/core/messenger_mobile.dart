part of 'messenger_core.dart';

/// The native engine is only a store-and-forward transport. User messages
/// cross it as authenticated Messenger packets, never as plaintext.
class MobileFallback {
  MobileFallback._(this._core, this._open);
  final _Base _core;
  final Future<SimplexChat> Function()? _open;
  SimplexChat? _client;
  Future<SimplexChat>? _opening;
  final _loaded = <String>{};
  final _slots = <String, int>{};
  final _ready = <String, int>{};
  final _busy = <String>{};
  final _lastProbe = <String, int>{};
  Timer? _timer;
  bool _enabled = false, _polling = false, _closed = false;
  bool failed = false;
  int _lastSync = 0;
  bool get enabled => _enabled;
  bool get supported => _open != null;
  int get count => _ready.length;
  bool get _allowed =>
      enabled &&
      !_closed &&
      !_core.internet.radioOnly &&
      _core.internet.path != InternetPath.none;

  bool _known(String id) {
    final peer = _core.contactOf(id);
    return peer != null &&
        peer.ik != null &&
        !peer.conflict &&
        _core.consented(peer) &&
        id != _core.me.id;
  }

  bool available(String id) =>
      _allowed &&
      _client?.running == true &&
      _ready.containsKey(id) &&
      _known(id);
  String get _setting => 'smpFallback/${_core.me.id}';
  String _key(String id) => '$_setting/$id';

  Future<SimplexChat> _engine() async {
    if (_open == null || _closed) throw StateError('unavailable');
    try {
      return _client ??= await (_opening ??= _open());
    } finally {
      _opening = null;
    }
  }

  Future<SxPolicy> policy() async => (await _engine()).prepare();

  // Called only by the explicit consent action under Settings > Network.
  Future<void> enable(SxPolicy policy) async {
    if (_closed || _core.internet.radioOnly) throw StateError('radio');
    final engine = await _engine();
    if (engine.name == null) await engine.create('M${hex(random(8))}');
    await engine.accept(policy);
    if (_closed) return;
    await _core.db.put('kv', _setting, true);
    _enabled = true;
    _watch();
    await sync();
  }

  Future<void> _restore(bool restored) async {
    if (!supported) return;
    if (restored) {
      await _core.db.del('kv', _setting);
      for (final k in await _core.db.keysByPrefix('kv', '$_setting/')) {
        await _core.db.del('kv', k);
      }
    } else if (await _core.db.get('kv', _setting) == true) {
      _enabled = true;
      _watch();
      fire(sync());
    }
  }

  void _watch() {
    _timer?.cancel();
    _timer = Timer.periodic(
      Duration(milliseconds: _core.tm('smpPoll')),
      (_) => fire(sync()),
    );
    _core.state.touch();
  }

  Future<void> disable() async {
    _enabled = false;
    _timer?.cancel();
    _ready.clear();
    _lastProbe.clear();
    _core.state.touch();
    await _core.db.del('kv', _setting);
    await _client?.stop();
  }

  Future<void> _close() async {
    _closed = true;
    _timer?.cancel();
    try {
      await _client?.stop();
    } catch (_) {}
  }

  Future<void> _forget(String id) async {
    _ready.remove(id);
    _slots.remove(id);
    _loaded.remove(id);
    _lastProbe.remove(id);
    if (supported) await _core.db.del('kv', _key(id));
  }

  void _network() {
    if (!enabled || _closed) return;
    _lastSync = 0;
    if (!_allowed) {
      _ready.clear();
      _core.state.touch();
      if (_client != null) fire(_client!.stop());
    } else {
      fire(sync());
    }
  }

  Future<void> sync() async {
    if (!_allowed || _polling) return;
    _polling = true;
    try {
      final engine = await _engine();
      if (!engine.running) {
        final rules = await engine.prepare();
        if (rules.requiredIds.isNotEmpty || engine.name == null) {
          throw StateError('consent');
        }
        if (!_allowed) return;
        await engine.start();
        if (!_allowed) {
          await engine.stop();
          return;
        }
        _lastSync = 0;
      }
      final changed = await engine.changed();
      if (!_allowed) return;
      final time = now();
      final sweep =
          _lastSync == 0 || time < _lastSync || time - _lastSync >= 30000;
      for (final id in _core.state.contacts.keys.toList()) {
        if (!_known(id) || !_allowed) continue;
        if (!_loaded.contains(id)) {
          final row = await _core.db.get('kv', _key(id));
          if (!_known(id)) continue;
          _loaded.add(id);
          if (row is Map && row['conn'] is int) _slots[id] = row['conn'] as int;
        }
        // Only one endpoint asks for a channel. Neither endpoint has to
        // display, paste or scan a SimpleX invitation.
        if (!_slots.containsKey(id) &&
            (_core._direct(id) || _core._online(id)) &&
            (!_lastProbe.containsKey(id) || time - _lastProbe[id]! >= 30000)) {
          _lastProbe[id] = time;
          fire(
            _control(id, {
              't': 'smpRoute',
              'v': 1,
              if (_core.me.id.compareTo(id) < 0) 'ready': true,
            }),
          );
        }
      }
      if (!_allowed || !(changed || sweep)) return;
      _lastSync = time;
      final peers = await engine.contacts();
      if (!_allowed) return;
      final links = {for (final p in peers) p.connection: p};
      for (final entry in _slots.entries.toList()) {
        final id = entry.key;
        final peer = links[entry.value];
        if (peer == null || !_known(id)) {
          if (_ready.remove(id) != null) _core.state.touch();
          continue;
        }
        final contact = peer.id;
        final fresh = _ready[id] != contact;
        _ready[id] = contact;
        if (!_allowed) return;
        if (fresh || sweep) _core.resendFor(id);
        if (fresh) _core.state.touch();
        final row = await _core.db.get('kv', _key(id));
        if (row is! Map || row['conn'] != entry.value) continue;
        final last = (row['cursor'] as int?) ?? 0;
        final previous = row['latest'];
        if (!fresh && previous == peer.latest && last >= peer.latest) continue;
        final page = await engine.packets(contact, last);
        if (!available(id)) continue;
        for (final packet in page.frames) {
          if (!available(id)) return;
          try {
            await _core._relayInput(
              id,
              unb64(packet),
              () => available(id),
              smp: true,
            );
          } on FormatException {
            continue;
          }
        }
        if (available(id) &&
            _slots[id] == entry.value &&
            (last != page.cursor ||
                previous != peer.latest ||
                row['offer'] != null)) {
          await _core.db.put('kv', _key(id), {
            'conn': entry.value,
            'cursor': page.cursor,
            'latest': peer.latest,
          });
          if (page.cursor < peer.latest) _lastSync = 0;
        }
      }
      if (failed) {
        failed = false;
        _core.state.touch();
      }
    } catch (_) {
      if (_allowed && !failed) {
        failed = true;
        _core.state.touch();
      }
    } finally {
      _polling = false;
    }
  }

  Future<void> _control(String id, Map<String, Object?> msg) async {
    if (!_allowed || !_known(id)) return;
    final peer = _core.contactOf(id)!;
    final packet = await _core.buildPacket(peer, msg, true);
    if (!_allowed || !identical(peer, _core.contactOf(id))) return;
    if (_core._direct(id)) {
      if ((await _core.transmit(packet, null, 'local')).ok) return;
    }
    if (_allowed && _core._online(id)) await _core._sendInternet(id, packet);
  }

  Future<void> _pair(String id, Map msg) async {
    if (!_allowed || !_known(id) || msg['v'] != 1 || !_busy.add(id)) return;
    final peer = _core.contactOf(id);
    bool active() =>
        _allowed && identical(peer, _core.contactOf(id)) && _known(id);
    try {
      if (_client?.running != true) await sync();
      final engine = _client;
      if (engine == null || !engine.running || !active()) return;
      final saved = await _core.db.get('kv', _key(id));
      if (!active()) return;
      if (_core.me.id.compareTo(id) < 0) {
        if (msg.containsKey('offer') || msg['ready'] == true) return;
        String link;
        if (saved is Map) {
          if (saved['offer'] is! String) return;
          link = saved['offer'] as String;
        } else {
          final pending = await engine.invite();
          if (!active()) return;
          link = pending.link;
          await _core.db.put('kv', _key(id), {
            'conn': pending.connection,
            'offer': link,
          });
          _slots[id] = pending.connection;
        }
        if (active()) {
          await _control(id, {'t': 'smpRoute', 'v': 1, 'offer': link});
        }
      } else {
        if (saved == null && msg['ready'] == true) {
          if (now() - (_lastProbe[id] ?? 0) > 1000) {
            _lastProbe[id] = now();
            await _control(id, {'t': 'smpRoute', 'v': 1});
          }
          return;
        }
        final link = msg['offer'];
        if (saved != null ||
            link is! String ||
            !link.startsWith('simplex:/invitation#')) {
          return;
        }
        final slot = await engine.join(link);
        if (!active()) return;
        await _core.db.put('kv', _key(id), {'conn': slot});
        _slots[id] = slot;
      }
      _lastSync = 0;
    } finally {
      _busy.remove(id);
    }
  }

  bool pending(Msg m, String id) {
    final sent = m['smpAt'];
    final at = sent is Map ? sent[id] : null;
    return at is int && now() >= at && now() - at < 3600000;
  }

  Future<void> _post(
    String id,
    Map<String, Object?> body, {
    Msg? message,
  }) async {
    final peer = _core.contactOf(id);
    if (peer == null || !available(id)) return;
    final packet = await _core.buildPacket(peer, body, true);
    if (!available(id) || !identical(peer, _core.contactOf(id))) return;
    if (message != null &&
        (message.unsent ||
            message.retryPaused ||
            message['manualRetryOnly'] == true ||
            !(message.undelivered?.contains(id) ?? false))) {
      return;
    }
    await _client!.send(_ready[id]!, 'M1.${b64(decodePacket(packet).payload)}');
    if (message != null &&
        !message.unsent &&
        (message.undelivered?.contains(id) ?? false)) {
      final old = message['smpAt'];
      message['smpAt'] = <String, Object?>{
        if (old is Map) ...old.cast<String, Object?>(),
        id: now(),
      };
      await _core.persistMsg(message);
    }
  }

  Future<void> _ack(String id, String mid) =>
      _post(id, {'t': 'smpReceipt', 'id': mid});

  Future<void> _delivered(String id, String mid) async {
    final m = _core.state.outbox[mid];
    if (m == null ||
        m.unsent ||
        !_core._canRelay(m) ||
        !(m.undelivered?.contains(id) ?? false)) {
      return;
    }
    m.undelivered = m.undelivered!.where((x) => x != id).toList();
    m.delivered = m.total - m.undelivered!.length;
    m['deliveryRoute'] = 'internet';
    m['viaInternet'] = true;
    if (m.undelivered!.isEmpty) {
      m.status = 'delivered';
      m.remove('smpAt');
    }
    await _core.persistMsg(m);
    _core.state.touch();
  }
}
