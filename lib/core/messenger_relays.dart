part of 'messenger_core.dart';

extension _AutoRelays on _Base {
  // A compiled SMP adapter is not an active SMP account. Keep public
  // relays opt-in for this build and never switch on an SMP outage.
  bool get _directDelivery => mesh.isNative && !state.settings.maximum &&
      (!mobile.supported || (state.settings['publicRelays'] == true &&
          !mobile._enabled && !mobile.allOff && mobile._disabling == null));

  bool get _relayNetwork =>
      !_delivery.closed &&
      !_suspendTraffic &&
      state.ready &&
      !state.devCrypto &&
      !state.insecureStorage &&
      _directDelivery &&
      state.settings['publicRelays'] != false &&
      !internet.radioOnly &&
      internet.validated &&
      const {
        InternetPath.wifi,
        InternetPath.mobile,
        InternetPath.vpn,
        InternetPath.other,
      }.contains(internet.path);

  void _scheduleRelays() {
    if (_relayTimer != null || _delivery.closed) return;
    if (_relayMembers.isEmpty && !_relayNetwork &&
        _callMembers.isEmpty && !_callNetwork) {
      return;
    }
    _relayTimer = Timer(const Duration(milliseconds: 300), () {
      _relayTimer = null;
      fire(_syncRelays());
      fire(_syncCallBuses());
    });
  }

  // Separate consent, topics and receive path. These sockets cannot be
  // selected by chat, files, presence, or message acknowledgements.
  bool get _callNetwork =>
      state.settings['callRelay198'] == true && !state.settings.maximum &&
      !mobile._tor && mobile.enabled && !_delivery.closed && !_suspendTraffic &&
      state.ready && !state.devCrypto && !state.insecureStorage &&
      !internet.radioOnly && internet.validated && internet.path != InternetPath.none;

  bool _callMember(String id) =>
      _callNetwork && mobile._known(id) && rtc.options(id) != null &&
      !state.hidesChat(id) && contactOf(id)?.identityVerified == true;

  void _stopCallBuses() {
    _callEpoch++;
    _callMembers.clear();
    final old = _callBuses.toList();
    _callBuses.clear();
    for (final bus in old) {
      bus.close();
    }
  }

  Future<void> _syncCallBuses() async {
    if (!_callNetwork) {
      if (_callMembers.isNotEmpty) _stopCallBuses();
      return;
    }
    final next = <String, (Contact, String)>{};
    for (final id in state.contacts.keys) {
      if (!_callMember(id)) continue;
      final peer = contactOf(id)!;
      next[id] = (peer, peer.ik!);
    }
    if (next.length == _callMembers.length &&
        next.entries.every((e) => _callMembers[e.key] == e.value)) {
      return;
    }
    _stopCallBuses();
    _callMembers.addAll(next);
    final epoch = _callEpoch;
    final contacts = <RelayContact>[];
    for (final entry in next.entries) {
      final id = entry.key;
      final (peer, ik) = entry.value;
      bool valid() => epoch == _callEpoch && _callMember(id) &&
          identical(peer, contactOf(id)) && ik == peer.ik;
      if (!valid()) continue;
      try {
        final mine = me.tag, other = tagOf(peer);
        final first = hex(mine).compareTo(hex(other)) < 0;
        final key = await mesh.signalProof(unb64(ik),
            utf8('Messenger/call-relay/v1/verified-pair'),
            first ? mine : other, first ? other : mine);
        if (!valid() || key.length != 32) continue;
        contacts.add(RelayContact(id, key, first, valid, (link, payload) async {
          if (!valid() || !link.connected || payload.length > 32768) return;
          enqueue(() async {
            if (!valid() || !link.connected) return;
            final r = await mesh.signalOpen(payload);
            if (!valid() || !link.connected || b64(r.ik) != ik ||
                r.tag != hex(tagOf(peer))) {
              return;
            }
            final frame = jsonDecode(unutf8(r.plaintext));
            if (frame is Map<String, dynamic> && frame['t'] == 'rtcCall') {
              await rtc._receive(id, frame, fromBus: true);
            }
          });
          await queue;
        }));
      } catch (_) {
        // Retry only on the next maintenance cycle.
      }
    }
    if (epoch != _callEpoch || !_callNetwork || contacts.isEmpty) return;
    for (final url in relayServers) {
      final bus = RelayBus(url, relayDial ?? publicRelay, contacts, (_) {
        if (epoch == _callEpoch && !_delivery.closed) state.touch();
      });
      _callBuses.add(bus);
      bus.start();
    }
  }

  void _stopRelays() {
    _stopCallBuses();
    _relayTimer?.cancel();
    _relayTimer = null;
    _relayEpoch++;
    _relayMembers.clear();
    final buses = _buses.toList();
    _buses.clear();
    for (final bus in buses) {
      bus.close();
    }
  }

  Future<void> _syncRelays() async {
    if (!_relayNetwork) {
      if (_relayMembers.isNotEmpty) _stopRelays();
      return;
    }
    final members = <String, (Contact, String)>{};
    for (final id in state.contacts.keys.toList()) {
      final peer = contactOf(id);
      if (peer != null &&
          peer.identityVerified &&
          consented(peer) &&
          peer.ik != null) {
        members[id] = (peer, peer.ik!);
      }
    }
    if (members.length == _relayMembers.length &&
        members.entries.every((e) => _relayMembers[e.key] == e.value)) {
      return;
    }
    _stopRelays();
    _relayMembers.addAll(members);
    final epoch = _relayEpoch;
    final session = _delivery;
    final contacts = <RelayContact>[];
    for (final entry in members.entries) {
      final id = entry.key;
      final (peer, ik) = entry.value;
      bool allowed() =>
          _relayEpoch == epoch &&
          _relayNetwork &&
          identical(contactOf(id), peer) &&
          peer.ik == ik &&
          peer.identityVerified &&
          consented(peer);
      if (!allowed()) continue;
      try {
        final mine = me.tag, theirs = tagOf(peer);
        final first = hex(mine).compareTo(hex(theirs)) < 0;
        final key = await mesh.signalProof(
          unb64(ik),
          utf8('Messenger/relay/v1/verified-pair'),
          first ? mine : theirs,
          first ? theirs : mine,
        );
        if (!allowed() || key.length != 32) continue;
        contacts.add(
          RelayContact(
            id,
            key,
            first,
            allowed,
            (link, payload) => _acceptSealed(peer, ik, link, payload),
          ),
        );
      } catch (_) {
        // Retry unavailable key material on the next maintenance pass.
      }
    }
    if (epoch != _relayEpoch || !_relayNetwork || contacts.isEmpty) return;
    for (final server in relayServers) {
      final bus = RelayBus(server, relayDial ?? publicRelay, contacts, (link) {
        if (!link.connected) session.peerLost(link);
        if (session.closed || epoch != _relayEpoch) return;
        state.touch();
        if (link.connected) {
          resendFor(link.contact.id);
          fire(_sendReads(link.contact.id));
          _resumeRadioAttempts();
        }
      });
      _buses.add(bus);
      bus.start();
    }
  }

  RelayPeer? _relayFor(String id, [Set<Object>? used]) {
    if (!_relayNetwork) return null;
    RelayPeer? fallback;
    for (final bus in _buses) {
      final link = bus.peers[id];
      if (link != null && link.connected && !(used?.contains(link) ?? false)) {
        if (!link.degraded) return link;
        fallback ??= link;
      }
    }
    return fallback;
  }
}
