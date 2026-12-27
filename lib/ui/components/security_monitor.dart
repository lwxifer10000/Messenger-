part of 'session_key_badge.dart';

const _paths = {
  DeliveryPath.simplex: ('SimpleX', LucideIcons.simplexChat),
  DeliveryPath.nostr: ('Nostr', LucideIcons.nostrRelays),
  DeliveryPath.briar: ('Briar', LucideIcons.bramblePeers),
};

const _profiles = {
  SecurityProfile.performance: 'Performance',
  SecurityProfile.balanced: 'Balanced',
  SecurityProfile.maximum: 'Maximum Privacy',
};

class _ProfileTile extends StatelessWidget {
  const _ProfileTile({
    super.key,
    required this.profile,
    required this.stacked,
    required this.selected,
    required this.applied,
    required this.onTap,
  });
  final SecurityProfile profile;
  final bool stacked, selected, applied;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.rc;
    final ink = selected ? c.actionText : c.text;
    final duration = motion(context, kMotion);
    final icon = switch (profile) {
      SecurityProfile.performance => LucideIcons.radioTower,
      SecurityProfile.balanced => LucideIcons.shieldCheck,
      SecurityProfile.maximum => LucideIcons.lock,
    };
    return Pressable(
      selected: selected,
      onTap: onTap,
      radius: 16,
      builder: (context, pressed) {
        final emblem = AnimatedScale(
          duration: duration,
          curve: kMotionCurve,
          scale: pressed
              ? .9
              : selected
              ? 1.06
              : 1,
          child: AnimatedContainer(
            duration: duration,
            width: 32,
            height: 32,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: selected ? c.action : c.surface,
            ),
            alignment: Alignment.center,
            child: Lucide(
              icon,
              size: 18,
              color: selected ? c.onAction : c.text2,
            ),
          ),
        );
        final title = Text(
          _profiles[profile]!,
          textAlign: stacked ? TextAlign.start : TextAlign.center,
          style: rs(
            context,
            RipploText.rowHint,
            c.text,
          ).copyWith(fontWeight: FontWeight.w600, fontSize: 13, height: 1.2),
        );
        final mark = applied
            ? Lucide(LucideIcons.check, size: 15, color: c.actionText)
            : null;
        return AnimatedContainer(
          duration: duration,
          curve: kMotionCurve,
          constraints: const BoxConstraints(minHeight: 48),
          padding: EdgeInsets.symmetric(
            horizontal: stacked ? 12 : 4,
            vertical: stacked ? 7 : 10,
          ),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(16),
            border: Border.all(
              color: selected ? ink.withValues(alpha: .68) : c.divider,
            ),
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [
                Color.alphaBlend(
                  c.action.withValues(
                    alpha: pressed
                        ? .24
                        : selected
                        ? .16
                        : 0,
                  ),
                  c.surface2,
                ),
                Color.alphaBlend(
                  c.action.withValues(alpha: selected ? .035 : 0),
                  c.surface,
                ),
              ],
            ),
          ),
          child: stacked
              ? Row(
                  children: [
                    emblem,
                    const SizedBox(width: 12),
                    Expanded(child: title),
                    ?mark,
                  ],
                )
              : Stack(
                  alignment: Alignment.topCenter,
                  children: [
                    Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [emblem, const SizedBox(height: 8), title],
                    ),
                    if (mark != null) Positioned(top: 0, right: 1, child: mark),
                  ],
                ),
        );
      },
    );
  }
}

class SecurityProfiles extends StatefulWidget {
  const SecurityProfiles(this.core, {super.key});
  final Core core;
  @override
  State<SecurityProfiles> createState() => _ProfilesState();
}

class _ProfilesState extends State<SecurityProfiles> {
  SecurityProfile? selection;
  String? error;
  bool saving = false;
  bool? bridgeChoice, onionChoice, snowChoice;
  bool get snowflake => snowChoice ?? widget.core.state.settings.torSnowflake;
  bool get bridges => bridgeChoice ?? widget.core.state.settings.torBridges;
  bool get onion => onionChoice ?? widget.core.state.settings.torOnion;
  Future<void> configure(
    SecurityProfile choice, [
    DeliveryPath? path,
    bool? on,
  ]) async {
    if (saving) return;
    setState(() {
      saving = true;
      error = null;
    });
    try {
      await widget.core.mobile.configureProfile(choice, path: path, on: on);
    } catch (_) {
      if (mounted) setState(() => error = 'saveFailed');
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  Future<void> apply(SecurityProfile choice) async {
    if (saving) return;
    final core = widget.core;
    if (core.dbOrNull == null || core.profileBusy) {
      setState(() => error = 'privacyBusy');
      return;
    }
    setState(() {
      saving = true;
      error = null;
    });
    try {
      await core.changeSecurityProfile(
        choice,
        bridges: bridges,
        snowflake: snowflake,
        onion: onion,
      );
      if (mounted) {
        setState(() {
          selection = null;
          bridgeChoice = null;
          snowChoice = null;
          onionChoice = null;
        });
      }
    } catch (_) {
      if (mounted) setState(() => error = 'saveFailed');
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final current = widget.core.state.settings.profile;
    final choice = selection ?? current;
    final c = context.rc;
    return RCard(
      pad: true,
      children: [
        RLabel(t('monitorProfile')),
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 10),
          child: LayoutBuilder(
            builder: (context, bounds) {
              final stacked =
                  bounds.maxWidth <
                  3 * MediaQuery.textScalerOf(context).scale(88) + 16;
              final tiles = [
                for (final p in SecurityProfile.values)
                  _ProfileTile(
                    key: ValueKey('profile-${p.name}'),
                    profile: p,
                    stacked: stacked,
                    selected: choice == p,
                    applied: current == p && !widget.core.profileIncomplete,
                    onTap: saving
                        ? null
                        : () => setState(() {
                            selection = p;
                            error = null;
                          }),
                  ),
              ];
              if (stacked) {
                return Column(children: gapped(tiles, 6, vertical: true));
              }
              return IntrinsicHeight(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: gapped([
                    for (final tile in tiles) Expanded(child: tile),
                  ], 8),
                ),
              );
            },
          ),
        ),
        RHint(t('monitor_${choice.name}')),
        if (widget.core.dbOrNull != null && widget.core.mobile.supported) ...[
          for (final e in _paths.entries)
            REntry(
              e.value.$2,
              e.value.$1,
              trailing: RSwitch(
                key: ValueKey('route-${choice.name}-${e.key.name}'),
                label: '${_profiles[choice]} · ${e.value.$1}',
                value: widget.core.mobile.protocolOn(choice, e.key),
                onChanged: saving ? null : (v) => configure(choice, e.key, v),
              ),
            ),
          if (choice == current &&
              widget.core.mobile.simplexOn &&
              !widget.core.mobile.enrolled)
            RBtn(
              text: t('mobileTerms'),
              kind: RBtnKind.ghost,
              onTap: saving
                  ? null
                  : () async {
                      try {
                        await enableSimplexRelay(context);
                      } catch (_) {
                        if (mounted) setState(() => error = 'mobileError');
                      }
                    },
            ),
          RBtn(
            text: t('routeReset'),
            kind: RBtnKind.ghost,
            onTap: saving ? null : () => configure(choice),
          ),
        ],
        if (choice == SecurityProfile.maximum &&
            widget.core.torGateway != null) ...[
          RHint(t('torConsent')),
          REntry(
            LucideIcons.messageCircle,
            'Tor Onion P2P',
            trailing: RSwitch(
              key: const ValueKey('tor-onion'),
              value: onion,
              label: 'Tor Onion P2P',
              onChanged: (v) {
                if (!saving) setState(() => onionChoice = v);
              },
            ),
          ),
          RHint(t('onionHint')),
          REntry(
            LucideIcons.lock,
            t('bridgeLabel'),
            trailing: RSwitch(
              key: const ValueKey('tor-bridges'),
              value: bridges,
              label: t('bridgeLabel'),
              onChanged: (v) {
                if (!saving) setState(() => bridgeChoice = v);
              },
            ),
          ),
          RHint(t('bridgeHint')),
          if (bridges) ...[
            REntry(
              LucideIcons.radioTower,
              'Snowflake',
              trailing: RSwitch(
                key: const ValueKey('tor-snowflake'),
                value: snowflake,
                label: 'Snowflake',
                onChanged: (v) {
                  if (!saving) setState(() => snowChoice = v);
                },
              ),
            ),
            RHint(t('snowConsent')),
          ],
          if (widget.core.dbOrNull != null &&
              widget.core.mobile.activeBridge != null)
            RHint('Tor · ${widget.core.mobile.activeBridge}'),
          if (current == choice &&
              widget.core.state.settings.torSmp &&
              widget.core.dbOrNull != null)
            RHint(
              t(_torStatus(widget.core)),
              color:
                  (widget.core.mobile.torReady ||
                      widget.core.mobile.privateTorReady)
                  ? c.actionText
                  : c.warn,
            ),
        ],
        if (choice != current ||
            widget.core.profileIncomplete ||
            (choice == SecurityProfile.maximum &&
                (bridges != widget.core.state.settings.torBridges ||
                    onion != widget.core.state.settings.torOnion ||
                    (bridges &&
                        snowflake !=
                            widget.core.state.settings.torSnowflake)))) ...[
          if (current == SecurityProfile.maximum && choice != current)
            RHint(t('monitorResume'), color: c.warn),
          RBtn(
            text: t('monitorApply'),
            block: true,
            onTap: saving ? null : () => apply(choice),
          ),
        ],
        if (error != null) RHint(t(error!), color: c.danger),
      ],
    );
  }
}

String _torStatus(Core core) =>
    !core.mobile.enabled &&
        !(core.mobile.briarTor && core.mobile.automaticRoutes)
    ? 'torDisabled'
    : core.mobile.offline || core.internet.radioOnly
    ? 'net_offline'
    : core.mobile.torReady || core.mobile.privateTorReady
    ? 'torReady'
    : 'torWaiting';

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
    final torPending =
        state.settings.torSmp &&
        core.dbOrNull != null &&
        !core.mobile.torReady &&
        !core.mobile.privateTorReady;
    final critical = conflict || core.profileIncomplete;
    final warnings = [
      torPending,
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
    final prefs = state.settings;
    final known = flags.where((v) => v & 32 != 0).length;
    final online = core.dbOrNull != null && state.ready;
    final ready = online ? ids.where(core.mobile.available).length : 0;
    final adaptive = online && core.mobile.supported;
    final attempt = adaptive && !group ? core.mobile.lastAttempt(id) : null;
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
    final turn = !online || incomplete
        ? 0
        : ids.where((p) => core.rtc.options(p)?.relayOnly == true).length;
    String count(int n) => '$n / ${ids.length}';
    Widget row(
      LucideData icon,
      String name,
      String value,
      String detail,
      Color tone,
    ) => _Detail(icon, name, value, detail, tone);
    RouteSample sample(DeliveryPath path) {
      final m = core.mobile;
      final enabled = m.protocolOn(prefs.profile, path);
      final eligible = ids
          .where(
            (peer) =>
                enabled &&
                m.eligible(peer, path) &&
                (!group ||
                    path == DeliveryPath.simplex ||
                    (path == DeliveryPath.briar &&
                        m.privateRoutes(peer)?.contains('briar') == true) ||
                    (path == DeliveryPath.nostr && m.nostrGroups(peer))),
          )
          .toList();
      return (
        enabled: enabled,
        eligible: eligible.length,
        checked: eligible.where((peer) => m.recentlyChecked(peer, path)).length,
        receiptMs: !enabled || group ? null : m.receiptMs(id, path),
        failed: path == DeliveryPath.simplex && m.failed,
        degraded: ids.any(
          (peer) => m.cooling(peer, path) || m.impaired(peer, path),
        ),
      );
    }

    RouteDiagnostic diagnose() => RouteDiagnostic(
      profile: prefs.profile,
      network: core.internet.path,
      radioOnly: core.internet.radioOnly,
      offline: core.mobile.offline,
      incomplete: core.profileIncomplete,
      torReady: core.mobile.privateTorReady,
      simplexTor: prefs.torSmp,
      simplexReady: core.mobile.torReady,
      bridge: core.mobile.activeBridge,
      peers: ids.length,
      queued: queued,
      attempt: attempt,
      samples: {for (final path in DeliveryPath.values) path: sample(path)},
    );
    final diagnostics = adaptive ? diagnose() : null;
    Widget routeRow(DeliveryPath path) {
      final (label, icon) = _paths[path]!;
      final s = diagnostics!.samples[path]!;
      final reason = diagnostics.finding(path);
      final tone = switch (reason) {
        RouteFinding.disabled => c.text2,
        RouteFinding.checked => c.ok,
        RouteFinding.checking => info,
        RouteFinding.partial || RouteFinding.degraded => c.warn,
        _ => c.danger,
      };
      return _Detail(
        icon,
        label,
        !s.enabled ? t('monitorOff') : count(s.eligible),
        [
          t('diag_${reason.name}'),
          if (s.checked > 0) '${t('routeChecked')} · ${count(s.checked)}',
          if (s.receiptMs != null) '${t('routeReceipt')} · ${s.receiptMs} ms',
        ].join(' · '),
        tone,
        showHint: true,
      );
    }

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
                    Text(
                      summary,
                      style: rs(
                        context,
                        RipploText.rowLabel,
                        color,
                      ).copyWith(fontWeight: FontWeight.w700),
                    ),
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
        SecurityProfiles(core),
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
              count(flags.where((v) => v & 16 != 0).length),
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
            if (adaptive) ...[
              row(
                LucideIcons.messageCircle,
                t('routeEngine'),
                '$queued',
                [
                  _profiles[prefs.profile]!,
                  t('routeQueue'),
                  if (prefs.maximum) 'Tor · Fail closed',
                  if (attempt != null)
                    '${t('routeAttempt')} · ${_paths[attempt.path]!.$1}',
                  if (attempt?.fallback == true) t('routeFailover'),
                ].join(' · '),
                core.mobile.allOff
                    ? c.text2
                    : queued > 0
                    ? c.warn
                    : info,
              ),
              for (final path in DeliveryPath.values) routeRow(path),
            ] else
              row(
                LucideIcons.messageCircle,
                'SimpleX SMP',
                count(ready),
                t(
                  prefs.torSmp
                      ? 'torConsent'
                      : prefs.maximum
                      ? 'monitorPaused'
                      : 'monitorSmp',
                ),
                ready > 0 ? info : c.text2,
              ),
            if (prefs.torSmp && online)
              row(
                LucideIcons.lock,
                core.mobile.activeBridge == null
                    ? 'Tor'
                    : 'Tor · ${core.mobile.activeBridge}',
                t(
                  (core.mobile.torReady || core.mobile.privateTorReady)
                      ? 'torReady'
                      : 'monitorOff',
                ),
                t('torHint'),
                (core.mobile.torReady || core.mobile.privateTorReady)
                    ? info
                    : c.warn,
              ),
            if (prefs.torOnion && online)
              row(
                LucideIcons.messageCircle,
                'Tor Onion P2P',
                t(
                  core.mobile.onionAvailable
                      ? 'monitorReadyOnion'
                      : 'monitorWait',
                ),
                t('onionHint'),
                core.mobile.onionAvailable ? info : c.warn,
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
            if (turn > 0)
              row(
                LucideIcons.phone,
                'TURN',
                count(turn),
                t('monitorTurn'),
                turn > 0 ? info : c.text2,
              ),
          ],
        ),
        const SizedBox(height: 10),
        if (diagnostics != null) ...[
          RSection(t('diagTitle')),
          RHint(t('diagPrivacy')),
          RBtn(
            text: t('diagCopy'),
            icon: LucideIcons.copy,
            block: true,
            onTap: () async {
              try {
                await copySensitive(diagnostics.report());
                if (context.mounted) toast(t('diagCopied'));
              } catch (_) {
                if (context.mounted) toast(t('diagError'));
              }
            },
          ),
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
  const _Detail(
    this.icon,
    this.label,
    this.value,
    this.hint,
    this.color, {
    this.showHint = false,
  });
  final bool showHint;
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
    trailing: AnimatedContainer(
      duration: motion(context, kMotion),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: widget.color.withValues(alpha: expanded ? 0.17 : 0.09),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: widget.color.withValues(alpha: .19)),
      ),
      child: RHint(widget.value, color: widget.color),
    ),
    subtitle: widget.showHint || expanded ? RHint(widget.hint) : null,
    onTap: widget.showHint ? null : () => setState(() => expanded = !expanded),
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
