part of 'messenger_core.dart';

/// The native grant has the same lifetime. No URI, picker token or plaintext
/// is written here. This local record is excluded from archive and restore.
class XftpSource {
  static const root = 'xfSource231';
  static const lifetime = 7 * 24 * 3600000;

  static bool matches(Object? data, String self, String peer, String? identity, int time) {
    if (data is! Map || identity == null || identity.isEmpty || data['self'] != self ||
        data['peer'] != peer || data['identity'] != identity) {
      return false;
    }
    final created = data['created'];
    return created is int && created > 0 && created <= time && time - created < lifetime;
  }
}

extension _SourceRecovery on XftpTransfers {
  bool get _canRestart => !_core._delivery.closed && _core.state.ready &&
      !_core._suspendTraffic && !_core.state.settings.maximum &&
      !_core.state.lockedCall && !_mobile._background && !_mobile.offline &&
      _core.state.call == null && !_core.groupCalls.busy &&
      foregroundUnlocked?.call() == true;

  Future<bool> _pauseSource(String id, String token, bool pause) async {
    return await documentChannel.invokeMethod<bool>('xftpPause',
        {'id': id, 'token': token, 'pause': pause}) == true;
  }

  void _markPaused(String id, String peer, bool paused) {
    _resumeRequests.remove(id);
    if (paused) {
      _remainingSources?.remove(id);
      _pausedSources[id] = peer;
    } else {
      _pausedSources.remove(id);
    }
    _core.state.touch();
  }

  void _deferSource(String id) {
    if (_pausedSources.containsKey(id)) return;
    // If the initial scan has not run yet, the encrypted grant index already
    // contains this ID. Otherwise add it back once and let normal sync drive it.
    _remainingSources?.add(id);
    _nextSourceCheck = 0;
  }

  Future<void> _forgetSource(String id) async {
    final db = _core.dbOrNull;
    _remainingSources?.remove(id);
    _resumeRequests.remove(id);
    if (_pausedSources.remove(id) != null) _core.state.touch();
    try {
      await documentChannel.invokeMethod<bool>('xftpForget', {'id': id});
    } catch (_) {
      // A revoked grant already prevents reopening. Native expiry is independent.
    }
    try {
      await db?.del('kv', '${XftpSource.root}/$id');
    } catch (_) {
      // A leftover index cannot restore a revoked permission.
    }
  }

  Future<bool> _retainSource(String peer, String id, String token, bool Function() current) async {
    final identity = _core.contactOf(peer)?.ik;
    final db = _core.db;
    if (identity == null || !current()) return false;
    try {
      final retained = await documentChannel.invokeMethod<bool>('xftpRetain',
          {'id': id, 'token': token});
      if (retained != true) return false;
      if (current()) {
        await db.put('kv', '${XftpSource.root}/$id', {
          'self': _core.me.id, 'peer': peer, 'identity': identity, 'created': now(),
        });
        if (current()) return true;
      }
    } catch (_) {
      // Some providers offer transient reads only. Keep manual resume.
    }
    await _forgetSource(id);
    return false;
  }

  // At most one scan per unlocked session. Reuse normal Tor sync events
  // for deferred peers. No background timer or automatic replay of a send.
  void _tryRestart() {
    if (_checkingSources || _remainingSources?.isEmpty == true ||
        _clock.elapsedMilliseconds < _nextSourceCheck ||
        !_canRestart || _series.isNotEmpty || _core.documents.busy) {
      return;
    }
    _checkingSources = true;
    _nextSourceCheck = _clock.elapsedMilliseconds + 15000;
    fire(_restartSources().whenComplete(() {
      _checkingSources = false;
      // A quick unlock or explicit tap can race the previous pick's discard.
      if (_nextSourceCheck == 0 && _canRestart) _tryRestart();
    }));
  }

  Future<void> _restartSources() async {
    final session = _core._delivery;
    final db = _core.db;
    bool valid() => !session.closed && _canRestart;
    if (_remainingSources == null) {
      final keys = await db.keysByPrefix('kv', XftpSource.root);
      if (!valid()) return;
      _remainingSources = keys.map((k) => k.split('/').last).where(xftpId.hasMatch).toSet();
    }
    final todo = _remainingSources!;
    for (final id in todo.toList()) {
      if (!valid() || _series.isNotEmpty || _core.documents.busy) return;
      final data = await db.get('kv', '${XftpSource.root}/$id');
      final peer = data is Map ? data['peer'] : null;
      if (!valid()) return;
      if (!todo.contains(id)) continue;
      if (peer is! String || !XftpSource.matches(data, _core.me.id, peer,
          _core.contactOf(peer)?.ik, now())) {
        await _forgetSource(id);
        continue;
      }
      final chat = _core.chatOf(peer);
      bool eligible() => valid() && chat != null && !chat.vaultHidden && !chat.excluded &&
          identical(chat, _core.chatOf(peer)) && available(peer);
      if (!eligible()) continue;
      final raw = await db.get('messages', id);
      if (!eligible() || !todo.contains(id)) return;
      final row = raw is Map ? Msg(_core.state.map(Map<String, Object?>.from(raw))) : null;
      final first = row == null ? null : XftpPart.fromRow(row);
      if (!eligible() || !todo.contains(id)) return;
      if (row == null || first == null || first.index != 0 || first.id != id ||
          !first.matchesRow(row, peer, true) || row['xfPlan229'] != true ||
          row['xfDetached'] == true) {
        await _forgetSource(id);
        continue;
      }
      final plan = XftpCheckpoint.read(await db.get('kv', XftpCheckpoint.key(first)), peer, first);
      if (!eligible() || !todo.contains(id)) return;
      if (plan == null || plan.attempted == first.count) {
        await _forgetSource(id);
        continue;
      }
      if (_series.isNotEmpty || _core.documents.busy) return;
      final explicit = _resumeRequests.contains(id);
      Object? access;
      try {
        access = await documentChannel.invokeMethod<Object?>('xftpReopen',
            {'id': id, 'size': first.total, if (explicit) 'explicit': true});
      } catch (_) {
        // A foreground picker has priority. Retry on a later sync.
        continue;
      }
      if (access is! String || access.isEmpty) {
        if (!eligible() || !todo.contains(id)) return;
        if (access is Map && access['paused'] == true) {
          _markPaused(id, peer, true);
        } else if (access == null) {
          await _forgetSource(id);
        }
        continue;
      }
      final token = access;
      if (!eligible() || !todo.contains(id)) {
        await _core.documents.discard(token);
        return;
      }
      if (explicit) {
        var cleared = false;
        try {
          cleared = await _pauseSource(id, token, false);
        } catch (_) {
          // A lost response cannot be treated as permission to submit.
        }
        if (!cleared || !eligible() || !todo.contains(id)) {
          if (!session.closed && todo.contains(id)) {
            _markPaused(id, peer, true);
            try {
              await _pauseSource(id, token, true);
            } catch (_) {
              await _forgetSource(id);
            }
          }
          await _core.documents.discard(token);
          return;
        }
        _markPaused(id, peer, false);
      }
      todo.remove(id);
      final work = XftpQueue(first.count, eligible, _core.state.touch);
      _automatic = work;
      _core.state.addListener(checkVisibility);
      try {
        if (_core.state.msgs(peer) == null) _core.state.messages[peer] = _core.state.list<Msg>();
        _core.state.touch();
        await send(peer, first.name, first.total, token, queue: work, resume: row, automatic: true);
      } catch (error) {
        if (!session.closed && error is SxException &&
            const {'xftpWrongSource', 'xftpIncomplete'}.contains(error.code)) {
          await _forgetSource(id);
        }
        // Ambiguous submission or a changed source needs explicit review.
      } finally {
        _core.state.removeListener(checkVisibility);
        if (identical(_automatic, work)) _automatic = null;
        if (!session.closed) _core.state.touch();
      }
    }
  }
}
