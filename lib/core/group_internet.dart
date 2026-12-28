part of 'messenger_core.dart';

class _GroupLink {
  RtcLink? rtc;
  int revision = 0, attempt = -30000, attempts = 0, openedAt = 0;
  bool open = false, answered = false;
  void close() {
    final old = rtc;
    rtc = null;
    open = false;
    answered = false;
    if (old != null) fire(old.close());
  }
}

extension _GroupTransport on GroupCalls {
  void _clearProposal(_Room r) {
    r.proposalTimer?.cancel();
    r.candidate = null;
    r.proposal = null;
    r.proposedIdentity = null;
    r.proposedConfig = null;
    r.approvals.clear();
  }

  void _propose(_Room r, String id, String token) {
    r.candidate = id;
    r.proposal = token;
    r.proposedIdentity = _core.contactOf(id)?.ik;
    r.proposedConfig = _core.rtc.options(id);
    if (r.host) r.approvals.add(r.self);
    r.proposalTimer = Timer(const Duration(seconds: 30), () {
      if (_room == r && r.proposal == token) fire(answerAddition(false));
    });
    _changed(r);
  }

  bool _sameCandidate(_Room r, String peer) =>
      r.candidate == peer &&
      r.proposedIdentity == _core.contactOf(peer)?.ik &&
      (!r.online || identical(r.proposedConfig, _core.rtc.options(peer))) &&
      eligible(r.group, peer, online: r.online);

  void _admission(_Room r, String from, Map m) {
    final peer = m['peer'], token = m['proposal'];
    if (peer is! String ||
        token is! String ||
        !RegExp(r'^[a-f0-9]{32}$').hasMatch(token) ||
        r.members.length != 3 ||
        r.members.contains(peer) ||
        r.peers.length != 2 ||
        !r.live) {
      return;
    }
    if (m['a'] == 'propose' && from == r.members.first && candidate == null) {
      if (requested ||
          !r.complete ||
          !eligible(r.group, peer, online: r.online)) {
        fire(_send(r, from, 'refuse', {'peer': peer, 'proposal': token}));
      } else {
        _propose(r, peer, token);
      }
      return;
    }
    if (r.proposal != token || peer != candidate) return;
    if (m['a'] == 'refuse') {
      _clearProposal(r);
      _changed(r);
    } else if (r.host &&
        m['a'] == 'admit' &&
        r.complete &&
        _valid(r) &&
        eligible(r.group, peer, online: r.online)) {
      r.approvals.add(from);
      if (r.peers.every(r.approvals.contains)) _append(r, peer);
    }
  }

  void _append(_Room r, String peer) {
    // Both the host and every existing member approved this exact addition.
    // Re-check the route when the last response or expansion arrives.
    if (!approvedAddition || !_sameCandidate(r, peer) || !_valid(r)) {
      if (r.host) {
        fire(answerAddition(false));
      } else {
        leave();
      }
      return;
    }
    r.extensionId = r.proposal;
    _clearProposal(r);
    stopRecording();
    r.members.add(peer);
    r.peers.add(peer);
    r.identities[peer] = _core.contactOf(peer)?.ik;
    r.configs[peer] = _core.rtc.options(peer);
    if (r.online && r.configs[peer]?.direct == true) {
      r.directApproved.add(peer);
    }
    r.last[peer] = r.addedAt = r.clock.elapsedMilliseconds;
    if (r.host) {
      for (final p in r.peers) {
        fire(
          _send(r, p, p == peer ? 'invite' : 'expand', {
            'proposal': r.extensionId,
          }),
        );
      }
    }
    _joinKey(r, peer);
    _changed(r);
  }

  bool _leader(_Room r, String peer) =>
      r.members.indexOf(r.self) < r.members.indexOf(peer);
  void _checkLink(_Room r, String peer) {
    if (!r.joined || !r.routeApproved(peer)) return;
    final l = r.links.putIfAbsent(peer, _GroupLink.new);
    final ms = r.clock.elapsedMilliseconds;
    if (l.open) {
      if (!r.live) return;
      // Local traffic must not mask a dead standby WebRTC channel.
      final progress = r.routes[peer]?.net.confirmed ?? r.last[peer] ?? 0;
      if (ms - l.openedAt < 9000 || ms - progress < 8000) return;
      l.close();
      stopRecording();
      _changed(r);
    }
    if (!_core.rtc.available(peer)) return;
    if (ms - l.attempt <
        (l.rtc != null
            ? 16500
            : [0, 2500, 5000, 10000][l.attempts.clamp(0, 3)])) {
      return;
    }
    if (_leader(r, peer)) {
      _negotiateGroup(r, peer, l, l.revision + 1, null);
    } else if (l.revision > 0) {
      l.attempt = ms;
      l.attempts++;
      fire(_send(r, peer, 'ice', {'rev': l.revision, 'retry': true}));
    }
  }

  void _ice(_Room r, String peer, Map m) {
    if (!r.received.containsKey(peer) || !r.routeApproved(peer)) return;
    final direct = r.configs[peer]?.direct == true;
    final rev = m['rev'], sdp = m['sdp'];
    if (rev is! int || rev <= 0 || rev > 2147483647) return;
    final l = r.links.putIfAbsent(peer, _GroupLink.new);
    if (_leader(r, peer)) {
      if (rev != l.revision) return;
      if (m['retry'] == true) {
        if (r.clock.elapsedMilliseconds - l.attempt >= 3000) {
          l.close();
          stopRecording();
          _changed(r);
          _checkLink(r, peer);
        }
        return;
      }
      final link = l.rtc;
      if (link == null || l.answered || !validRtcSdp(sdp, adaptive: true, direct: direct)) {
        return;
      }
      l.answered = true;
      fire(
        link.answer(sdp as String).catchError((Object e) {
          if (l.rtc == link) {
            l.close();
            _changed(r);
          }
        }),
      );
    } else if (rev > l.revision && validRtcSdp(sdp, adaptive: true, direct: direct)) {
      _negotiateGroup(r, peer, l, rev, sdp as String);
    }
  }

  void _negotiateGroup(
    _Room r,
    String peer,
    _GroupLink l,
    int rev,
    String? offer,
  ) {
    if (!_valid(r) ||
        !r.joined ||
        !r.routeApproved(peer) ||
        !_core.rtc.available(peer) ||
        (!r.online && !_adaptive(r, peer))) {
      return;
    }
    final path = r.routes[peer]?.net;
    if (path != null) {
      path.confirmed = -10000;
      path.challenge = null;
    }
    if (l.open) stopRecording();
    l.close();
    l.revision = rev;
    l.attempt = r.clock.elapsedMilliseconds;
    l.attempts++;
    final link = l.rtc = _core.mesh.isNative
        ? AndroidRtcLink.group()
        : _core.rtc._create!();
    bool current() =>
        l.rtc == link &&
        _valid(r) &&
        r.links[peer] == l &&
        (r.online || _adaptive(r, peer));
    void state(bool open) {
      if (!current()) return;
      if (open) {
        l.open = true;
        l.openedAt = r.clock.elapsedMilliseconds;
        l.attempts = 0;
        r.last.putIfAbsent(peer, () => l.openedAt);
      } else {
        l.close();
        stopRecording();
      }
      _changed(r);
    }

    fire(() async {
      try {
        final sdp = await link
            .start(r.configs[peer]!, offer, (bytes) {
              if (current() && l.open) fire(media(peer, bytes, online: true));
            }, state)
            .timeout(const Duration(seconds: 12));
        if (!current()) return;
        if (!validRtcSdp(sdp, adaptive: true, direct: r.configs[peer]?.direct == true)) {
          state(false);
          return;
        }
        await _send(r, peer, 'ice', {'rev': rev, 'sdp': sdp});
      } catch (e) {
        diagLog('group negotiation failed ${e.runtimeType}');
        state(false);
      }
    }());
  }
}
