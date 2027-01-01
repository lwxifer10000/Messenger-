part of 'messenger_core.dart';

/// Wake deadlines for a single MobileFallback. Keep the receiver, sync and
/// route ownership in MobileFallback; this extension owns no extra timers.
extension _MobileMaintenance on MobileFallback {
  void _idleExit() {
    if (_idleQueued || !_background || !_maintain || offline) return;
    _idleQueued = true;
    Timer.run(() {
      _idleQueued = false;
      _processIdleExit();
    });
  }

  void _processIdleExit() {
    if (!_background || !_maintain || offline) return;
    for (final binding in _private.values) {
      binding.link.wakeNostr(recovery: true);
    }
    // Keep the background policy and any transport retry deadlines. Mark an
    // inbox pass even if a native query is still in flight.
    _notified = true;
    _lastInbox = _lastSync = _lastProbeScan = 0;
    _idleSweeps = 0;
    _resumeInbox();
    fire(sync());
  }

  void _visibility(Map<String, Object?> event) {
    final background = event['background'];
    if (_closed) return;
    final previousPower = _lowPower;
    if (event['lowPower'] is bool) _lowPower = event['lowPower'] == true;
    if (background is! bool || background == _background) {
      // Battery Saver can change without a visibility transition.
      if (_background && previousPower != _lowPower && enabled) {
        _scheduleMaintenance();
      }
      return;
    }
    _background = background;
    _core.xftp.checkVisibility();
    _idleSweeps = 0;
    if (!background) {
      _nextContactSnapshot = 0;
      _lastProbeScan = 0;
      _resumeInbox();
      for (final binding in _private.values) {
        binding.link.wakeNostr(recovery: true);
      }
    }
    if (!enabled) {
      if (_privateAllowed) {
        _watch();
        if (!background) fire(sync());
      }
      return;
    }
    _watch();
    if (background) {
      // Flush the last foreground inbox/outbox race before idle backoff.
      if (_core.state.settings.backgroundRelay && !offline && _pendingTraffic) {
        _notified = true;
        _lastSync = 0;
        fire(sync());
      }
      return;
    }
    // Even a short absence can swallow the native activity event. Queue an
    // inbox pass, including if sync is currently awaiting a native command.
    _notified = true;
    final away = event['awayMs'];
    if (away is int && away >= 15000) {
      // Android reports route changes independently. On a healthy route a
      // foreground transition should not tear down every SMP subscription.
      final cutoff =
          _retryClock.elapsedMilliseconds -
          _sampler.freshnessMs(
            _lanes.values.fold<int>(0, (n, l) => n + l.length),
            _core.tm('smpHealth'),
          );
      final recent = <int>{
        for (final entry in _observedAt.entries)
          if (entry.value >= cutoff && _subscriptions[entry.key] == true)
            entry.key.$1,
      };
      if (failed ||
          offline ||
          _reported != _epoch ||
          _client?.running != true ||
          _receiver == null ||
          suspended != 0 ||
          _deferredRebind ||
          _ready.isEmpty ||
          !_ready.values.every(
            (peer) =>
                recent.contains(peer) ||
                _subscriptions.entries.any((e) => e.key.$1 == peer && e.value),
          )) {
        _network();
        return;
      }
      // Expired positive evidence is a reason for a targeted probe,
      // not for resetting every active subscription.
      for (final entry in _ready.entries) {
        if (!recent.contains(entry.value) && _recentChecks.length < 512) {
          _recentChecks[entry.key] = _retryClock.elapsedMilliseconds + 45000;
        }
      }
      _lastSync = 0;
      _nextHealth = 0;
    }
    fire(sync());
  }

  void _watch() {
    _scheduleMaintenance();
    _core.state.touch();
  }

  void _observeWake() {
    final clock = _retryClock.elapsedMilliseconds;
    if (!_background || _interactive || _receiver == null ||
        _receipts.isNotEmpty || _negotiating || _hasWork) {
      _idleStart = _idleEvents = 0;
      return;
    }
    if (_idleEvents++ == 0) _idleStart = clock;
    final elapsed = clock - _idleStart;
    if (elapsed < 60000) return;
    if (_idleEvents * 1000 > elapsed) _warningUntil = clock + 120000;
    _idleEvents = 0;
  }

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
      final quota = _quotaUntil[entry.key.$1] ?? 0;
      final due = receipt.item == null ? max(quota, receipt.next) : receipt.next;
      wait = min(wait, due - time);
      if (wait <= tick) return tick;
    }
    for (final m in _core.state.outbox.values) {
      if (!_automatic(m)) continue;
      for (final id in m.undelivered?.whereType<String>() ?? const <String>[]) {
        if (!selected(id)) continue;
        final at = _value(m, 'smpAt', id);
        // No new submission is legal during operator backoff. Preserve
        // checks of live native uploads and allow every other peer to wake.
        final quota = max(_quotaUntil[id] ?? 0, _capacityUntil[id] ?? 0);
        if (quota > time && (_value(m, 'smpItems', id) ?? 0) <= 0) {
          wait = min(wait, quota - time);
          if (wait <= tick) return tick;
          continue;
        }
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
    // After an SMP failure with Tor already running, sync() would return
    // before contacting the engine until _retryAt. Skip only those empty
    // background ticks. A route change clears _retryAt and reschedules.
    final cooling = _background && enabled && !offline && _torPort != null &&
        _retryAt > clock + interval && !_deferredRebind && !_autoConsent &&
        !_pendingTraffic && _pendingInbox.isEmpty && _volatileInbox.isEmpty;
    if (cooling) interval = _retryAt - clock;
    if (_timer?.isActive == true && (cooling
        ? _nextTick == _retryAt
        : _interval == interval ||
            (_deferredRebind && _nextTick > clock && _nextTick <= clock + interval &&
                _interval <= normal))) {
      return;
    }
    _timer?.cancel();
    _interval = interval;
    _nextTick = clock + interval;
    void wake() {
      // A periodic timer still has a scheduled next wake. Retaining its
      // deadline prevents needless rearming when a network rebind arrives.
      _nextTick = cooling ? 0 : _retryClock.elapsedMilliseconds + interval;
      _timerWakes++;
      _observeWake();
      _extraPages = 0;
      // Restore ordinary maintenance even if another poll owns the engine.
      if (cooling) _scheduleMaintenance();
      fire(sync());
    }
    final delay = Duration(milliseconds: interval);
    _timer = cooling ? Timer(delay, wake) : Timer.periodic(delay, (_) => wake());
  }
}
