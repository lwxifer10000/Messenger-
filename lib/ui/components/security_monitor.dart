part of 'session_key_badge.dart';

String? _verifiedOverlayName(PrivateTransport? transport) => switch (transport) {
  PrivateTransport.veilid => 'Veilid',
  PrivateTransport.lokinet => 'Lokinet',
  _ => null,
};

class _Monitor extends StatelessWidget {
  const _Monitor({
    required this.core,
    required this.id,
    required this.chat,
    required this.evidence,
    required this.flags,
    this.open,
    this.close,
    this.profile,
  });
  final Core core;
  final String id;
  final Chat? chat;
  final _SecurityCapsule evidence;
  final List<int> flags;
  final VoidCallback? open, close, profile;

  @override
  Widget build(BuildContext context) {
    final state = core.state, c = context.rc;
    final group = chat?.type == 'group';
    final ids = group
        ? chat!.members?.whereType<String>().toList() ?? <String>[]
        : [id];
    final peers = ids.map(core.contactOf).toList();
    final conflict = peers.any((p) => p?.conflict == true);
    final incomplete =
        flags.isEmpty ||
        flags.length != ids.length ||
        chat?.recoveringAuthority == true ||
        chat?.excluded == true;
    final verified = peers
        .where((p) => p?.identityVerified == true && p?.conflict == false)
        .length;
    final critical = conflict || core.profileIncomplete;
    final warnings = [
      core.profileIncomplete,
      conflict,
      !conflict && verified != ids.length,
      incomplete,
      evidence.missing,
      state.insecureStorage,
    ].where((v) => v).length;
    final strong =
        !incomplete && warnings == 0 && evidence.single && evidence.both;
    final info = c.light ? const Color(0xff195eb9) : const Color(0xff84baff);
    final color = critical
        ? c.danger
        : warnings > 0
        ? c.warn
        : strong
        ? c.ok
        : info;
    final summary = core.profileIncomplete
        ? t('monitorFailed')
        : conflict
        ? t('conflictWarning')
        : warnings > 0
        ? t('monitorWarnings', {'n': warnings})
        : strong
        ? t('monitorGood')
        : t('monitorWait');
    if (close == null) {
      return Semantics(
        button: true,
        label: "${t('monitorTitle')}. $summary",
        container: true,
        excludeSemantics: true,
        onTap: open,
        child: GestureDetector(
          key: const ValueKey('security-monitor'),
          behavior: HitTestBehavior.opaque,
          onTap: open,
          child: SizedBox(
            height: 48,
            child: Center(
              widthFactor: 1,
              child: AnimatedContainer(
                duration: motion(context, kMotion),
                curve: kMotionCurve,
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
                decoration: BoxDecoration(
                  color: color.withValues(alpha: .09),
                  border: Border.all(
                    color: color.withValues(alpha: .23),
                    width: .8,
                  ),
                  borderRadius: BorderRadius.circular(18),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    _Pulse(
                      color,
                      small: true,
                      confirmed: strong,
                      critical: critical,
                    ),
                    if (warnings > 0)
                      Text(
                        '$warnings',
                        textScaler: TextScaler.noScaling,
                        style: TextStyle(
                          fontWeight: FontWeight.w700,
                          fontSize: 12,
                          color: color,
                        ),
                      ),
                    Lucide(LucideIcons.chevronRight, size: 13, color: color),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
    }
    final heading = Text(
      summary,
      style: rs(
        context,
        RipploText.rowLabel,
        color,
      ).copyWith(fontWeight: FontWeight.w700),
    );
    final warningHint = critical || warnings == 0
        ? null
        : evidence.missing
        ? t('trMissing')
        : verified != ids.length
        ? t('unverifiedWarning')
        : incomplete
        ? t('monitorWait')
        : null;
    final prefs = state.settings;
    final known = flags.where((v) => v & 32 != 0).length;
    final online = core.dbOrNull != null && state.ready;
    final smp = online && !incomplete && core.mobile.supported;
    final viaSmp = smp ? ids.where(core.mobile.contactReady).length : 0;
    final route = smp && !group ? core.mobile.monitorRoute(id) : null;
    final tor = smp && prefs.torSmp;
    final media = !group && online && state.call?.peer == id
        ? core.rtc.activeMediaFor(id) : null;
    final overlay = smp ? _verifiedOverlayName(core.verifiedMessageTransport) : null;
    final queued = state.outbox.values
        .where((m) => m.chatId == id && m.waiting)
        .length;
    final links = !online || incomplete
        ? <String>[]
        : ids.map(core.localMedium).whereType<String>().toList();
    final bluetooth = links
        .where(const {'ble', 'l2cap', 'bluetooth'}.contains)
        .length;
    final wifi = links
        .where(
          const {'lan', 'aware', 'wifi', 'wifi-direct', 'wifi-aware'}.contains,
        )
        .length;
    final radio = !online || incomplete
        ? 0
        : ids.where(core.recentRadioPeer).length;
    final directCall = !online || incomplete || core.privateOnlineCalls
        ? 0
        : ids.where((p) => core.rtc.options(p)?.direct == true).length;
    String count(int n) => '$n / ${ids.length}';
    Widget row(
      LucideData icon,
      String name,
      String value,
      String detail,
      Color tone,
    ) => _Detail(icon, name, value, detail, tone);
    return RSheet(
      label: t('monitorTitle'),
      onDismiss: close!,
      children: [
        RActionHeader(t('monitorTitle'), close!, t('close')),
        AnimatedContainer(
          duration: motion(context, kMotion),
          curve: kMotionCurve,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(22),
            gradient: LinearGradient(
              colors: [
                Color.alphaBlend(color.withValues(alpha: .13), c.surface),
                c.surface,
              ],
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
            ),
            border: Border.all(color: color.withValues(alpha: .28)),
          ),
          padding: const EdgeInsets.fromLTRB(12, 12, 16, 12),
          child: Row(
            children: [
              _Pulse(color, confirmed: strong, critical: critical),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (warningHint != null)
                      Tooltip(message: warningHint, child: heading)
                    else
                      heading,
                    if (group) RHint(t('monitorLocal')),
                    const SizedBox(height: 6),
                    GestureDetector(onTap: profile, child: evidence),
                  ],
                ),
              ),
            ],
          ),
        ),
        if (state.insecureStorage) RHint(t('monitorStorage'), color: c.warn),
        if (chat?.recoveringAuthority == true)
          RHint(t('recoverHint'), color: c.warn),
        const SizedBox(height: 10),
        RSection(t('monitorChecks')),
        RCard(
          children: [
            row(
              LucideIcons.users,
              t('monitorIdentity'),
              count(verified),
              conflict
                  ? t('conflictWarning')
                  : verified == ids.length && !incomplete
                  ? t('identityConfirmed')
                  : t('unverifiedWarning'),
              conflict
                  ? c.danger
                  : verified == ids.length && !incomplete
                  ? c.ok
                  : c.warn,
            ),
            row(
              LucideIcons.lock,
              'Signal E2EE',
              count(known),
              t('monitorSignal'),
              known == ids.length && !incomplete ? c.ok : c.text2,
            ),
            row(
              LucideIcons.shieldCheck,
              'Triple Ratchet · SPQR',
              count(flags.where((v) => v & 47 == 35).length),
              t(
                evidence.missing
                    ? 'trMissing'
                    : !evidence.both
                    ? 'trWaiting'
                    : group
                    ? 'trGroup'
                    : 'trBoth',
              ),
              evidence.missing
                  ? c.warn
                  : evidence.both
                  ? c.ok
                  : c.text2,
            ),
            row(
              LucideIcons.keyRound,
              'PQXDH',
              !group && !evidence.single
                  ? t('pqUnconfirmed')
                  : count(flags.where((v) => v & 16 != 0).length),
              t(
                evidence.single
                    ? (group ? 'pqGroup' : 'pqSingle')
                    : (group ? 'pqGroupPending' : 'pqSinglePending'),
              ),
              evidence.single ? c.ok : c.text2,
            ),
          ],
        ),
        RSection(t('monitorTransport')),
        RCard(
          children: [
            if (media != null)
              row(
                LucideIcons.shieldCheck,
                locale.value == 'ro' ? 'Apel privat' : 'Private call',
                media.name,
                media.rttMs == null ? t('connected') : 'RTT ${media.rttMs} ms',
                c.ok,
              ),
            if (smp)
              row(
                LucideIcons.shieldCheck,
                'SimpleX SMP',
                group ? count(viaSmp) : t(route!),
                group ? t('smpGuide') : t(core.mobile.monitorHint(id)),
                !group && queued > 0 && viaSmp == 0 ? c.warn : viaSmp > 0 ? info : c.text2,
              ),
            if (overlay != null)
              row(
                LucideIcons.shieldCheck,
                'SimpleX · $overlay',
                t('connected'),
                'SMP · XFTP',
                c.ok,
              ),
            if (tor)
              row(
                LucideIcons.shieldCheck,
                overlay == null ? 'Tor' : (locale.value == 'ro' ? 'Tor (rezervă)' : 'Tor (reserve)'),
                core.mobile.torReady ? t('torReady') : t(core.mobile.offline ? 'routeDown' : 'torPending'),
                t('torHint'),
                core.mobile.torReady ? c.ok : c.warn,
              ),
            row(
              LucideIcons.messageCircle,
              t('peerWaiting'),
              '$queued',
              t('peerHelp'),
              queued > 0 ? c.warn : c.text2,
            ),
            if (wifi > 0)
              row(
                LucideIcons.wifi,
                'Wi-Fi',
                count(wifi),
                t('monitorNearby'),
                wifi > 0 ? info : c.text2,
              ),
            if (bluetooth > 0)
              row(
                LucideIcons.bluetooth,
                'Bluetooth',
                count(bluetooth),
                t('monitorNearby'),
                bluetooth > 0 ? info : c.text2,
              ),
            if (radio > 0)
              row(
                LucideIcons.radioTower,
                'LoRa',
                count(radio),
                t('monitorRadio'),
                radio > 0 ? info : c.text2,
              ),
            if (directCall > 0)
              row(
                LucideIcons.phone,
                t('directAllowed198'),
                count(directCall),
                t('monitorDirectCall'),
                info,
              ),
          ],
        ),
        const SizedBox(height: 10),
        if (online) ...[
          if (smp && !group && viaSmp == 0) ...[
            RHint(t(core.mobile.monitorHint(id))),
          ],
          if (smp && !group && known == 1 && (!evidence.both || !evidence.single))
            RHint([
              if (!evidence.both) t(evidence.missing ? 'trMissing' : 'trWaiting'),
              if (!evidence.single) t('pqSinglePending'),
            ].join(' ')),
          const SizedBox(height: 10),
        ],
        if (smp && !group && !critical && !state.hidesChat(id)) ...[
          _ConnectionCheck(core, id, key: ValueKey(id)),
          const SizedBox(height: 10),
        ],
        _PrivacySection(
          children: [
            for (final (icon, key, on) in [
              (LucideIcons.lock, 'privateAlerts', prefs.privateAlerts),
              (LucideIcons.radioTower, 'directMesh', prefs.directMesh),
              (LucideIcons.phone, 'relayOnly', prefs.relayOnly),
              (LucideIcons.messageCircle, 'readReceipts', prefs.readReceipts),
            ])
              row(
                icon,
                t(key),
                t(on ? 'monitorOn' : 'monitorOff'),
                t(
                  prefs.maximum && key == 'directMesh' && !prefs.torSmp
                      ? 'monitorPaused'
                      : '${key}Hint',
                ),
                on ? info : c.text2,
              ),
          ],
        ),
      ],
    );
  }
}

class _ConnectionCheck extends StatefulWidget {
  const _ConnectionCheck(this.core, this.id, {super.key});
  final Core core;
  final String id;

  @override
  State<_ConnectionCheck> createState() => _ConnectionCheckState();
}

class _ConnectionCheckState extends State<_ConnectionCheck> {
  bool expanded = false, running = false;
  Map<String, bool>? health;
  String? result;

  Future<void> _readHealth() async {
    final snapshot = await widget.core.mobile.androidHealth();
    if (mounted) setState(() => health = snapshot);
  }

  Future<void> _repair() async {
    if (running) return;
    setState(() {
      running = true;
      result = null;
    });
    try {
      final status = await widget.core.mobile.diagnoseAndRepair(widget.id);
      if (!mounted) return;
      result = status;
      await _readHealth();
    } finally {
      if (mounted) setState(() => running = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final core = widget.core, id = widget.id;
    final relay = core.mobile;
    final rtc = core.rtc;
    final os = health;
    final path = switch (core.internet.path.name) {
      'mobile' => t('d209Mobile'),
      'wifi' => 'Wi-Fi',
      'vpn' => 'VPN',
      _ => 'Internet',
    };
    final evidence = relay.proofStatus(id);
    final route = relay.monitorRoute(id);
    final overlay = _verifiedOverlayName(core.verifiedMessageTransport);
    return RCard(children: [
      REntry(LucideIcons.radioTower, t('diagnose'),
        subtitle: RHint(t(route == 'pair212' || route == 'join212' ? route : evidence)),
        trailing: AnimatedRotation(
          turns: expanded ? 0.25 : 0,
          duration: motion(context, kMotion),
          child: Lucide(LucideIcons.chevronRight, size: 18, color: context.rc.text2),
        ),
        onTap: () {
          setState(() => expanded = !expanded);
          if (expanded) js.fire(_readHealth());
        },
      ),
      if (expanded)
        Padding(
          padding: const EdgeInsets.fromLTRB(14, 0, 14, 14),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            RHint([
              '$path · ${t(relay.offline ? "routeDown" : "connected")}',
              t(relay.torReady ? 'torReady' : 'torPending'),
              'SimpleX · ${overlay == null ? "" : "$overlay · "}${t(relay.routeDetail(id))}',
              if (route == 'pair212') t(relay.monitorHint(id)),
              'SMP · ${t(relay.subscriptionStatus(id))}',
              if (relay.syncAgeSeconds case final int age)
                locale.value == 'ro' ? 'Ultima sincronizare SMP acum $age s' : 'Last SMP sync $age s ago',
              if (core.xftp.pending.any((m) => m.chatId == id))
                'XFTP · ${core.xftp.pending.where((m) => m.chatId == id).length}',
              t('d209Queue', {'n': relay.queuedFor(id), 'r': relay.routeCount(id)}),
              if (relay.probeMs(id) case final int elapsed)
                '${t("test213")} · $elapsed ms',
              for (final (index, msg) in core.state.outbox.values.where((m) =>
                  !m.unsent && m.chatId == id &&
                  m.undelivered?.contains(id) == true).take(5).indexed)
                '${t("pending213", {"n": index + 1})} · ${t(relay.pendingReason(id, msg))}',
              if (relay.frequentWakes) t('wake213'),
              if (route == 'pair212' && !core.privateOnlineCalls && rtc.options(id)?.direct == true)
                t('signal214')
              else ...[
                t(rtc.directReady(id) ? 'd209P2P' : 'rtcOff'),
                t(rtc.reserveReady(id) ? 'd209Reserve' : 'd209NoReserve'),
              ],
              '${t("backgroundRelay")} · ${t(core.state.settings.backgroundRelay ? "monitorOn" : "monitorOff")}',
              if (os != null && os.isEmpty) t('diagUnavailable'),
              if (os?['alerts'] == false) t('diagAlertsOff'),
              if (os?['restricted'] == true) t('d209Restricted'),
              if (os?['dataSaver'] == true) t('d209Saver'),
              if (os?['idle'] == true) t('d209Idle'),
            ].join('\n')),
            const SizedBox(height: 8),
            RHint(t('d209Help')),
            const SizedBox(height: 8),
            RBtn(sm: true, block: true, kind: RBtnKind.ghost,
              text: t(running ? 'd209Running' : 'd209Repair'),
              onTap: running || !relay.canDiagnose(id) ? null : _repair,
            ),
            if (!running && result != null &&
                !const {'d209Waiting', 'd209Silent', 'd209Confirmed'}.contains(result))
              RHint(t(result!)),
          ]),
        ),
    ]);
  }
}

class _PrivacySection extends StatefulWidget {
  const _PrivacySection({required this.children});
  final List<Widget> children;
  @override
  State<_PrivacySection> createState() => _PrivacySectionState();
}

class _PrivacySectionState extends State<_PrivacySection> {
  bool expanded = false;
  @override
  Widget build(BuildContext context) => RCard(
    children: [
      REntry(
        LucideIcons.lock,
        t('monitorPrivacy'),
        trailing: AnimatedRotation(
          turns: expanded ? 0.25 : 0,
          duration: motion(context, kMotion),
          child: Lucide(
            LucideIcons.chevronRight,
            size: 18,
            color: context.rc.text2,
          ),
        ),
        onTap: () => setState(() => expanded = !expanded),
      ),
      if (expanded) ...widget.children,
    ],
  );
}

class _Detail extends StatefulWidget {
  const _Detail(this.icon, this.label, this.value, this.hint, this.color);
  final LucideData icon;
  final String label, value, hint;
  final Color color;
  @override
  State<_Detail> createState() => _DetailState();
}

class _DetailState extends State<_Detail> {
  bool expanded = false;
  @override
  Widget build(BuildContext context) => REntry(
    widget.icon,
    widget.label,
    iconColor: widget.color,
    trailing: ConstrainedBox(
      constraints: BoxConstraints(maxWidth: MediaQuery.sizeOf(context).width * .40),
      child: AnimatedContainer(
        duration: motion(context, kMotion),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
        decoration: BoxDecoration(
          color: widget.color.withValues(alpha: expanded ? 0.17 : 0.09),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: widget.color.withValues(alpha: .19)),
        ),
        child: RHint(widget.value, color: widget.color),
      ),
    ),
    subtitle: expanded ? RHint(widget.hint) : null,
    onTap: () => setState(() => expanded = !expanded),
  );
}

class _Pulse extends StatefulWidget {
  const _Pulse(
    this.color, {
    this.small = false,
    required this.confirmed,
    required this.critical,
  });
  final Color color;
  final bool small, confirmed, critical;
  @override
  State<_Pulse> createState() => _PulseState();
}

class _PulseState extends State<_Pulse> with SingleTickerProviderStateMixin {
  late final clock = AnimationController(
    vsync: this,
    duration: const Duration(seconds: 4),
  );
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.disableAnimationsOf(context)) {
      clock.stop();
      clock.value = 0;
    } else if (!clock.isAnimating) {
      clock.repeat();
    }
  }

  @override
  void dispose() {
    clock.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => RepaintBoundary(
    child: AnimatedBuilder(
      animation: clock,
      builder: (context, child) {
        final small = widget.small;
        final pulse = (1 + math.sin(clock.value * math.pi * 2)) / 2;
        final size = small ? 20.0 : 82.0;
        return SizedBox(
          height: size,
          width: small ? 43 : size,
          child: CustomPaint(
            painter: _Radar(widget.color, clock.value, small),
            child: Align(
              alignment: small ? Alignment.centerLeft : Alignment.center,
              child: Transform.scale(
                scale: .98 + .04 * pulse,
                child: Lucide(
                  widget.critical
                      ? LucideIcons.shieldAlert
                      : widget.confirmed
                      ? LucideIcons.shieldCheck
                      : LucideIcons.shieldQuestion,
                  size: small ? 18 : 36,
                  color: widget.color,
                ),
              ),
            ),
          ),
        );
      },
    ),
  );
}

class _Radar extends CustomPainter {
  _Radar(this.color, this.time, this.small);
  final Color color;
  final double time;
  final bool small;
  @override
  void paint(Canvas canvas, Size size) {
    final p = Paint()
      ..color = color
      ..strokeWidth = 1.6
      ..strokeCap = StrokeCap.round
      ..style = PaintingStyle.stroke;
    final angle = time * 2 * math.pi;
    if (small) {
      canvas.drawPath(
        Path()
          ..moveTo(21, 10)
          ..lineTo(25, 10)
          ..lineTo(28, 5 + 1.5 * math.sin(angle))
          ..lineTo(31, 15)
          ..lineTo(34, 8)
          ..lineTo(36, 10)
          ..lineTo(38, 10),
        p,
      );
      canvas.drawCircle(
        const Offset(16, 17),
        2.6,
        p..style = PaintingStyle.fill,
      );
    } else {
      final center = size.center(Offset.zero);
      canvas.drawCircle(
        center,
        23,
        p
          ..style = PaintingStyle.fill
          ..color = color.withValues(alpha: .11),
      );
      p
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1;
      for (final r in [23.0, 30.0, 37.0]) {
        canvas.drawCircle(center, r, p..color = color.withValues(alpha: .15));
        canvas.drawArc(
          Rect.fromCircle(center: center, radius: r),
          angle + r * .14,
          .95,
          false,
          p..color = color.withValues(alpha: .75),
        );
      }
    }
  }

  @override
  bool shouldRepaint(_Radar old) =>
      old.time != time || old.color != color || old.small != small;
}
