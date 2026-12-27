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
    if (_relayMembers.isEmpty && !_relayNetwork) return;
    _relayTimer = Timer(const Duration(milliseconds: 300), () {
      _relayTimer = null;
      fire(_syncRelays());
    });
  }

  void _stopRelays() {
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
