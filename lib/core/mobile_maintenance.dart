part of 'messenger_core.dart';

/// Wake deadlines for a single MobileFallback. Keep the receiver, sync and
/// route ownership in MobileFallback; this extension owns no extra timers.
extension _MobileMaintenance on MobileFallback {
  int _nextBackground(int time) {
    final tick = _core.tm('smpBackground');
    if (_core.state.call != null || _core.groupCalls.busy ||
        _retryReply.isNotEmpty || _busy.isNotEmpty) {
      return tick;
    }
    var wait = MobileFallback.quietSweep(tick, _idleSweeps,
        lowPower: _lowPower && !_pendingTraffic, busy: _interactive);
    // Keep an idle sweep inside the existing proxy freshness window.
    // The timer is relative to the last check, not the last SMP notification.
    if (_tor && _verifiedTorEpoch == _epoch && _nextTorCheck > 0) {
      final remaining = _nextTorCheck - _retryClock.elapsedMilliseconds;
      // Avoid a second idle snapshot just after the first 8 s sweep.
      // Keep at least 1.5 s of margin before proxy freshness expires.
      final slack = _interactive ? 2000 : 4500;
      wait = min(wait, max(tick, remaining + slack));
    }
    for (final entry in _receipts.entries) {
      final receipt = entry.value;
      if (receipt.working) return tick;
      if (!available(entry.key.$1)) continue;
      wait = min(wait, receipt.next - time);
      if (wait <= tick) return tick;
    }
    for (final m in _core.state.outbox.values) {
      if (!_automatic(m)) continue;
      for (final id in m.undelivered?.whereType<String>() ?? const <String>[]) {
        if (!selected(id)) continue;
        final at = _value(m, 'smpAt', id);
        if (at == null &&
            (m['privateSubmission'] == PrivateRoute.nostr.name ||
                _value(m, 'nostrGroupAt', id) != null)) {
          final remaining = _privateDelay(id, m);
          if (remaining > tick) {
            wait = min(wait, remaining);
            continue;
          }
        }
        if (at == null || at > time || _value(m, 'smpItems', id) != 0) {
          return tick;
        }
        final check = _askedReceipt[(id, m.id)];
        final expiry = at + 3600000;
        if (!MobileFallback.receiptWindow(at, time)) continue;
        final due = check == null
            ? at + _core.tm('smpReceiptCheck')
            : check.tries < 5
            ? min(check.next, expiry)
            : expiry;
        wait = min(wait, due - time);
        if (wait <= tick) return tick;
      }
    }
    return wait;
  }

  void _scheduleMaintenance() {
    if (!_maintain || _offlineIdle) {
      _timer?.cancel();
      return;
    }
    // A native activity notification still wakes sync immediately. Idle
    // maintenance need not wake up twice just to skip the inbox check.
    final idle =
        (_background || _receipts.isEmpty) &&
        (_background || !_hasWork) &&
        (_invites.isEmpty ||
            (_background &&
                _receiver != null &&
                _invites.values.every((row) => row['peer'] == null))) &&
        _retryReply.isEmpty;
    // A captive or unvalidated default route cannot deliver an SMP upload.
    // Android's validated route callback immediately reschedules and syncs.
    final clock = _retryClock.elapsedMilliseconds;
    final normal = !enabled
        ? (_background
              ? (_tor || _hasWork ? 8000 : 15000)
              : (_profile == SecurityProfile.performance && _hasWork
                    ? 1000
                    : 2000))
        : offline
        ? max(10000, _core.tm('smpBackground'))
        : _tor && _torPort == null
        ? MobileFallback.torPollDelay(_retryAt, _retryClock.elapsedMilliseconds,
            starting: _fastBootstrap && _syncFailures <= 2)
        : _background
        ? idle && _receiver != null && !failed && suspended == 0
              ? _nextBackground(now())
              : _core.tm('smpBackground')
        : _receiver == null
        ? MobileFallback.fallbackInterval(_core.tm('smpPoll'), _quietPolls,
            urgent: !idle || _interactive || (_changingNetwork && _deferredRebind))
        : _invites.values.any((row) => row['peer'] != null) ||
            _retryReply.isNotEmpty || _negotiating
        ? 500
        : idle ? (_calm >= 8 && suspended == 0 && !_interactive ? 3500 : 2000) : 1000;
    // A trailing rebind and an upload review must not sleep through the
    // longer idle interval. Keep an earlier wake when deadlines converge.
    var interval = normal;
    if (enabled && !offline && _torPort != null && _deferredRebind &&
        _rebindAfter != null && _rebindAfter! > clock) {
      interval = min(interval, max(150, _rebindAfter! - clock));
    }
    if (_timer?.isActive == true && (_interval == interval ||
        (_deferredRebind && _nextTick > clock && _nextTick <= clock + interval &&
            _interval <= normal))) {
      return;
    }
    _timer?.cancel();
    _interval = interval;
    _nextTick = clock + interval;
    _timer = Timer.periodic(Duration(milliseconds: interval), (_) {
      _nextTick = 0;
      _timerWakes++;
      _observeWake();
      _extraPages = 0;
      fire(sync());
    });
  }
}
