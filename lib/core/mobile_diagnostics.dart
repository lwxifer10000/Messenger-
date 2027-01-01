part of 'messenger_core.dart';

/// Anonymous, bounded process-lifetime samples of the existing successful
/// network recovery measurement. It owns no timer, route, or peer identifier.
class RouteRecoveryDiagnostics {
  int _count = 0, _totalMs = 0, _maxMs = 0;

  void observe(int elapsedMs) {
    if (elapsedMs < 0 || elapsedMs > 86400000 || _count >= 1000000) return;
    _count++;
    _totalMs += elapsedMs;
    if (elapsedMs > _maxMs) _maxMs = elapsedMs;
  }

  Map<String, int> snapshot() => {
    'routeRecoverySamples': _count,
    if (_count > 0) 'routeRecoveryMeanMs': (_totalMs / _count).round(),
    if (_count > 0) 'routeRecoveryMaxMs': _maxMs,
  };
}

/// Only established diagnostic reason codes are exported. Unrecognised
/// future values aggregate under "other" and are never copied as free text.
Map<String, int> diagnosticDelayBreakdown(Map<String, int> counts) {
  const allowed = {
    'file213', 'paused213', 'rtcOffline', 'torPending', 'smpCapacity229',
    'queued213', 'upload213', 'lateProof230', 'smpProofWait229', 'receipt213',
    'monitorOff', 'trust212', 'join212', 'quota212', 'd209Suspended',
    'net_retry', 'routeWaiting', 'pair212',
  };
  final result = <String, int>{};
  for (final entry in counts.entries) {
    if (entry.value <= 0) continue;
    final key = allowed.contains(entry.key) ? entry.key : 'other';
    result.update(key, (n) => n + entry.value, ifAbsent: () => entry.value);
  }
  return result;
}

extension _MobileDiagnostics on MobileFallback {
  // Snapshot of the first unresolved stage. Never send a presence probe
  // or infer that the recipient is online from a healthy local subscription.
  String get _deliveryStage {
    if (!enabled) return 'disabled';
    if (offline) return 'network';
    if (_tor && !torReady) return 'tor';
    if (_client?.running != true) return 'engine';
    if (_pendingInbox.isNotEmpty || _volatileInbox.isNotEmpty) return 'storage';
    final pending = <String>{
      for (final m in _core.state.outbox.values)
        if (_automatic(m)) ...?m.undelivered?.whereType<String>().where(selected),
    };
    if (pending.any((id) => !paired(id))) return 'association';
    if (pending.any(_suspended)) return 'subscription';
    if (pending.any(contactFailed)) return 'transport';
    if (pending.any(blockedFor)) return 'quota';
    if (_core.state.outbox.values.any((m) => _automatic(m) &&
        (m.undelivered?.whereType<String>().any((id) =>
            selected(id) && _value(m, 'smpItems', id) == null) ?? false))) {
      return 'queued';
    }
    if (pending.isNotEmpty) return 'awaitingReceipt';
    if (_retryJoin.isNotEmpty || _retryReply.isNotEmpty) return 'handshake';
    return failed ? 'transport' : 'idle';
  }

  // Count each visible delayed message once, even in a group. Diagnostic
  // reads never send a probe, unpause a row or reveal a hidden conversation.
  Map<String, int> _delayReasons() {
    final counts = <String, int>{};
    final threshold = now() - 30000;
    for (final m in _core.state.visibleOutbox) {
      if (m.ts <= 0 || m.ts > threshold || m.privateSubmitted) continue;
      final id = m.undelivered?.whereType<String>().where(selected).firstOrNull;
      if (id == null) continue;
      final reason = pendingReason(id, m);
      counts.update(reason, (n) => n + 1, ifAbsent: () => 1);
    }
    return counts;
  }

  String _deliveryReport() {
    int age(int ts) => ts == 0 ? -1 : max(0, (now() - ts) ~/ 1000);
    final delayed = diagnosticDelayBreakdown(delayedMessages);
    return [
      'transport=${_core.internet.path.name} validated=${_core.internet.validated} background=$_background',
      'simplex=$enabled running=${_client?.running == true} radioOnly=${_core.internet.radioOnly} failed=$failed',
      'syncStage=$_syncStage failure=$_syncError proxyVerified=$privateTorReady unsupportedBridge=$unsupportedBridge',
      'lastSubmit=$_lastSubmit receiptAgeSeconds=${age(_lastProof)} blockedPeers=${_quotaUntil.values.where((t) => t > now()).length}',
      'path211=$deliveryStage lowPower=$_lowPower suspended=$suspended pendingJoins=${_retryJoin.length} pendingReplay=${_pendingInbox.length}',
      'fileChecks=${_core.xftp._timers.length} fileBackoffs=${_core.xftp._failures.length} fileOffline=${_core.xftp._parked.length}',
      'oldestWaitingSeconds=${oldestWaitingSeconds ?? -1} receiptDeferrals=$receiptDeferrals routeReadyMs=${lastRouteReadyMs ?? -1}',
      'delayed30s=${delayed.values.fold<int>(0, (n, v) => n + v)} recoveredProofs=$recoveredReceipts',
      for (final entry in delayed.entries) 'delayReason.${entry.key}=${entry.value}',
      for (final entry in _routeRecovery.snapshot().entries) '${entry.key}=${entry.value}',
      'successfulPollAgeSeconds=${syncAgeSeconds ?? -1}',
      'timerWakes=$_timerWakes nativeWakes=$_nativeWakes intervalMs=$_interval frequentIdleWakes=$frequentWakes',
      'recentPeerProofs=${_proof209.keys.where(confirmedRecently).length} localRepairs=$_localRepairs209',
      'joining=${_invites.values.where((r) => r['peer'] != null).length} missingRoutes=${_missingRoute.length} pendingReplies=${_retryReply.length}',
      'torReady=$torReady smpTransport=${actualSmpTransport?.name ?? "none"} bridge=${activeBridge ?? "none"} onionService=$onionAvailable',
      'onionAttempts=$_onionAttempts onionConfirmed=$_onionConfirmed onionFallbacks=$_onionFallbacks onionCooling=${_onion?.cooling ?? 0}',
      'paired=$count unpaired=$unpaired lanes=$lanes subscribed=$subscribed pendingSubscription=$suspended',
      'bleLinks=${_core.state.neighbors.where((n) => const {"ble", "l2cap"}.contains(n.medium)).length} savedWaiters=${_core._delivery.saved.length} localChecks=${_core._delivery.localChecks} savedReceipts=${_core._delivery.savedReceipts}',
      'outbox=${_core.state.visibleOutbox.length} pendingReceipts=${_receipts.length} pendingInbox=${_pendingInbox.length} volatileInbox=${_volatileInbox.length} proofChecks=$_retryChecks',
      'syncFailures=$_syncFailures wakeErrors=$_wakeErrors pageErrors=$_pageErrors openErrors=$_openErrors storageErrors=$_storageErrors',
      'rebinds=$_rebinds lastReconnectRequestSeconds=${age(_lastReconnect)} lastSavedSeconds=${age(_lastSaved)}',
    ].join('\n');
  }
}
